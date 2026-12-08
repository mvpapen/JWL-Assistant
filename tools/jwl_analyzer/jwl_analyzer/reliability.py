"""Reliability analysis: is a failure handled and logged, or does it silently disappear?

Three questions are answered from evidence in the AST:

1. What does a catch block do? (logs / surfaces to the operator / rethrows / is empty / returns a default)
2. How does a function behave when something inside it fails? (throws to its caller / handles and logs /
   handles silently), propagated through the call graph.
3. What would be lost if a failure were swallowed? (an OBS action, a mixer send, a file write, ... or
   nothing that matters, such as a cosmetic UI refresh)
"""

from __future__ import annotations

import re
import tomllib
from collections import defaultdict
from dataclasses import dataclass, replace
from functools import cached_property
from pathlib import Path

from .context import AnalysisContext

DEFAULT_CONFIG = Path(__file__).resolve().parent / "reliability.toml"

# Catch kinds
LOGS, SURFACES, RETHROWS, EMPTY, DEFAULT, OTHER = "logs", "surfaces", "rethrows", "empty", "default", "other"
# Try dispositions: what happens to a failure inside a try body
LOGGED, RETHROWN, HANDLED_OTHER, SILENT, PARTIAL = "logged", "rethrown", "handled-other", "silent", "partial"

# Effect kinds, strongest first. The first that applies becomes the finding's category.
ACTION_KINDS = ("obs-action", "mixer-action", "network-action", "external-action", "file-write", "process-control", "uia-action")
CATEGORY_ORDER = (*ACTION_KINDS, "obs-query", "query", "cleanup", "lifecycle", "ui-property")


def _rx(patterns: list[str]) -> list[re.Pattern]:
    return [re.compile(p, re.I) for p in patterns]


READ_NAME_RE = re.compile(r"Status|Ping|Online|Discover|Probe", re.I)


def _any(rxs: list[re.Pattern], text: str) -> bool:
    return any(r.search(text) for r in rxs)


@dataclass(frozen=True)
class Effect:
    kind: str
    tier: str | None  # obs tier: live-output / persistent / other-action / query
    source: str  # the call or member that has the effect
    mode: str | None  # failure mode of the callee when `source` is a user function
    evidence: str
    strength: str = "primitive"  # 'primitive' (seen in code) or 'name' (inferred from a function name only)


@dataclass(frozen=True)
class FnMode:
    mode: str  # throws | logs | swallows | handles | partial | unguarded
    evidence: str
    guard_line: int | None = None


@dataclass(frozen=True)
class Terminal:
    """Where a failure ends up after following it outward through callers."""

    kind: str  # logged | handled-other | silent | uncaught-handler | uncaught-top | uncaught-runspace | no-callers | propagates
    line: int  # the try/call line where it ends up
    function: str


class Config:
    def __init__(self, raw: dict) -> None:
        lg, obs = raw["logging"], raw["obs"]
        self.loggers = _rx(lg["loggers"])
        self.surfaces = _rx(lg["surfaces"])
        self.obs_primitives = {p.lower() for p in obs["primitives"]}
        self.obs_live = _rx(obs["live_output"])
        self.obs_persistent = _rx(obs["persistent"])
        self.obs_query = _rx(obs["query"])
        self.dyn_action = {m.lower() for m in obs["dynamic_action_members"]}
        self.dyn_query = {m.lower() for m in obs["dynamic_query_members"]}
        self.critical = _rx(raw["critical"]["function_patterns"])
        ef = raw["effects"]
        self.action_verbs = {v.lower() for v in ef["action_verbs"]}
        self.ui_name = re.compile(ef["ui_name_pattern"], re.I)
        self.cleanup_name = re.compile(ef["cleanup_name_pattern"], re.I)
        self.external_areas = set(ef["external_areas"])
        b = raw["builtins"]
        self.file_write, self.process, self.network, self.pure = _rx(b["file_write"]), _rx(b["process"]), _rx(b["network"]), _rx(b["pure"])
        m = raw["members"]
        self.m = {k: {x.lower() for x in v} for k, v in m.items() if isinstance(v, list)}
        self.m["benign"] |= self.m.pop("pure_lookup", set())
        self.uia_read = re.compile(m["uia_read_pattern"], re.I)


