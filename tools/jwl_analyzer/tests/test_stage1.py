"""Stage 1 regression tests: scoping, call timing, duplicates, Add-Type classification, area inference."""

from __future__ import annotations

from pathlib import Path

import pytest

from jwl_analyzer.analysis import analyze
from jwl_analyzer.areas import load_areas
from jwl_analyzer.context import AnalysisContext
from jwl_analyzer.extract import find_pwsh, run_extractor
from jwl_analyzer.safety import read_source_text

FIXTURE = Path(__file__).parent / "fixtures" / "stage1.ps1"
needs_pwsh = pytest.mark.skipif(find_pwsh() is None, reason="PowerShell 7 (pwsh) not installed")


@pytest.fixture(scope="module")
def result():
    data = run_extractor(FIXTURE, find_pwsh(), cache_dir=None)
    ctx = AnalysisContext(data, read_source_text(FIXTURE), load_areas())
    return analyze(ctx)


def fn(ctx, name):
    return ctx.fn_index[name.lower()]


def findings(result, rule_id):
    return [f for f in result.findings if f.rule_id == rule_id]


@needs_pwsh
def test_runspace_blocks_are_grouped_by_receiver_and_traced(result):
    ctx = result.ctx
    blocks = ctx.runspace_blocks
    # two literal AddScript blocks + the traced `$code` block share $ps; the wrapper call is its own runspace
    assert len(blocks) == 4
    assert len({b["group"] for b in blocks}) == 2
    assert {b["event"] for b in blocks} == {"AddScript", "Invoke-Wrapped"}
    assert len(ctx.ui_handlers) == 1 and ctx.ui_handlers[0]["event"] == "Add_Tick"


@needs_pwsh
def test_runspace_local_function_is_visible_only_inside_its_runspace(result):
    ctx = result.ctx
    local = ctx.functions[fn(ctx, "Local-Fn")[0]]
    assert local.rs >= 0
    calls = [c for c in ctx.calls if c["name"] == "Local-Fn"]
    assert len(calls) == 2 and all(ctx.runspace_group(c["h"]) == local.rs for c in calls)
    for c in calls:  # both calls (one per AddScript block on the same $ps) resolve inside the runspace
        assert ctx.resolve_function("Local-Fn", c["line"], c["h"]) == local.idx
    assert ctx.resolve_function("Local-Fn", 1) is None  # never visible from the main session
    g = ctx.call_graph
    assert not any(local.idx in callees for callees in g.edges.values())  # not a dependency of the host
    assert g.runspace_local_calls == 2


@needs_pwsh
def test_session_function_called_from_runspace_is_reported_not_an_edge(result):
    ctx = result.ctx
    g = ctx.call_graph
    worker = fn(ctx, "Start-Worker")[0]
    assert g.runspace_unresolved[(worker, "helper")] == 1
    assert fn(ctx, "Helper")[0] not in g.edges.get(worker, {})


@needs_pwsh
def test_runspace_variables_are_not_shared_session_state(result):
    assert "onlyinrunspace" not in result.var_stats
    assert result.ctx.runspace_var_refs >= 1


@needs_pwsh
def test_immediate_and_deferred_edges_are_separated(result):
    ctx = result.ctx
    g = ctx.call_graph
    form, helper, tick = fn(ctx, "Show-Form")[0], fn(ctx, "Helper")[0], fn(ctx, "Tick-Work")[0]
    assert helper in g.imm_edges[form]
    assert tick in g.edges[form] and tick not in g.imm_edges[form]  # dependency, but runs on a later tick


@needs_pwsh
def test_sleeps_in_runspace_blocks_are_background_not_ui_blocking(result):
    sleeps = [f for f in findings(result, "JWL004") if f.category == "start-sleep"]
    assert len(sleeps) == 3
    assert {f.details["context"] for f in sleeps} == {"background"}
    assert {f.severity for f in sleeps} == {"info"}


@needs_pwsh
def test_duplicate_function_verdicts(result):
    by_fn = {f.function: f for f in findings(result, "JWL003")}
    assert by_fn["Update-Thing"].severity == "medium" and by_fn["Update-Thing"].category == "different"
    assert by_fn["Same"].severity == "low" and by_fn["Same"].category == "identical"
    assert by_fn["Guarded"].severity == "info" and by_fn["Guarded"].category == "guarded-fallback"
    assert by_fn["Early"].severity == "high" and by_fn["Early"].details["used_by_toplevel_call_lines"]
    assert "Local-Fn" not in by_fn


@needs_pwsh
def test_guarded_fallback_never_replaces_primary(result):
    ctx = result.ctx
    primary, fallback = fn(ctx, "Guarded")
    assert ctx.is_guarded_fallback(ctx.functions[fallback]) and not ctx.is_guarded_fallback(ctx.functions[primary])
    assert ctx.resolve_function("Guarded", 1) == primary


@needs_pwsh
def test_add_type_kinds_and_compile_tiers(result):
    ctx = result.ctx
    kinds = {c["line"]: c["at"] for c in ctx.calls if c["name"] == "Add-Type"}
    assert sorted(kinds.values()).count("assembly") == 1
    assert "positional" in kinds.values()  # Add-Type @"..."@ is a compile
    tiers = {t: [i["line"] for i in items] for t, items in result.perf["compiles_by_tier"].items()}
    line_of = lambda needle: next(i + 1 for i, l in enumerate(ctx.lines) if needle in l)  # noqa: E731
    assert line_of("TypeA") in tiers["startup"]  # a type-exists guard is not a real condition
    assert line_of("TypeB") in tiers["startup-conditional"]
    assert line_of("TypeC") in tiers["fallback-on-error"]
    assert line_of('Add-Type @"') in tiers["startup"]  # positional here-string compile is recognized and unconditional
    assert line_of("AfterLoop") in tiers["after-main-loop"]
    assert line_of("class W") in tiers["background-runspace"]
    assert not any(i["kind"] == "assembly" for items in result.perf["compiles_by_tier"].values() for i in items)


@needs_pwsh
def test_area_inference_requires_clear_dominance(result):
    ctx = result.ctx
    alpha, beta, gamma, delta = (ctx.functions[fn(ctx, n)[0]] for n in ("Alpha-One", "Beta-Two", "Gamma-Three", "Delta-Four"))
    assert alpha.area == "obs" and alpha.area_inferred
    assert beta.area == "unclassified"  # one reference is not evidence
    assert gamma.area == "unclassified"  # 3 of 10 references: a bare majority of the classifiable ones is not enough
    assert delta.area == "unclassified"  # a 100% share still needs a minimum number of references


@needs_pwsh
def test_startup_closure_distinguishes_conditional_calls(result):
    from jwl_analyzer.rules.perf import startup_closure

    ctx = result.ctx
    uncond, cond = fn(ctx, "Uncond-Target")[0], fn(ctx, "Cond-Target")[0]
    definite = startup_closure(ctx, unconditional_only=True)
    possible = startup_closure(ctx, unconditional_only=False)
    assert uncond in definite and cond not in definite
    assert uncond in possible and cond in possible
    # code after the main message loop only runs at shutdown
    assert ctx.main_loop_line is not None


@needs_pwsh
def test_dead_code_ignores_shadowed_and_runspace_local(result):
    dead = {d["function"] for d in result.dead}
    assert "Local-Fn" not in dead
    assert [d["function"] for d in result.dead].count("Same") <= 1
