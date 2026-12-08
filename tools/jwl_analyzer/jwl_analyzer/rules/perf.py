"""Performance-suspect rules (JWL101-JWL105) and the performance summary used in reports.

These are static heuristics: they point at code worth profiling, they do not measure time.
"""

from __future__ import annotations

import re
from collections import Counter, defaultdict, deque
from typing import Iterable

from ..context import AnalysisContext
from ..model import Finding
from . import rule
from .ui_blocking import sleep_ms

HEAVY_CMDS = {
    "get-process", "get-ciminstance", "get-wmiobject", "invoke-webrequest", "invoke-restmethod",
    "test-netconnection", "test-connection", "resolve-dnsname", "get-netadapter", "get-nettcpconnection",
    "get-service", "import-module", "get-childitem", "get-command",
}
IO_CMDS = {
    "get-content", "set-content", "add-content", "out-file", "get-itemproperty", "get-itempropertyvalue",
    "set-itemproperty", "convertfrom-json", "import-clixml", "export-clixml", "import-csv", "test-path",
}
READ_CMDS = {"get-content", "get-itemproperty", "get-itempropertyvalue", "import-clixml", "import-csv"}
HOT_EVENTS = {"Add_Paint", "Add_Tick", "Add_MouseMove", "Add_Resize", "Add_SizeChanged", "Add_DrawItem", "Add_MouseWheel"}
GDI_RE = re.compile(
    r"(?:Drawing\.|New-Object\s+(?:-TypeName\s+)?['\"]?|\[)(Font|Pen|SolidBrush|Bitmap|Graphics|StringFormat|TextureBrush|LinearGradientBrush|Region|Icon)\b"
)
GUARD_RE = re.compile(r"-as\s*\[type\]|\[type\]\s*['\"]|GetType\(\s*['\"]|-not\s*\(\s*['\"\[]|if\s*\(\s*-not\s*\(\s*\[", re.I)


def _is_tick(ctx: AnalysisContext, h: int) -> bool:
    return ctx.handler_event(h) == "Add_Tick"


def _is_ui_handler(ctx: AnalysisContext, h: int) -> bool:
    e = ctx.handler_event(h)
    return bool(e and e.startswith("Add_"))


def tick_reachable(ctx: AnalysisContext, max_depth: int = 3) -> dict[int, tuple[int, int]]:
    """function idx -> (depth, line of the Add_Tick handler that reaches it).

    Walks only immediate calls: a timer created inside a callee ticks later, on its own.
    """
    g = ctx.call_graph
    reach: dict[int, tuple[int, int]] = {}
    queue: deque[tuple[int, int, int]] = deque()
    for c in ctx.calls:
        if c["h"] >= 0 and _is_tick(ctx, c["h"]) and not c.get("dynamic"):
            callee = ctx.resolve_function(c["name"], c["line"], c["h"])
            if callee is not None and callee not in reach:
                reach[callee] = (1, ctx.handlers[c["h"]]["line"])
                queue.append((callee, 1, ctx.handlers[c["h"]]["line"]))
    while queue:
        node, depth, line = queue.popleft()
        if depth >= max_depth:
            continue
        for nxt in g.imm_edges.get(node, ()):
            if nxt >= 0 and nxt not in reach:
                reach[nxt] = (depth + 1, line)
                queue.append((nxt, depth + 1, line))
    return reach


