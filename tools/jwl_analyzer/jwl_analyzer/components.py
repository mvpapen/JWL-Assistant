"""Architecture analysis: which code really belongs to a component, and how components touch each other.

Names only nominate candidates (components.toml). Membership needs evidence:

  core       the unit's own code touches the component's real boundary (a protocol message, the other
             application's window/process, an endpoint setting)
  support    name-matched (or only ever called from the component) AND tied to it by calls or state
  name-only  name-matched but no dependency evidence at all: reported, never assumed
  touches    not part of the component, but calls it or reads/writes its state (a driver / consumer)

Everything here is read-only: it works on the extractor JSON and the source text of the target.
"""

from __future__ import annotations

import re
import tomllib
from bisect import bisect_left, bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path

from .context import AnalysisContext
from .model import MAIN

DEFAULT_SPEC = Path(__file__).resolve().parent / "components.toml"
MEMBER_VERDICTS = ("core", "support")
SHARED_UTILITY_MIN_CALLERS = 3  # a callee used by this many distinct units outside the component is a shared utility

TIMER_RE = re.compile(
    r"(\$(?:script:|global:)?\w+)\s*=\s*(?:New-Object\s+(?:-TypeName\s+)?(System\.Windows\.Forms\.Timer|System\.Windows\.Threading\.DispatcherTimer|System\.Timers\.Timer)\b"
    r"|\[(System\.Windows\.Forms|System\.Timers)\.Timer\]::new\(\))",
    re.I,
)
UI_CREATE_RE = re.compile(
    r"New-Object\s+(?:-TypeName\s+)?(?:System\.Windows\.(?:Forms|Controls)\.(?!Timer\b)\w+|System\.Drawing\.\w+)|\[System\.Windows\.(?:Forms|Controls)\.(?!Timer\b)\w+\]::new", re.I
)
CFG_RE = re.compile(r"\$(?:script:)?Cfg\.(\w+)(?:\.(\w+))?")
VAR_TOKEN_RE = re.compile(r"\$(?:script:|global:)?([A-Za-z_]\w*)", re.I)
SCOPE_SENSITIVE_RE = re.compile(r"\$(?:PSScriptRoot|PSCommandPath)\b|\$MyInvocation\b", re.I)
GLOBAL_RE = re.compile(r"\$global:\w+", re.I)
RUNSPACE_INJECT_RE = re.compile(r"SetVariable\(\s*['\"](\w+)['\"]|AddParameter\(\s*['\"](\w+)['\"]|AddArgument\(|\$using:(\w+)", re.I)
CLOSE_EVENTS = {"add_formclosing", "add_formclosed", "add_closing", "add_closed", "add_exit", "add_unloaded", "add_applicationexit"}
EXIT_FN_RE = re.compile(r"ForExit$|Shutdown|^Exit-|^Close-.*(App|All)|CloseAll|Stop-.*All", re.I)


# ----------------------------------------------------------------------------------------------------
# specification
# ----------------------------------------------------------------------------------------------------
@dataclass
class Boundary:
    label: str
    kind: str  # transport | config | weak
    rx: re.Pattern


@dataclass
class Spec:
    key: str
    label: str
    cfg_section: str
    fn_res: list[re.Pattern]
    var_res: list[re.Pattern]
    mention: re.Pattern
    boundary: list[Boundary]

    def name_match(self, name: str) -> bool:
        return any(r.search(name) for r in self.fn_res)

    def var_match(self, key: str) -> bool:
        return any(r.search(key) for r in self.var_res)


def load_specs(path: Path | None = None) -> dict[str, Spec]:
    raw = tomllib.loads((path or DEFAULT_SPEC).read_text(encoding="utf-8"))
    out: dict[str, Spec] = {}
    for key, c in raw["component"].items():
        out[key] = Spec(
            key=key,
            label=c.get("label", key),
            cfg_section=c.get("cfg_section", ""),
            fn_res=[re.compile(p) for p in c.get("fn_patterns", [])],
            var_res=[re.compile(p) for p in c.get("var_patterns", [])],
            mention=re.compile(c.get("mention", r"(?!)")),
            boundary=[Boundary(b["label"], b.get("kind", "weak"), re.compile(b["pattern"])) for b in c.get("boundary", [])],
        )
    return out


