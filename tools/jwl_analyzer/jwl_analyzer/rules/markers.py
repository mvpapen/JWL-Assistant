"""JWL003 duplicate function definitions, JWL008 TODO/FIXME markers, JWL009 cmdlet shadowing."""

from __future__ import annotations

from collections import defaultdict
from typing import Iterable

from ..builtins import COMMON_CMDLETS
from ..context import AnalysisContext
from ..model import Finding
from . import rule


@rule("JWL003", "Function defined more than once in the same scope")
def duplicate_functions(ctx: AnalysisContext) -> Iterable[Finding]:
    """Duplicate definitions, judged by evidence.

    Scope is (name, enclosing function, runspace): a copy injected into a separate runspace is not a
    duplicate. The last unguarded definition is the active one. A definition guarded by an
    existence check on its own name is a fallback and never replaces the primary. Identical
    bodies are harmless clutter; differing bodies mean behavior depends on which one is active, and
    an earlier definition that a top-level call reaches before the later one is defined is a bug risk.
    """
    groups: dict[tuple[str, int | None, int], list[int]] = defaultdict(list)
    for f in ctx.functions:
        groups[(f.name.lower(), f.parent, f.rs)].append(f.idx)
    for idxs in groups.values():
        if len(idxs) < 2:
            continue
        defs = [ctx.functions[i] for i in idxs]
        primaries = [f for f in defs if not ctx.is_guarded_fallback(f)] or defs[-1:]
        fallbacks = [f for f in defs if f not in primaries]
        active = primaries[-1]
        all_lines = [f.start for f in defs]

        for fb in fallbacks:
            identical = fb.body_hash == active.body_hash
            yield Finding(
                rule_id="JWL003",
                severity="info" if identical else "low",
                message=(
                    f"{fb.name}: guarded fallback at line {fb.start} only applies if the primary (line {active.start}) "
                    f"is missing; bodies are {'identical' if identical else 'different'}"
                ),
                line=fb.start,
                function=fb.name,
                area=fb.area,
                category="guarded-fallback",
                details={"definition_lines": all_lines, "active_line": active.start, "identical": identical, "guard": fb.conds},
            )

        for k, f in enumerate(primaries[:-1]):
            nxt = primaries[k + 1]
            identical = f.body_hash == active.body_hash
            used_between: list[int] = []
            if f.parent is None and f.rs < 0:
                used_between = [
                    c["line"]
                    for c in ctx.calls
                    if c["fn"] < 0 and c["h"] < 0 and c["name"].lower() == f.name.lower() and f.end < c["line"] < nxt.start
                ]
            if used_between:
                severity = "high"
                msg = (
                    f"{f.name}: this definition is used by a top-level call at line {used_between[0]} before the "
                    f"redefinition at line {nxt.start}; later calls use a different version"
                )
            elif identical:
                severity = "low"
                msg = f"{f.name}: redundant identical definition; the one at line {active.start} is active (no behavior difference)"
            else:
                severity = "medium"
                msg = f"{f.name}: definitions differ; the one at line {active.start} is active and this earlier one is shadowed"
            yield Finding(
                rule_id="JWL003",
                severity=severity,
                message=msg,
                line=f.start,
                function=f.name,
                area=f.area,
                category="identical" if identical else "different",
                details={
                    "definition_lines": all_lines,
                    "active_line": active.start,
                    "identical": identical,
                    "used_by_toplevel_call_lines": used_between,
                },
            )


@rule("JWL008", "TODO / FIXME / HACK markers")
def todo_markers(ctx: AnalysisContext) -> Iterable[Finding]:
    for c in ctx.comments:
        yield Finding(
            rule_id="JWL008",
            severity="info",
            message=c["text"],
            line=c["line"],
            function=ctx.owner(c["fn"]),
            area=ctx.area_of(c["fn"]),
        )


@rule("JWL009", "Function shadows a built-in cmdlet")
def shadowed_cmdlets(ctx: AnalysisContext) -> Iterable[Finding]:
    for f in ctx.functions:
        if f.name.lower() not in COMMON_CMDLETS:
            continue
        nested = f.parent is not None
        where = (
            f" only inside {ctx.functions[f.parent].name} (looks like a deliberate wrapper)"
            if nested
            else " only when its enclosing condition runs (looks like an opt-in hook)"
            if f.conditional
            else " for the whole script"
        )
        yield Finding(
            rule_id="JWL009",
            severity="low" if (nested or f.conditional) else "medium",
            message=f"{f.name} shadows the built-in cmdlet{where}",
            line=f.start,
            function=f.name,
            area=f.area,
            details={"nested_in": ctx.functions[f.parent].name if nested else None, "conditional": f.conditional},
        )