@rule("JWL101", "Expensive operation in a UI handler or timer-tick path")
def expensive_in_ui_paths(ctx: AnalysisContext) -> Iterable[Finding]:
    reach = tick_reachable(ctx)
    for c in ctx.calls:
        name = c["name"].lower()
        heavy, io = name in HEAVY_CMDS, name in IO_CMDS
        if not (heavy or io):
            continue
        event = ctx.handler_event(c["h"])
        if event and event.startswith("Add_"):
            if event == "Add_Tick":
                sev = "high" if heavy else "medium"
            elif event == "Add_Paint":
                sev = "high"
            elif heavy:
                sev = "medium"
            else:
                continue
            where = f"directly in an {event} handler (runs repeatedly on the UI thread)" if event == "Add_Tick" else f"directly in an {event} handler (runs on the UI thread)"
            details = {"event": event}
        elif c["fn"] in reach and c["h"] < 0:
            depth, tick_line = reach[c["fn"]]
            sev = "medium" if (heavy and depth == 1) else "low"
            where = f"in a function reachable from the Add_Tick handler at line {tick_line} (depth {depth}); only matters if that path runs every tick"
            details = {"tick_handler_line": tick_line, "depth": depth}
        else:
            continue
        yield Finding(
            rule_id="JWL101",
            severity=sev,
            message=f"{c['name']} {where}",
            line=c["line"],
            function=ctx.owner(c["fn"]),
            area=ctx.area_of(c["fn"]),
            category="heavy" if heavy else "io",
            details={**details, "command": c["name"]},
        )


@rule("JWL102", "Repeated file/registry reads within one function")
def repeated_reads(ctx: AnalysisContext) -> Iterable[Finding]:
    reads: dict[int, list[dict]] = {}
    for c in ctx.calls:
        if c["fn"] >= 0 and c["name"].lower() in READ_CMDS:
            reads.setdefault(c["fn"], []).append(c)
    for m in ctx.members:
        if m["fn"] >= 0 and m["static"] and m["member"].startswith("ReadAll"):
            reads.setdefault(m["fn"], []).append({"line": m["line"], "name": m["member"], "text": m["target"]})
    for fn_idx, rows in reads.items():
        same = Counter((r["name"].lower(), r["text"][:80]) for r in rows).most_common(1)[0][1]
        if len(rows) < 3 and same < 2:
            continue
        yield Finding(
            rule_id="JWL102",
            severity="medium" if same >= 2 or len(rows) >= 5 else "low",
            message=f"{len(rows)} file/registry reads in one function ({same} identical); consider caching the result",
            line=min(r["line"] for r in rows),
            function=ctx.owner(fn_idx),
            area=ctx.area_of(fn_idx),
            details={"reads": len(rows), "identical": same, "lines": sorted(r["line"] for r in rows)[:20]},
        )


@rule("JWL103", "GDI object created in a hot path without Dispose")
def gdi_in_hot_paths(ctx: AnalysisContext) -> Iterable[Finding]:
    disposing = {m["fn"] for m in ctx.members if m["member"] == "Dispose"}
    rows = [(c["line"], c["fn"], c["h"], c["loop"], c["text"]) for c in ctx.calls if c["name"].lower() == "new-object"]
    rows += [(m["line"], m["fn"], m["h"], m["loop"], m["target"]) for m in ctx.members if m["member"] == "new"]
    for line, fn_idx, h, loop, text in rows:
        mt = GDI_RE.search(text)
        if not mt:
            continue
        event = ctx.handler_event(h)
        hot = event in HOT_EVENTS
        if not (hot or loop):
            continue
        disposed = fn_idx in disposing
        sev = "low" if disposed else ("high" if event == "Add_Paint" else "medium")
        yield Finding(
            rule_id="JWL103",
            severity=sev,
            message=f"{mt.group(1)} created in {'a ' + event + ' handler' if hot else 'a loop'}"
            + (" (function does call Dispose somewhere)" if disposed else " with no Dispose in the function"),
            line=line,
            function=ctx.owner(fn_idx),
            area=ctx.area_of(fn_idx),
            category=mt.group(1),
            details={"event": event, "in_loop": bool(loop), "disposed_in_function": disposed},
        )


COMPILE_KINDS = {"typedef", "member", "positional"}
TYPE_GUARD_RE = re.compile(r"PSTypeName|-as\s*\[type\]|\[type\]", re.I)


def is_compile(c: dict) -> bool:
    """True when an Add-Type call compiles code (as opposed to only loading an assembly)."""
    kind = c.get("at")
    if kind is not None:
        return kind in COMPILE_KINDS
    return bool(re.search(r"-(TypeDefinition|MemberDefinition)\b", c["text"], re.I))