def load_config(path: Path | None = None) -> Config:
    return Config(tomllib.loads((path or DEFAULT_CONFIG).read_text(encoding="utf-8")))


class Reliability:
    def __init__(self, ctx: AnalysisContext, cfg: Config | None = None) -> None:
        self.ctx = ctx
        self.cfg = cfg or load_config()
        self.tries: list[dict] = ctx.tries  # row index == try id
        self.calls_by_try: dict[int, list[dict]] = defaultdict(list)
        self.callers_calls: dict[int, list[dict]] = defaultdict(list)
        self.tries_by_fn: dict[int, list[dict]] = defaultdict(list)
        for t in self.tries:
            if t["fn"] >= 0 and t["h"] < 0:
                self.tries_by_fn[t["fn"]].append(t)
        self._callee: dict[int, int | None] = {}
        for i, c in enumerate(ctx.calls):
            if c["tr"] >= 0:
                self.calls_by_try[c["tr"]].append(c)
            if not c.get("dynamic"):
                callee = ctx.resolve_function(c["name"], c["line"], c["h"])
                self._callee[i] = callee
                if callee is not None:
                    self.callers_calls[callee].append(c)
        self._call_index = {id(c): i for i, c in enumerate(ctx.calls)}
        self._fn_effects: dict[int, tuple[Effect, ...]] = {}
        self._receive_scopes: dict[tuple[int, int], bool] = {}

    # ---- catch blocks -----------------------------------------------------------------------
    def catch_kind(self, catch: dict) -> str:
        if catch["throws"]:
            return RETHROWS
        cmds = catch["cmds"]
        if any(_any(self.cfg.loggers, c) for c in cmds):
            return LOGS
        if any(_any(self.cfg.surfaces, c) for c in cmds):
            return SURFACES
        if catch["empty"]:
            return EMPTY
        if catch["trivial"]:
            return DEFAULT
        return OTHER

    def try_disposition(self, t: dict) -> str:
        """What happens to a failure raised directly in this try body."""
        if not t["catchAll"]:
            return PARTIAL  # only specific exception types are caught; anything else escapes
        kinds = [self.catch_kind(c) for c in t["catches"]]
        if any(k in (LOGS, SURFACES) for k in kinds):
            return LOGGED
        if RETHROWS in kinds:
            return RETHROWN
        if OTHER in kinds:
            return HANDLED_OTHER
        return SILENT

    def logging_evidence(self, t: dict) -> str:
        for c in t["catches"]:
            logged = [x for x in c["cmds"] if _any(self.cfg.loggers, x) or _any(self.cfg.surfaces, x)]
            if logged:
                return f"catch at L{t['line']}-{t['end']} calls {logged[0]}"
        return f"catch at L{t['line']}"

    # ---- function failure modes ---------------------------------------------------------------
    def _escapes(self, tr: int) -> bool:
        return tr < 0 or not self.tries[tr]["catchAll"]

    @cached_property
    def throwing(self) -> set[int]:
        """Functions an exception can escape from, found as a fixed point over the call graph."""
        ctx = self.ctx
        throws: set[int] = set()
        for th in ctx.throws:
            if th["fn"] >= 0 and th["h"] < 0 and self._escapes(th["tr"]):
                throws.add(th["fn"])
        immediate = [(c, self._callee.get(i)) for i, c in enumerate(ctx.calls) if c["fn"] >= 0 and c["h"] < 0 and self._callee.get(i) is not None]
        changed = True
        while changed:
            changed = False
            for c, callee in immediate:
                if c["fn"] not in throws and callee in throws and self._escapes(c["tr"]):
                    throws.add(c["fn"])
                    changed = True
        return throws

    def whole_body_try(self, idx: int) -> dict | None:
        """The try that guards the function's whole body: a top-level statement of the body that is either
        the only statement or covers most of it (a few guard statements before it are fine)."""
        f = self.ctx.functions[idx]
        body = f.end - f.start + 1
        best, best_span = None, 0
        for t in self.tries_by_fn.get(idx, ()):
            if not t.get("fnTop"):
                continue
            span = t["end"] - t["line"] + 1
            if t["line"] <= f.start + 12 and (t.get("fnStmts") == 1 or span >= 0.6 * body) and span > best_span:
                best, best_span = t, span
        return best

    @cached_property
    def _modes(self) -> dict[int, FnMode]:
        modes: dict[int, FnMode] = {}
        for f in self.ctx.functions:
            if f.idx in self.throwing:
                modes[f.idx] = FnMode("throws", "an exception can escape (explicit throw or an unprotected call to a function that throws)")
                continue
            t = self.whole_body_try(f.idx)
            if t is None:
                partial = any(self.try_disposition(x) == LOGGED for x in self.tries_by_fn.get(f.idx, ()))
                modes[f.idx] = FnMode("partial" if partial else "unguarded", "no try/catch covers the function body")
                continue
            d = self.try_disposition(t)
            if d == LOGGED:
                modes[f.idx] = FnMode("logs", f"whole-body try (L{t['line']}-{t['end']}): {self.logging_evidence(t)}", t["line"])
            elif d == SILENT:
                modes[f.idx] = FnMode("swallows", f"whole-body try (L{t['line']}-{t['end']}) with a catch that neither logs nor rethrows", t["line"])
            elif d == HANDLED_OTHER:
                modes[f.idx] = FnMode("handles", f"whole-body try (L{t['line']}-{t['end']}) with a catch that does something else", t["line"])
            else:
                modes[f.idx] = FnMode("partial", f"whole-body try (L{t['line']}-{t['end']}) catches only specific exception types", t["line"])
        return modes

    def function_mode(self, idx: int) -> FnMode:
        return self._modes[idx]

    # ---- effects ------------------------------------------------------------------------------
    def obs_request(self, c: dict) -> tuple[str, str]:
        """(request type, tier) for a call to an OBS request primitive."""
        text = c["text"]
        m = re.search(r"\s(?:-RequestType\s+)?['\"](\w+)['\"]", text)
        if m:
            req = m.group(1)
            if _any(self.cfg.obs_live, req):
                return req, "live-output"
            if _any(self.cfg.obs_persistent, req):
                return req, "persistent"
            if _any(self.cfg.obs_query, req):
                return req, "query"
            return req, "other-action"
        m = re.search(r"\s\$[\w:]+\.(\w+)", text)
        if m:
            member = m.group(1).lower()
            if member in self.cfg.dyn_action:
                return f"<dynamic .{m.group(1)}>", "live-output"
            if member in self.cfg.dyn_query:
                return f"<dynamic .{m.group(1)}>", "query"
        return "<dynamic>", "other-action"

    def _member_effect(self, name: str, target: str) -> Effect | None:
        n = name.lower()
        m = self.cfg.m
        src = f"{target}.{name}"
        if n in m["benign"]:
            return None
        if "sendkeys" in target.lower() or "sendkeys" in src.lower():
            return Effect("uia-action", None, src, None, "SendKeys sends keystrokes to another application")
        if n in m["net_send"]:
            return Effect("network-action", None, src, None, f".{name}() sends or connects over the network")
        if n in m["net_receive"]:
            return Effect("probe-receive", None, src, None, f".{name}() waits for a network reply")
        if n in m["process"] or (n == "start" and "process" in target.lower()):
            return Effect("process-control", None, src, None, f".{name}() controls a process")
        if n in m["file_write"]:
            return Effect("file-write", None, src, None, f".{name}() changes the file system")
        if n in m["file_read"]:
            return Effect("query", None, src, None, f".{name}() reads from the file system")
        if n in m["uia_action"]:
            return Effect("uia-action", None, src, None, f".{name}() acts on another application or UI Automation element")
        if n in m["uia_read"]:
            return Effect("uia-read", None, src, None, f".{name}() reads a UI Automation element")
        if n in m["cleanup"]:
            return Effect("cleanup", None, src, None, f".{name}() releases or stops something")
        if n in m["lifecycle"]:
            return Effect("lifecycle", None, src, None, f".{name}() is runtime plumbing (async/locks/timers/socket options)")
        if n in m["ui"]:
            return Effect("ui-property", None, src, None, f".{name}() updates the UI")
        return None

    def _name_effect(self, idx: int) -> Effect | None:
        """Fallback for a user function with no visible primitive effect: judge by name, area and verb."""
        f = self.ctx.functions[idx]
        verb = f.name.split("-")[0].lower()
        if self.cfg.ui_name.search(f.name):
            return Effect("ui-property", None, f.name, None, "name indicates UI-only work", "name")
        if self.cfg.cleanup_name.search(f.name):
            return Effect("cleanup", None, f.name, None, "name indicates cleanup", "name")
        if f.area in self.cfg.external_areas and verb in self.cfg.action_verbs:
            kind = {"obs": "obs-action", "xr_mixer": "mixer-action"}.get(f.area, "external-action")
            return Effect(kind, "other-action" if kind == "obs-action" else None, f.name, None, f"{verb} verb in the {f.area} area (name only)", "name")
        if verb in ("get", "test", "find", "read", "resolve", "convert", "is", "has"):
            return Effect("query", None, f.name, None, "read-only by name", "name")
        return None

    def _disp_mode(self, tr: int) -> str:
        """What happens to a primitive's failure at the point it occurs: the disposition of the try
        that encloses it, or 'throws' (it propagates out of the function) when nothing catches it."""
        if tr < 0:
            return "throws"
        return {LOGGED: "logs", SILENT: "swallows", HANDLED_OTHER: "handles", RETHROWN: "throws", PARTIAL: "throws"}[self.try_disposition(self.tries[tr])]

    def _in_scope(self, row: dict, idx: int) -> bool:
        """Is this call/member row part of function `idx`'s own body (including its own runspace block)?"""
        f = self.ctx.functions[idx]
        if f.rs >= 0:
            return self.ctx.runspace_group(row["h"]) == f.rs
        return row["h"] < 0

    def function_effects(self, idx: int, depth: int = 0) -> tuple[Effect, ...]:
        """What a user function does to the outside world on its success path.

        Only primitive evidence counts (OBS requests, file/process/network commands, network and
        process members) and only action kinds propagate. Calls inside catch blocks are error handling,
        and logger calls are not an effect of their callers, so both are ignored. Depth is capped so a
        distant helper cannot define what a caller "does". Each effect carries the failure mode at the
        function boundary: 'logs' / 'swallows' mean the failure never reaches the caller; 'throws' means
        it does.
        """
        if idx in self._fn_effects:
            return self._fn_effects[idx]
        self._fn_effects[idx] = ()  # recursion guard
        out: list[Effect] = []
        ctx = self.ctx
        for c in self._calls_of(idx):
            if c.get("ic") or _any(self.cfg.loggers, c["name"]) or _any(self.cfg.surfaces, c["name"]):
                continue
            e = self.call_effect(c, depth + 1, inner=True)
            if e and e.kind in ACTION_KINDS:
                mode = e.mode if e.mode not in (None, "throws") else self._disp_mode(c["tr"])
                out.append(replace(e, mode=mode))
        for m in ctx.members:
            if m["fn"] == idx and self._in_scope(m, idx):
                e = self._member_effect(m["member"], m["target"])
                if e and e.kind in ACTION_KINDS:
                    out.append(replace(e, mode=self._disp_mode(m.get("tr", -1))))
        result = tuple(dict.fromkeys(out))
        self._fn_effects[idx] = result
        return result

    @cached_property
    def _calls_by_fn(self) -> dict[int, list[dict]]:
        d: dict[int, list[dict]] = defaultdict(list)
        for c in self.ctx.calls:
            if c["fn"] >= 0 and not c.get("dynamic") and self._in_scope(c, c["fn"]):
                d[c["fn"]].append(c)
        return d

    def _calls_of(self, idx: int) -> list[dict]:
        return self._calls_by_fn.get(idx, [])

    def call_effect(self, c: dict, depth: int = 0, inner: bool = False) -> Effect | None:
        """Effect of one call. `inner` is set when evaluating a callee's own body (primitive evidence only)."""
        name = c["name"]
        lname = name.lower()
        if _any(self.cfg.loggers, name) or _any(self.cfg.surfaces, name):
            return None  # logging is the handler, not an effect of what it reports
        if lname in self.cfg.obs_primitives:
            req, tier = self.obs_request(c)
            kind = "obs-query" if tier == "query" else "obs-action"
            return Effect(kind, tier, f"{name} {req}", "throws", f"OBS request {req} ({tier})")
        callee = self._callee.get(self._call_index.get(id(c), -1))
        if callee is not None:
            f = self.ctx.functions[callee]
            mode = self.function_mode(callee).mode
            inner_effects = self.function_effects(callee, depth) if depth < 3 else ()
            ranked = sorted(inner_effects, key=lambda e: ACTION_KINDS.index(e.kind) if e.kind in ACTION_KINDS else 99)
            best = ranked[0] if ranked else None
            # A callee whose name says UI-only work stays UI-class unless it holds a strong primitive
            # (an OBS request or a mixer send) -- names are weaker evidence than code, so code wins there.
            if best is not None and self.cfg.ui_name.search(f.name) and best.kind not in ("obs-action", "mixer-action"):
                best = None
            if best is None and not inner:
                best = self._name_effect(callee)
            if best is None:
                return None
            kind = best.kind
            verb = f.name.split("-")[0].lower()
            if kind in ("network-action", "mixer-action") and best.strength == "primitive" and (
                verb in ("get", "test", "find", "read", "resolve", "scan", "discover", "check") or READ_NAME_RE.search(f.name)
            ):
                # A socket used to ask a question (ping, status, discovery), not to change anything.
                return Effect("query", None, f.name, mode, f"{f.name} only probes over the network (read-style name)", "name")
            if kind == "network-action" and f.area == "xr_mixer":
                kind = "mixer-action"
            # Failure mode as seen from the caller: what happened to the primitive's failure inside the
            # callee. A name-only effect has no primitive, so use the callee's own whole-body behaviour.
            emode = best.mode if best.strength == "primitive" and best.mode is not None else mode
            return Effect(kind, best.tier, f.name, emode, f"{f.name}: {best.evidence}", best.strength)
        if _any(self.cfg.file_write, name):
            return Effect("file-write", None, name, None, f"{name} writes to disk")
        if _any(self.cfg.process, name):
            return Effect("process-control", None, name, None, f"{name} controls a process")
        if _any(self.cfg.network, name):
            return Effect("network-action", None, name, None, f"{name} uses the network")
        if _any(self.cfg.pure, name):
            return Effect("query", None, name, None, "read-only/neutral command") if re.match(r"(get|test|find|resolve)-", lname) else None
        return Effect("unknown", None, name, None, "command not recognised")

    # ---- per-try analysis ---------------------------------------------------------------------
    def try_effects(self, t: dict) -> tuple[list[Effect], list[str]]:
        """Effects of what a try body does directly, plus member calls the vocabulary does not recognise."""
        out: list[Effect] = []
        unrecognised: list[str] = []
        for c in self.calls_by_try.get(t["id"], ()):
            e = self.call_effect(c)
            if e:
                out.append(e)
        for mem in t["members"]:
            target, _, name = mem.rpartition(".")
            e = self._member_effect(name, target)
            if e:
                out.append(e)
            elif name.lower() not in self.cfg.m["benign"]:
                unrecognised.append(mem)
        return out, unrecognised

    @cached_property
    def _scope_tries(self) -> dict[tuple[int, int], list[dict]]:
        d: dict[tuple[int, int], list[dict]] = defaultdict(list)
        for t in self.tries:
            d[(t["fn"], t["h"])].append(t)
        return d

    def _scope_has_receive(self, t: dict) -> bool:
        """Does the same function/runspace block also wait for network replies?"""
        key = (t["fn"], t["h"])
        if key not in self._receive_scopes:
            self._receive_scopes[key] = any(
                m["fn"] == t["fn"] and m["h"] == t["h"] and m["member"].lower() in self.cfg.m["net_receive"] for m in self.ctx.members
            )
        return self._receive_scopes[key]

    def span_member_kinds(self, t: dict) -> set[str]:
        """Member-effect kinds anywhere inside this try, including nested tries (e.g. a send in the outer
        try and the matching receive in an inner one)."""
        kinds: set[str] = set()
        for x in self._scope_tries.get((t["fn"], t["h"]), ()):
            if t["line"] <= x["line"] and x["end"] <= t["end"]:
                for mem in x["members"]:
                    target, _, name = mem.rpartition(".")
                    e = self._member_effect(name, target)
                    if e:
                        kinds.add(e.kind)
        return kinds

    def hidden_unknowns(self, idx: int, depth: int = 0, seen: frozenset[int] = frozenset()) -> list[str]:
        """Commands and members inside user function `idx` (and its callees, 2 hops) that the vocabulary cannot judge.

        An unfamiliar call is never treated as harmless: when a helper hides one, a catch around the helper
        is reported as unclassified instead of 'internal-call'.
        """
        if idx in seen:
            return []
        seen = seen | {idx}
        name = self.ctx.functions[idx].name
        out: list[str] = []
        for c in self._calls_of(idx):
            if c.get("ic") or _any(self.cfg.loggers, c["name"]) or _any(self.cfg.surfaces, c["name"]):
                continue
            callee = self._callee.get(self._call_index.get(id(c), -1))
            if callee is not None:
                if depth < 2:
                    out += self.hidden_unknowns(callee, depth + 1, seen)
                continue
            e = self.call_effect(c, 0, inner=True)
            if e and e.kind == "unknown":
                out.append(f"{name}: {c['name']}")
        for m in self.ctx.member_calls:
            if m["fn"] == idx and self._in_scope(m, idx) and not m.get("ic"):
                if self._member_effect(m["member"], m["target"]) is None and m["member"].lower() not in self.cfg.m["benign"]:
                    out.append(f"{name}: .{m['member']}()")
        return out

    def _confidence(self, category: str, effects: list[Effect]) -> str:
        """How well the evidence supports the category (and so the severity)."""
        if category == "unclassified":
            return "uncertain"
        if category in ("network-probe", "ui-automation-read", "internal-call"):
            return "inferred"  # judged from heuristics or from callee bodies, not from a primitive in the try itself
        top = next((e for e in effects if e.kind == category), None)
        if top is not None and top.strength == "name":
            return "name-only"
        if top is not None and "<dynamic" in top.source:
            return "inferred"  # the OBS request type is computed at run time
        return "confirmed"

    def classify(self, t: dict, catch: dict) -> dict:
        """Category, tier, severity and evidence for a silent catch (empty or returning a default)."""
        effects, unrecognised = self.try_effects(t)
        reasons: list[str] = []
        kinds = {e.kind for e in effects}
        actions = [e for e in effects if e.kind in ACTION_KINDS]
        span_kinds = self.span_member_kinds(t) | kinds

        category = next((k for k in CATEGORY_ORDER if k in kinds), None)
        tier = next((e.tier for e in effects if e.kind == category and e.tier), None)
        if category == "obs-action":  # the most consequential tier among OBS actions wins
            order = ("live-output", "persistent", "other-action")
            tier = min((e.tier for e in effects if e.kind == "obs-action" and e.tier), key=lambda x: order.index(x) if x in order else 9, default=tier)

        owner = self.ctx.owner(t["fn"])
        owner_verb = owner.split("-")[0].lower()
        strong_actions = {"obs-action", "mixer-action", "external-action", "file-write", "process-control"}

        # request/response probe: sending then waiting for a reply, where "no reply" is the normal negative result
        probe = "probe-receive" in span_kinds and "network-action" in span_kinds
        block_receives = self._scope_has_receive(t)
        if probe and not (kinds & strong_actions):
            category = "network-probe"
            reasons.append("sends a request and waits for a reply: a missing reply is the expected negative result")
        elif "probe-receive" in kinds and category is None:
            category = "network-probe"
            reasons.append("waits for a network reply (timeouts are expected)")
        elif category == "network-action" and "mixer-action" not in kinds and block_receives and not (kinds & (strong_actions - {"mixer-action"})):
            category = "network-probe"
            reasons.append("the send is part of a request/reply exchange in the same block: a failed send reads as 'no reply'")
        elif category == "network-action" and owner_verb in ("find", "test", "get", "scan", "discover", "check", "probe"):
            category = "network-probe"
            reasons.append(f"inside a {owner_verb}-style function: a failed probe send reads as 'not found'")

        uia_read = "uia-read" in span_kinds or bool(self.cfg.uia_read.search(t["body"]))
        if uia_read and category in (None, "query", "ui-property", "cleanup", "lifecycle"):
            category = "ui-automation-read"
            reasons.append("reads UI Automation elements, which fail routinely when an element goes stale")

        if category is None:
            unknown = [e for e in effects if e.kind == "unknown"]
            helpers = [
                c
                for c in self.calls_by_try.get(t["id"], ())
                if self._callee.get(self._call_index.get(id(c), -1)) is not None
                and not _any(self.cfg.loggers, c["name"])
                and not _any(self.cfg.surfaces, c["name"])
            ]
            if unknown:
                category = "unclassified"
                reasons.append(f"calls not recognised: {', '.join(sorted({e.source for e in unknown})[:3])}")
            elif unrecognised:
                category = "unclassified"
                reasons.append(f"member calls not recognised: {', '.join(sorted(set(unrecognised))[:3])}")
            elif helpers:
                category = "internal-call"
                reasons.append(
                    "calls only this script's own helpers, and none of them performs an OBS request, network send, "
                    "or file/process operation within 3 calls: no external effect found"
                )
            elif t["propSets"]:
                category = "ui-property"
                reasons.append("only assigns properties (cosmetic if it fails)")
            else:
                category = "pure-expression"
                reasons.append("only reads values, assigns variables or logs: nothing external is lost")
        elif unrecognised and category in ("query", "ui-property", "ui-automation-read", "lifecycle"):
            # A recognised low-impact effect plus a call we cannot judge: do not claim it is cosmetic.
            reasons.append(f"also calls members not recognised ({', '.join(sorted(set(unrecognised))[:2])}); impact unknown")
            category, tier = "unclassified", None

        severity = self._base_severity(category, tier)
        top = next((e for e in effects if e.kind == category), None)

        # Unfamiliar calls inside helpers must not make a catch look harmless.
        if category in ("internal-call", "query", "obs-query", "cleanup", "lifecycle", "ui-property") and (
            category == "internal-call" or (top is not None and top.strength == "name")
        ):
            hidden_set: set[str] = set()
            for c in self.calls_by_try.get(t["id"], ()):
                callee_idx = self._callee.get(self._call_index.get(id(c), -1))
                if callee_idx is not None:
                    hidden_set.update(self.hidden_unknowns(callee_idx))
            hidden = sorted(hidden_set)
            if hidden:
                category, tier, top = "unclassified", None, None
                severity = self._base_severity(category, tier)
                reasons.append(f"a helper makes calls that are not recognised ({', '.join(hidden[:3])}); impact unknown")
        because = f" because {top.evidence}" if top else ""
        reasons.insert(0, f"{category}" + (f" ({tier})" if tier else "") + f" -> base {severity}{because}")

        # Evidence strength: an action inferred only from a function's name is reported at medium until
        # a visible OBS request, send, file or process operation confirms it.
        if category in ACTION_KINDS and severity == "high" and not any(e.kind == category and e.strength == "primitive" for e in effects):
            severity = "medium"
            reasons.append("action inferred from the callee's name only (no primitive found in its body): medium until confirmed")

        # Evidence-based downgrades
        redundant = False
        unlogged_actions = [e for e in actions if e.mode != "logs"]
        logged_actions = [e for e in actions if e.mode == "logs"]
        if logged_actions and not unlogged_actions and "unknown" not in kinds:
            redundant = True
            severity = "info"
            reasons.append("every state-changing callee already logs its own failures (" + "; ".join(sorted({e.evidence for e in logged_actions})[:2]) + "): this catch hides nothing further")
        else:
            if catch["hasComment"]:
                severity = _lower(severity)
                reasons.append("catch contains a comment (documented intent)")
            if catch["types"]:
                severity = _lower(severity)
                reasons.append("typed catch: only the named exception types are swallowed")

        # Evidence-based escalations
        if not redundant:
            if len(unlogged_actions) >= 2 and category not in ("network-probe",):
                severity = _raise(severity)
                reasons.append(f"{len(unlogged_actions)} state-changing operations share one silent try: an earlier failure silently skips the rest")
            if t["fn"] >= 0 and _any(self.cfg.critical, owner) and category in (*ACTION_KINDS, "obs-query", "query"):
                severity = _raise(severity)
                reasons.append(f"{owner} is an exit/shutdown path: a lost failure leaves state unknown")
        return {
            "category": category,
            "tier": tier,
            "severity": severity,
            "confidence": self._confidence(category, effects),
            "redundant": redundant,
            "effects": [{"kind": e.kind, "source": e.source, "callee_mode": e.mode} for e in effects if e.kind not in ("unknown",)][:8],
            "reasons": reasons,
        }

    @staticmethod
    def _base_severity(category: str, tier: str | None) -> str:
        if category == "obs-action":
            return "medium" if tier in ("other-action", None) else "high"
        return {
            "mixer-action": "high",
            "network-action": "high",
            "external-action": "high",
            "file-write": "medium",
            "process-control": "medium",
            "uia-action": "medium",
            "unclassified": "medium",
            "obs-query": "low",
            "query": "low",
            "cleanup": "low",
            "lifecycle": "low",
            "ui-property": "low",
            "ui-automation-read": "low",
            "network-probe": "low",
            "pure-expression": "low",
            "internal-call": "low",
        }.get(category, "medium")

    # ---- tracing a failure outward ----------------------------------------------------------------
    def trace_call(self, c: dict, depth: int = 4, path: tuple[int, ...] = ()) -> list[Terminal]:
        """Follow a failure raised by call `c` outward until something handles it (or nothing does)."""
        ctx = self.ctx
        owner = ctx.owner(c["fn"])
        tr = c["tr"]
        if tr >= 0:
            t = self.tries[tr]
            d = self.try_disposition(t)
            if d in (LOGGED, HANDLED_OTHER, SILENT):
                return [Terminal(d, t["line"], owner)]
            if d == RETHROWN:
                return self._escape(c["fn"], depth, path, c["line"])
        if c["h"] >= 0:
            return [Terminal("uncaught-runspace" if ctx.handler_kind(c["h"]) == "runspace" else "uncaught-handler", c["line"], owner)]
        if c["fn"] < 0:
            return [Terminal("uncaught-top", c["line"], owner)]
        return self._escape(c["fn"], depth, path, c["line"])

    def _escape(self, fn: int, depth: int, path: tuple[int, ...], line: int) -> list[Terminal]:
        owner = self.ctx.owner(fn)
        if depth <= 0 or fn in path:
            return [Terminal("propagates", line, owner)]
        callers = self.callers_calls.get(fn, [])
        if not callers:
            return [Terminal("no-callers", line, owner)]
        out: list[Terminal] = []
        for cc in callers:
            out += self.trace_call(cc, depth - 1, (*path, fn))
        return out


def _lower(s: str) -> str:
    order = ["info", "low", "medium", "high"]
    return order[max(1, order.index(s) - 1)] if s != "info" else s


def _raise(s: str) -> str:
    order = ["info", "low", "medium", "high"]
    return order[min(3, order.index(s) + 1)]
