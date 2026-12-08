"""Refactoring-safety analysis: what would it take to move a set of functions into its own file?"""

from __future__ import annotations

import fnmatch
import re
from collections import Counter, defaultdict

from .context import AnalysisContext
from .graph import CallGraph
from .variables import VarStat

DISPOSABLE_RE = re.compile(
    r"Timer|Font|Pen\b|Brush|Bitmap|Graphics|Icon|TcpClient|UdpClient|WebClient|HttpClient|Socket|WebSocket|Process\b|"
    r"Runspace|FileStream|StreamReader|StreamWriter|MemoryStream|MediaPlayer|LibVLC|Mutex|Semaphore|CancellationTokenSource",
    re.I,
)
NEW_OBJECT_TYPE_RE = re.compile(r"New-Object\s+(?:-TypeName\s+)?['\"]?([\w.\[\],]+)", re.I)
# Shared helpers every module may call (logging, tiny wrappers); they are imported, not boundary problems.
UTILITY_AREAS = {"core_util"}


def members_from_spec(ctx: AnalysisContext, spec: str) -> tuple[str, set[int]]:
    """`spec` is an area name or a comma-separated list of function-name globs.

    Functions defined inside a runspace scriptblock are private copies for that runspace and are
    never module members.
    """
    if spec in ctx.areas.names():
        return spec, {f.idx for f in ctx.functions if f.area == spec and f.rs < 0}
    patterns = [p.strip().lower() for p in spec.split(",") if p.strip()]
    members = {f.idx for f in ctx.functions if f.rs < 0 and any(fnmatch.fnmatch(f.name.lower(), p) for p in patterns)}
    return "custom", members


def _type_of(text: str) -> str | None:
    m = NEW_OBJECT_TYPE_RE.search(text)
    return m.group(1) if m else None


def module_report(
    ctx: AnalysisContext,
    stats: dict[str, VarStat],
    g: CallGraph,
    name: str,
    members: set[int],
) -> dict:
    inbound: Counter = Counter()  # (caller owner, caller area, callee) -> calls
    outbound: Counter = Counter()  # (callee owner, callee area, caller) -> calls
    utilities: Counter = Counter()  # shared helper callee -> calls from the module
    for caller, callees in g.edges.items():
        for callee, n in callees.items():
            if callee in members and caller not in members:
                inbound[(ctx.owner(caller), ctx.area_of(caller), ctx.owner(callee))] += n
            elif caller in members and callee not in members:
                if ctx.area_of(callee) in UTILITY_AREAS:
                    utilities[ctx.owner(callee)] += n
                else:
                    outbound[(ctx.owner(callee), ctx.area_of(callee), ctx.owner(caller))] += n

    private_vars, shared_vars = [], []
    for st in stats.values():
        owners = st.owners
        if not (owners & members):
            continue
        outside = owners - members
        if not outside:
            private_vars.append(st.key)
            continue
        inside_writes = bool((set(st.assigners) | set(st.mutators)) & members)
        outside_writes = bool((set(st.assigners) | set(st.mutators)) & outside)
        if inside_writes and outside_writes:
            direction = "written on both sides"
        elif outside_writes:
            direction = "written outside, read inside"
        elif inside_writes:
            direction = "written inside, read outside"
        else:
            direction = "read on both sides"
        shared_vars.append(
            {
                "variable": st.key,
                "direction": direction,
                "ui_control": st.ui_control,
                "inside_functions": sorted(ctx.owner(o) for o in owners & members)[:8],
                "outside_functions": sorted(ctx.owner(o) for o in outside)[:8],
                "outside_count": len(outside),
            }
        )
    order = {"written on both sides": 0, "written outside, read inside": 1, "written inside, read outside": 2, "read on both sides": 3}
    shared_vars.sort(key=lambda v: (order[v["direction"]], -v["outside_count"], v["variable"]))

    handlers = [
        {"control": h["control"], "event": h["event"], "line": h["line"], "function": ctx.owner(h["fn"])}
        for h in ctx.ui_handlers
        if h["fn"] in members
    ]
    runspaces = [
        {"event": h["event"], "line": h["line"], "function": ctx.owner(h["fn"])}
        for h in ctx.runspace_blocks
        if h["fn"] in members
    ]
    runspace_local = sorted(
        {ctx.functions[i].name for i in range(len(ctx.functions)) if ctx.functions[i].rs >= 0 and ctx.functions[i].parent in members}
    )

    created: Counter = Counter()
    for c in ctx.calls:
        if c["fn"] in members and c["name"].lower() == "new-object":
            if t := _type_of(c["text"]):
                created[t] += 1
    for m in ctx.members:
        if m["fn"] in members and m["member"] == "new":
            created[m["target"].strip("[]")] += 1
    disposable = {t: n for t, n in created.items() if DISPOSABLE_RE.search(t)}
    dispose_calls = sum(1 for m in ctx.members if m["fn"] in members and m["member"] in ("Dispose", "Close", "Stop"))

    boundary = len({k[:3] for k in inbound}) + len({k[:3] for k in outbound}) + len(shared_vars)
    rating = "easy" if boundary <= 25 else "moderate" if boundary <= 75 else "hard" if boundary <= 150 else "very hard"
    funcs = sorted((ctx.functions[i] for i in members), key=lambda f: f.start)
    return {
        "module": name,
        "functions": [{"name": f.name, "line": f.start, "loc": f.loc, "inferred_area": f.area_inferred} for f in funcs],
        "function_count": len(funcs),
        "loc": sum(f.loc for f in funcs),
        "inbound_calls": [
            {"caller": a, "caller_area": b, "callee": c, "calls": n} for (a, b, c), n in inbound.most_common()
        ],
        "outbound_calls": [
            {"callee": a, "callee_area": b, "caller": c, "calls": n} for (a, b, c), n in outbound.most_common()
        ],
        "shared_utilities_used": dict(utilities.most_common()),
        "private_variables": sorted(private_vars),
        "shared_variables": shared_vars,
        "shared_ui_controls": [v for v in shared_vars if v["ui_control"]],
        "event_handlers": handlers,
        "background_runspaces": runspaces,
        "runspace_local_functions": runspace_local,
        "objects_created": dict(created.most_common()),
        "disposable_objects_created": disposable,
        "dispose_close_stop_calls": dispose_calls,
        "dispose_gap": bool(disposable) and dispose_calls == 0,
        "boundary_items": boundary,
        "difficulty": rating,
    }


def area_summaries(ctx: AnalysisContext, stats: dict[str, VarStat], g: CallGraph) -> list[dict]:
    by_area: dict[str, set[int]] = defaultdict(set)
    for f in ctx.functions:
        if f.rs < 0:
            by_area[f.area].add(f.idx)
    rows = []
    for area, members in by_area.items():
        r = module_report(ctx, stats, g, area, members)
        rows.append(
            {
                "area": area,
                "description": ctx.areas.description(area),
                "functions": r["function_count"],
                "loc": r["loc"],
                "handlers": len(r["event_handlers"]),
                "inbound_pairs": len({(c["caller"], c["callee"]) for c in r["inbound_calls"]}),
                "outbound_pairs": len({(c["caller"], c["callee"]) for c in r["outbound_calls"]}),
                "private_vars": len(r["private_variables"]),
                "shared_vars": len(r["shared_variables"]),
                "written_both_sides": sum(1 for v in r["shared_variables"] if v["direction"] == "written on both sides"),
                "dispose_gap": r["dispose_gap"],
                "difficulty": r["difficulty"],
            }
        )
    return sorted(rows, key=lambda r: -r["loc"])