def startup_closure(ctx: AnalysisContext, *, unconditional_only: bool, max_depth: int = 99) -> dict[int, int]:
    """Functions that run when the script loads: called from top-level code before the main message
    loop, then followed through immediate calls only (handler and runspace bodies run later or elsewhere).

    With `unconditional_only` only calls that are not under an if/switch/loop/catch are followed.
    """
    g = ctx.call_graph
    edges = g.uncond_edges if unconditional_only else g.imm_edges
    roots = set()
    for c in ctx.calls:
        if c["fn"] >= 0 or c["h"] >= 0 or c.get("dynamic"):
            continue
        if ctx.main_loop_line is not None and c["line"] >= ctx.main_loop_line:
            continue
        if unconditional_only and c.get("cd"):
            continue
        callee = ctx.resolve_function(c["name"], c["line"])
        if callee is not None:
            roots.add(callee)
    reach: dict[int, int] = {i: 1 for i in roots}
    queue = deque((i, 1) for i in roots)
    while queue:
        node, depth = queue.popleft()
        if depth >= max_depth:
            continue
        for nxt in edges.get(node, ()):
            if nxt >= 0 and nxt not in reach:
                reach[nxt] = depth + 1
                queue.append((nxt, depth + 1))
    return reach


def compile_tier(ctx: AnalysisContext, c: dict, definite: dict[int, int], possible: dict[int, int]) -> str:
    """Where and when an Add-Type compile runs, from the evidence in the AST."""
    kind = ctx.handler_kind(c["h"])
    if kind == "runspace":
        return "background-runspace"
    if kind == "ui":
        return "ui-handler"
    cx = c.get("cx") or {}
    if cx.get("boundary") == "scriptblock":
        return "deferred-scriptblock"
    if cx.get("inCatch"):
        return "fallback-on-error"
    real_conds = [x for x in cx.get("conds", []) if not TYPE_GUARD_RE.search(x)]
    if c["fn"] < 0:
        if ctx.main_loop_line is not None and c["line"] >= ctx.main_loop_line:
            return "after-main-loop"
        return "startup-conditional" if real_conds else "startup"
    if c["fn"] in definite and not real_conds:
        return "reachable-at-startup"
    if c["fn"] in possible:
        return "reachable-at-startup-conditional"
    return "not-on-immediate-path"


STARTUP_TIERS = ("startup", "startup-conditional", "reachable-at-startup", "reachable-at-startup-conditional")


@rule("JWL104", "Add-Type compiles C# at runtime")
def runtime_compilation(ctx: AnalysisContext) -> Iterable[Finding]:
    """Compiles that run repeatedly or lazily (inside functions). Top-level and startup compiles are
    reported in the performance summary, with their tier."""
    for c in ctx.calls:
        if c["name"].lower() != "add-type" or not is_compile(c):
            continue
        if c["fn"] < 0 and c["h"] < 0:
            continue
        if ctx.handler_kind(c["h"]) == "runspace":
            continue  # compiled inside a background runspace on its own thread
        guarded = bool(GUARD_RE.search(ctx.context_before(c["line"], 8)))
        yield Finding(
            rule_id="JWL104",
            severity="low" if guarded else "medium",
            message="Add-Type compiles C# each time this runs"
            + (" (a type-exists guard appears nearby)" if guarded else "; guard with a type-exists check or compile once at startup"),
            line=c["line"],
            function=ctx.owner(c["fn"]),
            area=ctx.area_of(c["fn"]),
            details={"guarded": guarded, "kind": c.get("at")},
        )


