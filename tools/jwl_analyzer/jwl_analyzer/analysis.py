"""Runs the full analysis and packages the results for the report writers."""

from __future__ import annotations

from collections import Counter
from dataclasses import dataclass, field

from . import __version__
from .context import AnalysisContext
from .graph import (
    CallGraph,
    area_dependency_matrix,
    dead_function_candidates,
    find_cycles,
    top_level_calls,
)
from .model import SEVERITY_ORDER, Finding
from .refactor import area_summaries
from .rules import load_all, run_rules
from .rules.perf import perf_summary
from .variables import VarStat, compute_var_stats, summarize_vars


@dataclass
class AnalysisResult:
    ctx: AnalysisContext
    findings: list[Finding]
    graph: CallGraph
    var_stats: dict[str, VarStat]
    var_summary: dict
    cycles: list[list[int]]
    dead: list[dict]
    matrix: dict
    areas: list[dict]
    perf: dict
    meta: dict = field(default_factory=dict)


def analyze(
    ctx: AnalysisContext,
    *,
    selected_rules: set[str] | None = None,
    min_severity: str = "info",
    meta: dict | None = None,
) -> AnalysisResult:
    load_all()
    graph = ctx.call_graph
    stats = compute_var_stats(ctx)
    return AnalysisResult(
        ctx=ctx,
        findings=run_rules(ctx, selected_rules, min_severity),
        graph=graph,
        var_stats=stats,
        var_summary=summarize_vars(ctx, stats),
        cycles=find_cycles(ctx, graph),
        dead=dead_function_candidates(ctx, graph),
        matrix=area_dependency_matrix(ctx, graph),
        areas=area_summaries(ctx, stats, graph),
        perf=perf_summary(ctx),
        meta={"analyzer_version": __version__, **(meta or {})},
    )


def findings_by_rule(findings: list[Finding]) -> dict[str, Counter]:
    out: dict[str, Counter] = {}
    for f in findings:
        out.setdefault(f.rule_id, Counter())[f.severity] += 1
    return out


def reliability_summary(ctx: AnalysisContext, findings: list | None = None) -> dict:
    """How each function behaves when something inside it fails (see reliability.py).

    With `findings`, also adds the confidence breakdown and the list that needs manual investigation.
    """
    rel = ctx.reliability
    rows = []
    counts: Counter = Counter()
    for f in ctx.functions:
        m = rel.function_mode(f.idx)
        counts[m.mode] += 1
        if m.mode in ("throws", "logs", "swallows", "handles"):
            rows.append({"function": f.name, "line": f.start, "mode": m.mode, "evidence": m.evidence, "area": f.area})
    out = {"mode_counts": dict(counts), "functions": rows}
    if findings is not None:
        out["review"] = reliability_review(findings)
    return out


def reliability_review(findings: list) -> dict:
    """Separate confirmed findings from uncertain, inferred and name-only ones; list what a human must look at.

    A finding needs manual investigation when its category is `unclassified` (calls the vocabulary cannot judge),
    when it is high/medium but rests on a name or a heuristic, or when the OBS request type is dynamic.
    """
    rel_rules = ("JWL001", "JWL002", "JWL010")
    scoped = [f for f in findings if f.rule_id in rel_rules]
    by_conf: dict[str, Counter] = {}
    for f in scoped:
        by_conf.setdefault(f.confidence or "none", Counter())[f.severity] += 1
    high = [f for f in scoped if f.severity == "high"]
    review = [
        f for f in scoped
        if f.category == "unclassified"
        or (f.severity in ("high", "medium") and f.confidence in ("name-only", "inferred", "uncertain"))
    ]
    review.sort(key=lambda f: (-SEVERITY_ORDER[f.severity], f.line))

    def row(f) -> dict:
        d = f.details
        reasons = d.get("reasons") or [f.message]
        why = next((r for r in reasons if "not recognised" in r), reasons[-1]) if f.category == "unclassified" else f.message
        return {
            "rule": f.rule_id, "line": f.line, "function": f.function, "severity": f.severity, "category": f.category,
            "confidence": f.confidence, "why": why,
        }

    return {
        "confidence_by_severity": {k: dict(v) for k, v in by_conf.items()},
        "high_confirmed": [row(f) for f in high if f.confidence == "confirmed"],
        "high_not_confirmed": [row(f) for f in high if f.confidence != "confirmed"],
        "unclassified_total": sum(1 for f in scoped if f.category == "unclassified"),
        "needs_manual_investigation": [row(f) for f in review],
    }


def to_json(result: AnalysisResult) -> dict:
    ctx = result.ctx
    g = result.graph
    return {
        "meta": result.meta,
        "summary": {
            "lines": ctx.data.get("lineCount"),
            "functions": len(ctx.functions),
            "handlers": len(ctx.ui_handlers),
            "runspace_blocks": len(ctx.runspace_blocks),
            "runspace_local_functions": sum(1 for f in ctx.functions if f.rs >= 0),
            "runspace_variable_refs_excluded": ctx.runspace_var_refs,
            "parse_errors": len(ctx.parse_errors),
            "findings": len(result.findings),
            "findings_by_rule": {k: dict(v) for k, v in findings_by_rule(result.findings).items()},
            "unresolved_dynamic_calls": g.dynamic_calls,
        },
        "runspace_blocks": [
            {
                "line": h["sbLine"],
                "registered_at": h["line"],
                "event": h["event"],
                "group": h["group"],
                "host_function": ctx.owner(h["fn"]),
            }
            for h in ctx.runspace_blocks
        ],
        "runspace_unresolved_calls": [
            {"host_function": ctx.owner(fn), "callee": name, "calls": n}
            for (fn, name), n in sorted(g.runspace_unresolved.items(), key=lambda kv: -kv[1])
        ],
        "unresolved_runspace_scripts": [
            {"line": u["line"], "host_function": ctx.owner(u["fn"]), "argument": u["arg"]} for u in ctx.unresolved_scripts
        ],
        "functions": [
            {
                "name": f.name,
                "line": f.start,
                "end_line": f.end,
                "loc": f.loc,
                "area": f.area,
                "area_inferred": f.area_inferred,
                "runspace_local": f.rs >= 0,
                "complexity": f.complexity,
                "nesting": f.nesting,
                "handlers": f.handlers,
                "fan_in": g.fan_in(f.idx),
                "fan_out": g.fan_out(f.idx),
                "params": f.params,
            }
            for f in ctx.functions
        ],
        "areas": result.areas,
        "area_dependencies": [
            {"from": a, "to": b, **cell} for (a, b), cell in sorted(result.matrix.items(), key=lambda kv: -kv[1]["calls"])
        ],
        "variables": [st.to_dict(ctx) for st in sorted(result.var_stats.values(), key=lambda s: -s.accesses)],
        "variable_category_counts": result.var_summary["category_counts"],
        "dead_function_candidates": result.dead,
        "call_cycles": [[ctx.functions[i].name for i in comp] for comp in result.cycles],
        "performance": result.perf,
        "reliability": reliability_summary(ctx, result.findings),
        "findings": [f.to_dict() for f in result.findings],
    }
