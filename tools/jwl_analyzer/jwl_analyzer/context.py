"""Builds the analysis context from the extractor JSON plus the (read-only) source text."""

from __future__ import annotations

import re
from collections import Counter, defaultdict
from functools import cached_property

from .areas import UNCLASSIFIED, AreaConfig
from .builtins import COMMON_CMDLETS
from .model import MAIN, Function

TOKEN_RE = re.compile(r"[A-Za-z_][\w-]*")


class AnalysisContext:
    def __init__(
        self,
        data: dict,
        source_text: str,
        areas: AreaConfig,
        *,
        compat51: dict | None = None,
        source_sha256: str = "",
    ) -> None:
        self.data = data
        self.areas = areas
        self.compat51 = compat51
        self.source_sha256 = source_sha256
        self.source_text = source_text
        self.lines = source_text.splitlines()

        self.functions: list[Function] = [
            Function(
                idx=i,
                name=f["name"],
                start=f["start"],
                end=f["end"],
                params=[p.lower() for p in (f.get("params") or [])],
                complexity=f["complexity"],
                nesting=f["nesting"],
                handlers=f["handlers"],
                conditional=bool(f.get("conditional", False)),
                rs=int(f.get("rs", -1)),
                conds=list((f.get("cx") or {}).get("conds", [])),
                body_hash=str(f.get("bodyHash", "")),
            )
            for i, f in enumerate(data["functions"])
        ]
        self.handlers: list[dict] = data["handlers"]
        self.unresolved_scripts: list[dict] = data.get("unresolvedScripts", [])
        self.calls: list[dict] = data["calls"]
        self.members: list[dict] = data["members"]
        # Every distinct member call per function (schema 4); falls back to the filtered list for older extractions.
        self.member_calls: list[dict] = data.get("memberCalls", self.members)
        self.throws: list[dict] = data.get("throws", [])
        self.tries: list[dict] = data["tryCatches"]
        self.here_strings: list[dict] = data["hereStrings"]
        self.comments: list[dict] = data["comments"]
        self.parse_errors: list[dict] = data["parseErrors"]

        # Event handlers run later in this session; runspace blocks run in a separate runspace/job.
        self.ui_handlers: list[dict] = [h for h in self.handlers if h.get("kind", "ui") == "ui"]
        self.runspace_blocks: list[dict] = [h for h in self.handlers if h.get("kind") == "runspace"]
        # Top-level code after the first message loop only runs at shutdown.
        loop_lines = [
            m["line"]
            for m in self.members
            if m["fn"] < 0 and m["h"] < 0 and m["member"] == "Run" and "Application" in m["target"]
        ]
        self.main_loop_line: int | None = min(loop_lines) if loop_lines else None

        self.fn_index: dict[str, list[int]] = defaultdict(list)
        stack: list[Function] = []
        for f in self.functions:  # extractor emits functions in document order
            while stack and stack[-1].end < f.start:
                stack.pop()
            if stack and stack[-1].end >= f.end:
                f.parent = stack[-1].idx
            stack.append(f)
            self.fn_index[f.name.lower()].append(f.idx)

        self.runspace_var_refs = 0
        self._classify_functions_by_name()
        self.var_rows = self._normalize_variables()
        self._infer_function_areas()
        self.token_counts = Counter(t.lower() for t in TOKEN_RE.findall(source_text))

    @cached_property
    def call_graph(self):
        from .graph import build_call_graph

        return build_call_graph(self)

    @cached_property
    def reliability(self):
        from .reliability import Reliability

        return Reliability(self)

    # ---- lookups ------------------------------------------------------------------------
    def owner(self, fn_idx: int) -> str:
        return MAIN if fn_idx < 0 else self.functions[fn_idx].name

    def area_of(self, fn_idx: int) -> str:
        return "main" if fn_idx < 0 else self.functions[fn_idx].area

    def handler_event(self, h: int) -> str | None:
        return self.handlers[h]["event"] if 0 <= h < len(self.handlers) else None

    def handler_kind(self, h: int) -> str | None:
        """'ui' (event handler in this session), 'runspace' (separate runspace/job) or None."""
        return self.handlers[h].get("kind", "ui") if 0 <= h < len(self.handlers) else None

    def runspace_group(self, h: int) -> int | None:
        """Runspace group id when `h` is a runspace scriptblock, else None (main session)."""
        if 0 <= h < len(self.handlers) and self.handlers[h].get("kind") == "runspace":
            return self.handlers[h]["group"]
        return None

    def is_guarded_fallback(self, f: Function) -> bool:
        """True when `f` is defined only if the same name does not already exist.

        Matches `if (-not (Get-Command Name ...))` and `Test-Path function:Name` style guards, and
        requires another definition of the name in the same scope to be the primary.
        """
        pat = re.compile(r"(Get-Command\s+['\"]?%s\b|function:\\?%s\b)" % (re.escape(f.name), re.escape(f.name)), re.I)
        if not any(pat.search(c) for c in f.conds):
            return False
        return any(
            i != f.idx and self.functions[i].parent == f.parent and self.functions[i].rs == f.rs
            for i in self.fn_index[f.name.lower()]
        )

    def resolve_function(self, name: str, line: int | None = None, h: int = -1) -> int | None:
        """Resolve a call to a function definition visible from where the call is made.

        The last definition wins at runtime. A nested function is only visible to code inside
        its enclosing function. Code in a runspace scriptblock only sees functions defined in the
        same runspace; code in the main session never sees runspace-local functions. A guarded
        fallback (`if (-not (Get-Command Name))`) never replaces the primary definition.
        """
        scope = self.runspace_group(h)
        want_rs = -1 if scope is None else scope
        for idx in reversed(self.fn_index.get(name.lower(), ())):
            f = self.functions[idx]
            if f.rs != want_rs:
                continue
            if f.conditional and f.parent is None and name.lower() in COMMON_CMDLETS:
                continue  # e.g. an opt-in profiling hook that wraps New-Object; the built-in is what normally runs
            if self.is_guarded_fallback(f):
                continue
            parent = f.parent
            if parent is None or line is None:
                return idx
            p = self.functions[parent]
            if p.start <= line <= p.end:
                return idx
        return None

    def line_text(self, line: int) -> str:
        return self.lines[line - 1] if 1 <= line <= len(self.lines) else ""

    def context_before(self, line: int, count: int) -> str:
        return "\n".join(self.lines[max(0, line - 1 - count) : line])

    # ---- area assignment ----------------------------------------------------------------
    def _classify_functions_by_name(self) -> None:
        for f in self.functions:
            a = self.areas.classify_function(f.name)
            if a:
                f.area = a

    def _normalize_variables(self, include_runspace: bool = False) -> list[dict]:
        """Drop rows that are not shared session state.

        Unscoped variables assigned inside a function are locals. Variables referenced inside a
        runspace scriptblock belong to that runspace's own scope, not to this session; they are kept
        only when `include_runspace` is set (used for topic/area evidence, never for shared state).
        """
        rows = []
        for r in self.data["variables"]:
            if self.runspace_group(r["h"]) is not None:
                if not include_runspace:
                    self.runspace_var_refs += 1
                    continue
            rows.append(r)
        local = {
            (r["fn"], r["name"])
            for r in rows
            if r["scope"] == "none" and r["fn"] >= 0 and r["kind"] in ("write", "readwrite")
        }
        # Names that many functions use as their own local (`$r`, `$s`, `$i`...) are not shared state.
        local_users: dict[str, set[int]] = defaultdict(set)
        for fn_idx, name in local:
            local_users[name].add(fn_idx)
        generic = {n for n, users in local_users.items() if len(users) >= 3}
        params = {(f.idx, p) for f in self.functions for p in f.params}
        kept = []
        for r in rows:
            if r["scope"] == "none":
                if len(r["name"]) <= 2 or r["name"] in generic:
                    continue
                if r["fn"] >= 0 and ((r["fn"], r["name"]) in local or (r["fn"], r["name"]) in params):
                    continue
            key = f"global:{r['name']}" if r["scope"] == "global" else r["name"]
            kept.append({**r, "key": key})
        return kept

    # A function is assigned to an area by the variables it touches only when that area clearly
    # dominates: enough references, a large share of ALL its shared-variable references, and a
    # clear lead over the runner-up. (A bare majority of the classifiable references is too weak:
    # a global UI-scaling function that merely re-opens the mixer panel is not a mixer function.)
    INFER_MIN_REFS = 3
    INFER_MIN_SHARE = 0.4
    INFER_LEAD = 2.0

    def _infer_function_areas(self) -> None:
        per_fn: dict[int, Counter] = defaultdict(Counter)
        total: Counter = Counter()
        # Topic evidence: variable names a function mentions, including inside its own runspace block.
        for r in self._normalize_variables(include_runspace=True):
            if r["fn"] < 0:
                continue
            total[r["fn"]] += 1
            a = self.areas.classify_variable(r["name"])
            if a and a not in ("wpf_shell", "core_util"):
                per_fn[r["fn"]][a] += 1
        for f in self.functions:
            if f.area != UNCLASSIFIED or f.rs >= 0:
                continue
            counts = per_fn.get(f.idx)
            if not counts:
                continue
            ranked = counts.most_common(2)
            area, n = ranked[0]
            runner_up = ranked[1][1] if len(ranked) > 1 else 0
            if n >= self.INFER_MIN_REFS and n / total[f.idx] >= self.INFER_MIN_SHARE and n >= self.INFER_LEAD * runner_up:
                f.area = area
                f.area_inferred = True