@rule("JWL105", "Synchronous waits and web calls without timeouts")
def synchronous_waits(ctx: AnalysisContext) -> Iterable[Finding]:
    def sev(h: int, loop: int) -> str:
        if _is_ui_handler(ctx, h):
            return "high"
        return "medium" if loop else "low"

    for c in ctx.calls:
        name = c["name"].lower()
        waits = name in ("wait-process", "wait-job") or (
            name in ("start-process", "receive-job") and re.search(r"\s-Wait\b", c["text"], re.I)
        )
        if waits:
            yield Finding("JWL105", sev(c["h"], c["loop"]), f"{c['name']} blocks until completion", c["line"],
                          ctx.owner(c["fn"]), ctx.area_of(c["fn"]), "wait",
                          {"event": ctx.handler_event(c["h"]), "in_loop": bool(c["loop"])})
        elif name in ("invoke-webrequest", "invoke-restmethod") and not re.search(r"-TimeoutSec|-Timeout\b", c["text"], re.I):
            yield Finding("JWL105", "medium" if _is_ui_handler(ctx, c["h"]) else "low",
                          f"{c['name']} without -TimeoutSec can hang for the default timeout", c["line"],
                          ctx.owner(c["fn"]), ctx.area_of(c["fn"]), "no-timeout",
                          {"event": ctx.handler_event(c["h"])})
    for m in ctx.members:
        if m["member"] in ("WaitForExit", "WaitOne", "Wait", "GetResult"):
            yield Finding("JWL105", sev(m["h"], m["loop"]), f".{m['member']}() blocks the calling thread", m["line"],
                          ctx.owner(m["fn"]), ctx.area_of(m["fn"]), "wait",
                          {"event": ctx.handler_event(m["h"]), "in_loop": bool(m["loop"])})


def perf_summary(ctx: AnalysisContext) -> dict:
    """Static estimates that help decide where to profile first."""
    definite = startup_closure(ctx, unconditional_only=True)
    possible = startup_closure(ctx, unconditional_only=False)

    def on_startup_path(c: dict) -> bool:
        if c["h"] >= 0:
            return False
        if c["fn"] < 0:
            return ctx.main_loop_line is None or c["line"] < ctx.main_loop_line
        return c["fn"] in possible

    sleeps = []
    for c in ctx.calls:
        if c["name"].lower() == "start-sleep" and on_startup_path(c):
            ms = sleep_ms(c["text"])
            sleeps.append(
                {"line": c["line"], "function": ctx.owner(c["fn"]), "ms": ms, "in_loop": bool(c["loop"]),
                 "definite": (not c.get("cd")) and (c["fn"] < 0 or c["fn"] in definite)}
            )

    compiles_by_tier: dict[str, list[dict]] = defaultdict(list)
    for c in ctx.calls:
        if c["name"].lower() == "add-type" and is_compile(c):
            tier = compile_tier(ctx, c, definite, possible)
            compiles_by_tier[tier].append(
                {"line": c["line"], "function": ctx.owner(c["fn"]), "kind": c.get("at"), "tier": tier}
            )
    startup_compiles = compiles_by_tier.get("startup", [])
    startup_reads = [
        {"line": c["line"], "function": ctx.owner(c["fn"]), "command": c["name"]}
        for c in ctx.calls
        if c["name"].lower() in READ_CMDS and on_startup_path(c)
    ]

    construction: Counter = Counter()
    for c in ctx.calls:
        if c["name"].lower() == "new-object" and c["fn"] >= 0:
            construction[c["fn"]] += 1
    heavy_builders = [
        {"function": ctx.owner(i), "line": ctx.functions[i].start, "new_object_calls": n, "loc": ctx.functions[i].loc}
        for i, n in construction.most_common(12)
    ]

    return {
        "main_loop_line": ctx.main_loop_line,
        "startup_path_functions": len(possible),
        "startup_path_functions_definite": len(definite),
        "startup_sleeps": sleeps,
        "startup_literal_sleep_ms": sum(s["ms"] or 0 for s in sleeps if not s["in_loop"]),
        "startup_sleeps_in_loops": sum(1 for s in sleeps if s["in_loop"]),
        "startup_runtime_compiles": startup_compiles,
        "compiles_by_tier": {k: v for k, v in sorted(compiles_by_tier.items())},
        "startup_file_reads": startup_reads,
        "construction_heavy_functions": heavy_builders,
        "tick_reachable_functions": len(tick_reachable(ctx)),
    }
