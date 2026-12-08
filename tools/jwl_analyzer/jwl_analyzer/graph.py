"""Call graph, dead-function candidates, cycles and cross-area dependencies."""

from __future__ import annotations

from collections import Counter, defaultdict
from dataclasses import dataclass, field

from .builtins import COMMON_CMDLETS
from .context import AnalysisContext
from .model import MAIN


@dataclass
class CallGraph:
    # caller index (-1 is top-level script code) -> {callee index: call count}
    # `edges` holds every resolved dependency; `imm_edges` only calls that run when the caller runs
    # (not inside an event-handler or runspace scriptblock, which run later or elsewhere).
    edges: dict[int, Counter] = field(default_factory=lambda: defaultdict(Counter))
    imm_edges: dict[int, Counter] = field(default_factory=lambda: defaultdict(Counter))
    uncond_edges: dict[int, Counter] = field(default_factory=lambda: defaultdict(Counter))  # immediate and not under if/loop/catch
    callers: dict[int, Counter] = field(default_factory=lambda: defaultdict(Counter))
    self_calls: Counter = field(default_factory=Counter)
    dynamic_calls: int = 0
    external_commands: Counter = field(default_factory=Counter)
    # Calls inside a runspace scriptblock to a session function that is not defined in that runspace.
    runspace_unresolved: Counter = field(default_factory=Counter)  # (host function idx, name) -> count
    runspace_local_calls: int = 0

    def fan_in(self, idx: int) -> int:
        return len(self.callers.get(idx, ()))

    def fan_out(self, idx: int) -> int:
        return len(self.edges.get(idx, ()))


def build_call_graph(ctx: AnalysisContext) -> CallGraph:
    g = CallGraph()
    for c in ctx.calls:
        if c.get("dynamic") or c["name"].lower() in ("invoke-expression", "iex"):
            g.dynamic_calls += 1  # code the analyzer cannot see: `& $x`, `. $x`, Invoke-Expression
            if c.get("dynamic"):
                continue
        in_runspace = ctx.runspace_group(c["h"]) is not None
        callee = ctx.resolve_function(c["name"], c["line"], c["h"])
        if callee is None:
            if in_runspace and ctx.resolve_function(c["name"], c["line"]) is not None:
                g.runspace_unresolved[(c["fn"], c["name"].lower())] += 1
            else:
                g.external_commands[c["name"]] += 1
            continue
        if in_runspace:
            g.runspace_local_calls += 1  # self-contained inside the runspace: not a dependency of the host
            continue
        caller = c["fn"]
        if caller == callee:
            g.self_calls[callee] += 1
            continue
        g.edges[caller][callee] += 1
        g.callers[callee][caller] += 1
        if c["h"] < 0:
            g.imm_edges[caller][callee] += 1
            if not c.get("cd"):
                g.uncond_edges[caller][callee] += 1
    return g


def find_cycles(ctx: AnalysisContext, g: CallGraph) -> list[list[int]]:
    """Strongly connected components with more than one function (iterative Tarjan)."""
    nodes = [f.idx for f in ctx.functions]
    index_of: dict[int, int] = {}
    low: dict[int, int] = {}
    on_stack: set[int] = set()
    stack: list[int] = []
    result: list[list[int]] = []
    counter = 0

    for root in nodes:
        if root in index_of:
            continue
        work = [(root, iter(g.edges.get(root, ())))]
        index_of[root] = low[root] = counter
        counter += 1
        stack.append(root)
        on_stack.add(root)
        while work:
            node, it = work[-1]
            advanced = False
            for nxt in it:
                if nxt < 0:
                    continue
                if nxt not in index_of:
                    index_of[nxt] = low[nxt] = counter
                    counter += 1
                    stack.append(nxt)
                    on_stack.add(nxt)
                    work.append((nxt, iter(g.edges.get(nxt, ()))))
                    advanced = True
                    break
                if nxt in on_stack:
                    low[node] = min(low[node], index_of[nxt])
            if advanced:
                continue
            work.pop()
            if work:
                parent = work[-1][0]
                low[parent] = min(low[parent], low[node])
            if low[node] == index_of[node]:
                comp = []
                while True:
                    w = stack.pop()
                    on_stack.discard(w)
                    comp.append(w)
                    if w == node:
                        break
                if len(comp) > 1:
                    result.append(sorted(comp))
    return sorted(result, key=len, reverse=True)


def dead_function_candidates(ctx: AnalysisContext, g: CallGraph) -> list[dict]:
    """Functions with no resolvable callers.

    A function used via a scriptblock string, `${function:Name}` or similar still shows up as a
    textual mention, so those are reported with lower confidence.
    """
    call_counts = Counter(c["name"].lower() for c in ctx.calls if not c.get("dynamic"))
    out = []
    for f in ctx.functions:
        if g.callers.get(f.idx):
            continue
        if f.rs >= 0:
            continue  # runspace-local helper: only meaningful inside its own runspace script
        siblings = [i for i in ctx.fn_index[f.name.lower()] if ctx.functions[i].parent == f.parent and ctx.functions[i].rs == f.rs]
        if len(siblings) > 1 and f.idx != siblings[-1]:
            continue  # shadowed earlier definition: reported by JWL003, not a separate dead function
        if f.name.lower() in COMMON_CMDLETS and (f.conditional or f.parent is not None):
            continue  # intentional cmdlet wrapper, not dead code
        key = f.name.lower()
        defs = len(ctx.fn_index[key])
        mentions = ctx.token_counts.get(key, 0) - defs - call_counts.get(key, 0)
        self_only = g.self_calls.get(f.idx, 0) > 0
        if mentions > 0:
            confidence, reason = "low", f"{mentions} textual mention(s) (string, comment or dynamic call)"
        elif self_only:
            confidence, reason = "medium", "only calls itself"
        else:
            confidence, reason = "high", "no calls and no textual mentions"
        out.append(
            {
                "function": f.name,
                "line": f.start,
                "loc": f.loc,
                "area": f.area,
                "confidence": confidence,
                "reason": reason,
            }
        )
    order = {"high": 0, "medium": 1, "low": 2}
    return sorted(out, key=lambda d: (order[d["confidence"]], -d["loc"]))


def area_dependency_matrix(ctx: AnalysisContext, g: CallGraph) -> dict[tuple[str, str], dict]:
    """(caller area, callee area) -> {pairs, calls} for calls that cross area boundaries."""
    matrix: dict[tuple[str, str], dict] = {}
    for caller, callees in g.edges.items():
        a_from = ctx.area_of(caller)
        for callee, n in callees.items():
            a_to = ctx.area_of(callee)
            if a_from == a_to:
                continue
            cell = matrix.setdefault((a_from, a_to), {"pairs": 0, "calls": 0})
            cell["pairs"] += 1
            cell["calls"] += n
    return matrix


def top_level_calls(ctx: AnalysisContext, g: CallGraph) -> list[tuple[str, int]]:
    return [(ctx.owner(callee), n) for callee, n in g.edges.get(-1, Counter()).most_common()]


__all__ = [
    "CallGraph",
    "MAIN",
    "area_dependency_matrix",
    "build_call_graph",
    "dead_function_candidates",
    "find_cycles",
    "top_level_calls",
]