# ----------------------------------------------------------------------------------------------------
# units
# ----------------------------------------------------------------------------------------------------
@dataclass
class Unit:
    key: str  # fn:<idx> | h:<id> | main
    kind: str  # function | main-handler | main
    name: str
    line: int
    end: int
    fn: int = -1
    h: int = -1
    nested: bool = False  # a function defined inside another function (moves with it)
    rs_local: bool = False  # defined inside a runspace script (moves with its host)


class Architecture:
    """Component model of one analyzed script."""

    def __init__(self, ctx: AnalysisContext, specs: dict[str, Spec] | None = None) -> None:
        self.ctx = ctx
        self.specs = specs or load_specs()
        self.keys = list(self.specs)
        self._build_units()
        self._index_rows()
        self._scan_lines()
        self._verdicts()
        self._variables()
        self._assign_main_handlers()
        self._support_by_callers()
        self._variables()
        self._add_touches()

    # ---- units ---------------------------------------------------------------------------------
    def _build_units(self) -> None:
        ctx = self.ctx
        self.units: dict[str, Unit] = {}
        self.fn_unit: dict[int, Unit] = {}
        for f in ctx.functions:
            u = Unit(f"fn:{f.idx}", "function", f.name, f.start, f.end, fn=f.idx, nested=f.parent is not None, rs_local=f.rs >= 0)
            self.units[u.key] = u
            self.fn_unit[f.idx] = u
        self.h_unit: dict[int, Unit] = {}
        for h in ctx.handlers:
            if h["fn"] >= 0:
                continue
            u = Unit(f"h:{h['id']}", "main-handler", f"{h['control']}.{h['event']}@{h['sbLine']}", h["sbLine"], h["end"], h=h["id"])
            self.units[u.key] = u
            self.h_unit[h["id"]] = u
        self.main = Unit("main", "main", MAIN, 1, len(ctx.lines))
        self.units["main"] = self.main
        # line -> innermost unit (larger ranges first so smaller ones overwrite them)
        self._line_unit: list[Unit] = [self.main] * (len(ctx.lines) + 2)
        for u in sorted((u for u in self.units.values() if u.kind != "main"), key=lambda u: -(u.end - u.line)):
            for ln in range(max(1, u.line), min(u.end, len(ctx.lines)) + 1):
                self._line_unit[ln] = u

    def unit_of(self, fn: int, h: int) -> Unit:
        if fn >= 0:
            return self.fn_unit[fn]
        if h >= 0 and h in self.h_unit:
            return self.h_unit[h]
        return self.main

    def unit_at_line(self, line: int) -> Unit:
        """Innermost function (else top-level handler) whose range holds `line`; the top level otherwise."""
        return self._line_unit[line] if 1 <= line < len(self._line_unit) else self.main

    # ---- rows ------------------------------------------------------------------------------------
    def _index_rows(self) -> None:
        ctx = self.ctx
        g = ctx.call_graph
        self.callers: dict[int, set[str]] = defaultdict(set)  # callee fn idx -> caller unit keys
        self.callees: dict[str, set[int]] = defaultdict(set)  # unit key -> callee fn idx
        self.call_sites: dict[tuple[str, int], list[int]] = defaultdict(list)
        for c in ctx.calls:
            if c.get("dynamic"):
                continue
            callee = ctx.resolve_function(c["name"], c["line"], c["h"])
            if callee is None:
                continue
            u = self.unit_of(c["fn"], c["h"])
            if u.fn == callee:
                continue  # recursion
            self.callers[callee].add(u.key)
            self.callees[u.key].add(callee)
            self.call_sites[(u.key, callee)].append(c["line"])
        self.var_access: dict[str, dict[str, dict]] = defaultdict(lambda: defaultdict(lambda: {"read": [], "write": [], "mutate": []}))
        for r in ctx.var_rows:
            u = self.unit_of(r["fn"], r["h"])
            kind = "read" if r["kind"] == "read" else "mutate" if r["kind"] == "mutate" else "write"
            self.var_access[r["key"]][u.key][kind].append(r["line"])
            if r["kind"] == "readwrite":
                self.var_access[r["key"]][u.key]["read"].append(r["line"])
        self.runspace_unresolved = g.runspace_unresolved

    # ---- line scan: boundary hits, mentions, config keys -----------------------------------------------
    def _scan_lines(self) -> None:
        lines = self.ctx.lines
        self.hits: dict[str, list[tuple[int, str, str]]] = {k: [] for k in self.keys}  # comp -> (line, label, kind)
        self.mentions: dict[str, list[int]] = {k: [] for k in self.keys}
        self.cfg_hits: list[tuple[int, str, str, bool]] = []  # (line, section, key, is_write)
        self.scope_lines: list[int] = []
        self.global_lines: list[int] = []
        self.code_lines: list[bool] = [False] * (len(lines) + 1)
        for i, text in enumerate(lines, 1):
            s = text.strip()
            if not s or s.startswith("#"):
                continue
            self.code_lines[i] = True
            for k, spec in self.specs.items():
                for b in spec.boundary:
                    if b.rx.search(text):
                        self.hits[k].append((i, b.label, b.kind))
                if spec.mention.search(text):
                    self.mentions[k].append(i)
            for m in CFG_RE.finditer(text):
                after = text[m.end() :]
                self.cfg_hits.append((i, m.group(1), m.group(2) or "", bool(re.match(r"\s*=(?!=)", after))))
            if SCOPE_SENSITIVE_RE.search(text):
                self.scope_lines.append(i)
            if GLOBAL_RE.search(text):
                self.global_lines.append(i)
        self._hit_lines = {k: [h[0] for h in v] for k, v in self.hits.items()}
        self._cfg_lines = [h[0] for h in self.cfg_hits]
        # first-seen spelling of every variable (the analysis keys are lower-case)
        self.var_names: dict[str, str] = {}
        for m in VAR_TOKEN_RE.finditer(self.ctx.source_text):
            self.var_names.setdefault(m.group(1).lower(), m.group(1))

    def disp(self, var: str) -> str:
        """Variable key -> the name as written in the script."""
        key = var.split(":")[-1]
        return self.var_names.get(key, key)

    def hits_in(self, comp: str, start: int, end: int, kinds: tuple[str, ...] = ("transport",)) -> list[tuple[int, str, str]]:
        v = self.hits[comp]
        lo = bisect_left(self._hit_lines[comp], start)
        hi = bisect_right(self._hit_lines[comp], end)
        return [h for h in v[lo:hi] if h[2] in kinds]

    # ---- verdicts -------------------------------------------------------------------------------------------
    def _verdicts(self) -> None:
        self.rel: dict[str, dict[str, str]] = {k: {} for k in self.keys}  # comp -> unit key -> verdict
        self.why: dict[str, dict[str, list[str]]] = {k: defaultdict(list) for k in self.keys}
        fn_units = [u for u in self.units.values() if u.kind == "function"]
        for comp, spec in self.specs.items():
            rel = self.rel[comp]
            for u in self.units.values():
                if u.kind not in ("function",):
                    continue  # top-level handlers join a component only through _assign_main_handlers
                transport = self.hits_in(comp, u.line, u.end)
                if not transport:
                    continue
                labels = ", ".join(f"{k} x{v}" for k, v in Counter(h[1] for h in transport).most_common(3))
                if len(transport) >= 2 or spec.name_match(u.name):
                    rel[u.key] = "core"
                    self.why[comp][u.key].append("boundary: " + labels)
                else:
                    rel[u.key] = "incidental"
                    self.why[comp][u.key].append("one boundary mention in a function that is not named for the component: " + labels)
        # State specific to a component: variables its boundary units use and no other component's boundary units use
        # (shared infrastructure such as the configuration object or the main form is excluded this way).
        self.comp_vars: dict[str, set[str]] = {}
        core_by_comp = {c: {k for k, v in self.rel[c].items() if v == "core"} for c in self.keys}
        for comp, spec in self.specs.items():
            mine: set[str] = set()
            for var, by in self.var_access.items():
                users = set(by)
                if not users & core_by_comp[comp]:
                    continue
                if any(users & core_by_comp[o] for o in self.keys if o != comp):
                    continue
                if spec.var_match(var) or len(users & core_by_comp[comp]) >= 2:
                    mine.add(var)
            self.comp_vars[comp] = mine
        # support (name-matched functions tied to the component) chains outward from the core until nothing changes
        changed = True
        while changed:
            changed = False
            for comp, spec in self.specs.items():
                rel = self.rel[comp]
                members = {k for k, v in rel.items() if v in MEMBER_VERDICTS}
                for u in fn_units:
                    if u.key in rel or u.nested or not spec.name_match(u.name):
                        continue
                    state = sum(1 for v in self.comp_vars[comp] if u.key in self.var_access[v])
                    cfg = bool(self.cfg_in(spec.cfg_section, u.line, u.end)) or bool(self.hits_in(comp, u.line, u.end, ("config",)))
                    calls_member = any(self.fn_unit[c].key in members for c in self.callees.get(u.key, ()))
                    called_by_member = bool(self.callers.get(u.fn, set()) & members)
                    if state or cfg or calls_member or called_by_member:
                        rel[u.key] = "support"
                        self.why[comp][u.key].append(
                            "name match + "
                            + ", ".join(x for x, ok in (("component state", state), ("component settings", cfg), ("calls a member", calls_member), ("called by a member", called_by_member)) if ok)
                        )
                        changed = True
        for comp, spec in self.specs.items():
            for u in fn_units:
                if u.key not in self.rel[comp] and not u.nested and spec.name_match(u.name):
                    self.rel[comp][u.key] = "name-only"
                    self.why[comp][u.key].append("name matches; no call, state, settings or boundary evidence")
        # support by callers: not name-matched, only ever called from inside the component. Units that are
        # members of several components (hubs, e.g. a settings dialog) do not count as "inside".
        self._support_by_callers()

    def _support_by_callers(self) -> None:
        fn_units = [u for u in self.units.values() if u.kind == "function"]
        changed = True
        while changed:
            changed = False
            for comp in self.keys:
                rel = self.rel[comp]
                members = {k for k, v in rel.items() if v in MEMBER_VERDICTS and not self._is_hub(k)}
                for u in fn_units:
                    if u.key in rel or u.nested:
                        continue
                    cs = self.callers.get(u.fn, set())
                    if cs and cs <= members:
                        rel[u.key] = "support"
                        self.why[comp][u.key].append("only called from this component")
                        changed = True

    def cfg_in(self, section: str, start: int, end: int) -> list[tuple[int, str, str, bool]]:
        """Configuration keys `$Cfg.<section>.<key>` referenced on lines start..end."""
        if not section:
            return []
        i = bisect_left(self._cfg_lines, start)
        j = bisect_right(self._cfg_lines, end)
        return [h for h in self.cfg_hits[i:j] if h[1] == section]

    def exclusive_comps(self, var: str) -> list[str]:
        """Components that own a variable. Empty for infrastructure (written by ordinary application code too)."""
        home = self.var_home.get(var, "main")
        parts = home[7:].split("+") if home.startswith("shared:") else [home]
        return [p for p in parts if p in self.keys] if "main" not in parts else []

    def line_evidence(self, start: int, end: int, comps: tuple[str, ...] | None = None) -> dict[int, set[str]]:
        """line -> components that line is about (boundary hits, component settings, calls to member functions, owned variables)."""
        ctx = self.ctx
        comps = comps or tuple(self.keys)
        per_line: dict[int, set[str]] = defaultdict(set)
        member_fn = {c: {self.units[k].fn for k, v in self.rel[c].items() if v in MEMBER_VERDICTS and self.units[k].kind == "function"} for c in comps}
        for comp in comps:
            spec = self.specs[comp]
            for ln, _, _ in self.hits_in(comp, start, end, ("transport", "config")):
                per_line[ln].add(comp)
            for ln, *_ in self.cfg_in(spec.cfg_section, start, end):
                per_line[ln].add(comp)
        for c in ctx.calls:
            if start <= c["line"] <= end and not c.get("dynamic"):
                callee = ctx.resolve_function(c["name"], c["line"], c["h"])
                if callee is None:
                    continue
                for comp in comps:
                    if callee in member_fn[comp]:
                        per_line[c["line"]].add(comp)
        for r in ctx.var_rows:
            if start <= r["line"] <= end:
                for comp in self.exclusive_comps(r["key"]):
                    if comp in comps:
                        per_line[r["line"]].add(comp)
        return per_line

    def _assign_main_handlers(self) -> None:
        """A top-level handler belongs to a component only when the evidence is one-sided: it touches only that component
        (2+ evidence lines), or has at least 8 evidence lines and at least 4x those of any other component. Orchestration
        handlers (startup, the meeting scheduler, form closing) touch several components and stay in the main application."""
        for u in self.units.values():
            if u.kind != "main-handler":
                continue
            if any(self.rel[c].get(u.key) in MEMBER_VERDICTS for c in self.keys):
                continue
            score = Counter()
            for comps in self.line_evidence(u.line, u.end).values():
                for c in comps:
                    score[c] += 1
            if not score:
                continue
            (top, n), *rest = score.most_common()
            second = rest[0][1] if rest else 0
            # orchestration: calls into several functions that are neither this component nor shared utilities
            top_fns = {self.units[k].fn for k, v in self.rel[top].items() if v in MEMBER_VERDICTS and self.units[k].kind == "function"}
            foreign = {
                self.ctx.functions[c].name
                for c in self.callees.get(u.key, ())
                if c not in top_fns and self.ctx.functions[c].area not in ("core_util", "ui_helpers", "settings_config")
            }
            if len(foreign) > 3:
                continue
            if (second == 0 and n >= 2) or (n >= 8 and n >= 4 * second):
                self.rel[top][u.key] = "support"
                self.why[top][u.key] = [f"handler is one-sided toward this component ({n} evidence lines" + (f" vs {second} for another)" if second else ", no other component)")]

    def _is_hub(self, ukey: str) -> bool:
        """Member of more than one component by evidence."""
        return sum(1 for c in self.keys if self.rel[c].get(ukey) in MEMBER_VERDICTS) > 1

    def _add_touches(self) -> None:
        """Outside the component but using it: calls a member function or uses a variable whose home is the component."""
        for comp in self.keys:
            members = {k for k, v in self.rel[comp].items() if v in MEMBER_VERDICTS}
            member_fns = {self.units[k].fn for k in members if self.units[k].kind == "function"}
            homed = {v for v, h in self.var_home.items() if h == comp}
            for u in self.units.values():
                if self.rel[comp].get(u.key) in MEMBER_VERDICTS:
                    continue
                calls = [c for c in self.callees.get(u.key, ()) if c in member_fns]
                cvars = [v for v in homed if u.key in self.var_access[v]]
                if calls or cvars:
                    self.rel[comp].setdefault(u.key, "touches")
                    self.why[comp][u.key].append(f"calls {len(calls)} function(s) / uses {len(cvars)} variable(s) of the component")

    def _cand_var_count(self, u: Unit, spec: Spec) -> int:
        return sum(1 for v, by in self.var_access.items() if u.key in by and spec.var_match(v))

    def members(self, comp: str) -> list[Unit]:
        return [self.units[k] for k, v in self.rel[comp].items() if v in MEMBER_VERDICTS]

    def verdict(self, comp: str, unit: Unit) -> str:
        return self.rel[comp].get(unit.key, "none")

    def assigned(self, unit: Unit) -> list[str]:
        """Components whose core/support this unit is. [] means the main application."""
        return [c for c in self.keys if self.rel[c].get(unit.key) in MEMBER_VERDICTS]

    def component_of(self, unit: Unit) -> str:
        a = self.assigned(unit)
        if not a:
            return "main"
        return a[0] if len(a) == 1 else "+".join(sorted(a))

    # ---- variables ------------------------------------------------------------------------------------------
    def _variables(self) -> None:
        """Home of every script variable, decided by who WRITES it from functions and handlers.

        Top-level code only initialises state, so it never makes the main application an owner. A variable written
        only by one component's code belongs to that component; written by several components, or by ordinary
        application functions as well, it is shared. A variable nobody writes from a function is homed by its readers,
        and by its name only when nothing else is known.
        """
        self.var_home: dict[str, str] = {}
        for var, by in self.var_access.items():
            writers = [k for k, x in by.items() if k != "main" and (x["write"] or x["mutate"])]
            readers = [k for k in by if k != "main"]
            wcomps: set[str] = set()
            main_app_writes = False
            for k in writers:
                a = self.assigned(self.units[k])
                if a:
                    wcomps.update(a)
                else:
                    main_app_writes = True
            if wcomps and not main_app_writes:
                self.var_home[var] = next(iter(wcomps)) if len(wcomps) == 1 else "shared:" + "+".join(sorted(wcomps))
            elif wcomps:
                self.var_home[var] = "shared:" + "+".join(sorted(wcomps | {"main"}))
            elif main_app_writes:
                self.var_home[var] = "main"
            else:
                rcomps: set[str] = set()
                outsider = False
                for k in readers:
                    a = self.assigned(self.units[k])
                    if a:
                        rcomps.update(a)
                    else:
                        outsider = True
                if len(rcomps) == 1 and not outsider:
                    self.var_home[var] = next(iter(rcomps))
                elif not readers:
                    by_name = [k for k, s in self.specs.items() if s.var_match(var)]
                    self.var_home[var] = f"by-name:{by_name[0]}" if by_name else "main"
                else:
                    self.var_home[var] = "main"
