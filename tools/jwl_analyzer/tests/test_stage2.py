"""Stage 2 regression tests: silent failures vs handled-and-logged failures (JWL001, JWL002, JWL010)."""

from __future__ import annotations

import re
from pathlib import Path

import pytest

from jwl_analyzer.analysis import analyze
from jwl_analyzer.areas import load_areas
from jwl_analyzer.context import AnalysisContext
from jwl_analyzer.extract import find_pwsh, run_extractor
from jwl_analyzer.safety import read_source_text

FIXTURE = Path(__file__).parent / "fixtures" / "reliability.ps1"
needs_pwsh = pytest.mark.skipif(find_pwsh() is None, reason="PowerShell 7 (pwsh) not installed")
ORDER = ["info", "low", "medium", "high"]


@pytest.fixture(scope="module")
def result():
    data = run_extractor(FIXTURE, find_pwsh(), cache_dir=None)
    ctx = AnalysisContext(data, read_source_text(FIXTURE), load_areas())
    return analyze(ctx)


def by_function(result, rule_id):
    out: dict[str, list] = {}
    for f in result.findings:
        if f.rule_id == rule_id:
            out.setdefault(f.function, []).append(f)
    return out


def idx(ctx, name):
    return ctx.fn_index[name.lower()][0]


# ---- catch kinds, try dispositions, function failure modes ---------------------------------------------
@needs_pwsh
@pytest.mark.parametrize(
    "fn,expected",
    [
        ("Set-ObsLive", "logs"),
        ("Case-Pure", "empty"),
        ("Case-DefaultCatch", "default"),
        ("Get-ObsInputs", "default"),  # catch { @() }
        ("Get-Rethrown", "rethrows"),
        ("Run-CatchWrite", "other"),  # does something, but neither logs nor rethrows
    ],
)
def test_catch_kind(result, fn, expected):
    rel = result.ctx.reliability
    t = next(t for t in result.ctx.tries if t["fn"] == idx(result.ctx, fn) and t["fnTop"])
    assert rel.catch_kind(t["catches"][0]) == expected


@needs_pwsh
@pytest.mark.parametrize(
    "fn,expected",
    [
        ("Set-ObsLive", "logged"),
        ("Case-Pure", "silent"),
        ("Get-Rethrown", "rethrown"),
        ("Case-Typed", "partial"),  # only IOException is caught: anything else escapes
        ("Run-CatchWrite", "handled-other"),
    ],
)
def test_try_disposition(result, fn, expected):
    rel = result.ctx.reliability
    t = next(t for t in result.ctx.tries if t["fn"] == idx(result.ctx, fn))
    assert rel.try_disposition(t) == expected


@needs_pwsh
@pytest.mark.parametrize(
    "fn,mode",
    [
        ("Invoke-ObsRequest", "throws"),  # explicit throw, nothing catches it
        ("Get-Plain", "throws"),  # unprotected call to a function that throws
        ("Get-PlainCaller", "throws"),  # ... propagated one more level
        ("Get-Rethrown", "throws"),  # catch rethrows
        ("Send-XrOsc", "logs"),  # whole-body try whose catch logs
        ("Set-ObsLive", "logs"),
        ("Get-ObsLiveScene", "swallows"),  # whole-body try, catch returns $null
        ("Get-ObsInputs", "swallows"),
        ("Case-SafeCaller", "logs"),
        ("Run-CatchWrite", "handles"),
        ("Case-Typed", "partial"),
        ("Helper-Plain", "unguarded"),
    ],
)
def test_function_failure_mode(result, fn, mode):
    assert result.ctx.reliability.function_mode(idx(result.ctx, fn)).mode == mode


# ---- JWL001 / JWL002: category and severity per case ----------------------------------------------------
JWL001 = {
    "Case-Redundant": ("mixer-action", "info"),
    "Case-RedundantObs": ("obs-action", "info"),
    "Case-MixerUnlogged": ("mixer-action", "high"),
    "Case-FileWrite": ("file-write", "medium"),
    "Case-Probe": ("network-probe", "low"),
    "Find-Probe": ("network-probe", "low"),
    "Case-NetSend": ("network-action", "high"),
    "Case-SendKeys": ("uia-action", "medium"),
    "Case-Cleanup": ("cleanup", "low"),
    "Case-UiProp": ("ui-property", "low"),
    "Case-UiaRead": ("ui-automation-read", "low"),
    "Case-Internal": ("internal-call", "low"),
    "Case-Pure": ("pure-expression", "low"),
    "Case-Unknown": ("unclassified", "medium"),
    "Case-Typed": ("file-write", "low"),
    "Case-Commented": ("file-write", "low"),
    "Case-NameOnly": ("external-action", "medium"),
    "Case-LogOnly": ("pure-expression", "low"),
    "Case-CatchWrites": ("internal-call", "low"),
    "Case-ObsLost": ("obs-action", "high"),
    "Case-ObsPersistentLost": ("obs-action", "high"),
    "Case-ObsQueryLost": ("obs-query", "low"),
    "Case-ObsBatch": ("obs-action", "high"),
    "Case-PingStatus": ("query", "low"),
    "Case-ObsOtherSingle": ("obs-action", "medium"),
    "Case-ObsOtherBatch": ("obs-action", "high"),
    "Close-AllThing": ("obs-action", "high"),
}


@needs_pwsh
@pytest.mark.parametrize("fn,expected", sorted(JWL001.items()))
def test_empty_catch_classification(result, fn, expected):
    f = by_function(result, "JWL001")[fn][0]
    assert (f.category, f.severity) == expected, f.details["reasons"]


@needs_pwsh
def test_exit_path_function_is_escalated(result):
    fs = {f.category: f for f in by_function(result, "JWL001")["Stop-ThingForExit"]}
    assert fs["obs-action"].severity == "high"
    assert fs["obs-query"].severity == "medium"  # a query is low elsewhere
    assert any("exit/shutdown path" in r for r in fs["obs-query"].details["reasons"])


@needs_pwsh
def test_default_value_catches_are_reported_as_jwl002(result):
    j2 = by_function(result, "JWL002")
    assert (j2["Case-DefaultCatch"][0].category, j2["Case-DefaultCatch"][0].severity) == ("obs-action", "high")
    assert j2["Get-ObsLiveScene"][0].category == "obs-query" and j2["Get-ObsInputs"][0].category == "obs-query"
    assert "Case-DefaultCatch" not in by_function(result, "JWL001")  # not double-reported


# ---- the evidence behind every downgrade and escalation ----------------------------------------------------
@needs_pwsh
@pytest.mark.parametrize(
    "fn,needle",
    [
        ("Case-Redundant", "already logs its own failures"),
        ("Case-RedundantObs", "already logs its own failures"),
        ("Case-Typed", "typed catch"),
        ("Case-Commented", "comment"),
        ("Case-NameOnly", "name only"),
        ("Case-ObsBatch", "share one silent try"),
        ("Case-Probe", "expected negative result"),
        ("Find-Probe", "find-style function"),
        ("Case-UiaRead", "stale"),
        ("Case-Internal", "no external effect found"),
        ("Case-Unknown", "not recognised"),
    ],
)
def test_finding_states_its_evidence(result, fn, needle):
    f = by_function(result, "JWL001")[fn][0]
    assert any(needle in r for r in f.details["reasons"]), f.details["reasons"]


@needs_pwsh
def test_no_finding_is_lowered_without_listed_evidence(result):
    """Guards against quietly downgrading findings: every severity below the base needs a stated reason."""
    evidence = ("already logs", "comment", "typed catch", "name only", "expected negative result", "probe", "stale")
    for f in result.findings:
        if f.rule_id not in ("JWL001", "JWL002"):
            continue
        m = re.search(r"-> base (\w+)", f.details["reasons"][0])
        assert m, f.details["reasons"]
        base = m.group(1)
        if ORDER.index(f.severity) < ORDER.index(base):
            assert any(e in " | ".join(f.details["reasons"]) for e in evidence), (f.function, f.details["reasons"])
        if f.severity == "info":
            assert f.details["redundant"], f.function


@needs_pwsh
def test_logger_and_error_handling_calls_do_not_count_as_effects(result):
    # Log writes a file and Run-CatchWrite writes a file in its catch; neither is an effect of the caller
    f = by_function(result, "JWL001")
    assert f["Case-LogOnly"][0].category != "file-write"
    assert f["Case-CatchWrites"][0].category != "file-write"


@needs_pwsh
def test_sendkeys_is_input_not_network(result):
    assert by_function(result, "JWL001")["Case-SendKeys"][0].category == "uia-action"


# ---- JWL010: what happens when an OBS request fails -------------------------------------------------------------
JWL010 = [
    # function, request, tier, disposition, severity
    ("Get-ObsLiveScene", "GetCurrentProgramScene", "query", "lost", "low"),
    ("Get-ObsInputs", "GetInputList", "query", "lost", "low"),
    ("Set-ObsLive", "SetCurrentProgramScene", "live-output", "logged", "info"),
    ("Case-DefaultCatch", "SetCurrentProgramScene", "live-output", "lost", "high"),
    ("Case-ObsLost", "SetCurrentProgramScene", "live-output", "lost", "high"),
    ("Case-ObsPersistentLost", "SetCurrentSceneTransition", "persistent", "lost", "high"),
    ("Case-ObsLogged", "StartRecord", "live-output", "logged", "info"),
    ("Case-ObsQueryLost", "GetVersion", "query", "lost", "low"),
    ("Case-ObsViaCaller", "StopRecord", "live-output", "logged", "info"),  # unprotected here, but its only caller logs
    ("Case-HandlerReq", "StartStream", "live-output", "uncaught", "high"),  # escapes into an event handler
    ("Case-FinallyOnly", "GetVersion", "query", "uncaught", "low"),  # try/finally does not catch anything
    ("Case-HandlerInTry", "StartRecord", "live-output", "uncaught", "high"),  # a try around registering a handler does not protect the handler
    ("Case-ObsOtherSingle", "OpenInputPropertiesDialog", "other-action", "lost", "medium"),
    ("Close-AllThing", "OpenInputPropertiesDialog", "other-action", "lost", "high"),  # same request, exit path: escalated
    ("Stop-ThingForExit", "<dynamic .Stop>", "live-output", "lost", "high"),
    ("Stop-ThingForExit", "<dynamic .Status>", "query", "lost", "medium"),
]


@needs_pwsh
@pytest.mark.parametrize("fn,request_type,tier,disposition,severity", JWL010)
def test_obs_request_failure_handling(result, fn, request_type, tier, disposition, severity):
    rows = [f for f in by_function(result, "JWL010")[fn] if f.details["request"] == request_type]
    assert rows, f"no JWL010 finding for {fn} {request_type}"
    f = rows[0]
    assert (f.details["tier"], f.details["disposition"], f.severity) == (tier, disposition, severity), f.details["reasons"]


@needs_pwsh
def test_obs_batch_and_exit_path_are_flagged(result):
    batch = by_function(result, "JWL010")["Case-ObsBatch"]
    assert len(batch) == 2 and all(f.details["batch_actions_in_try"] == 2 for f in batch)
    assert any("share one silent try" in r for r in batch[0].details["reasons"])
    exit_rows = by_function(result, "JWL010")["Stop-ThingForExit"]
    assert all(f.details["critical"] for f in exit_rows)


@needs_pwsh
def test_escalation_changes_severity_only_with_stated_evidence(result):
    j10 = by_function(result, "JWL010")
    single = j10["Case-ObsOtherSingle"][0]
    batch = j10["Case-ObsOtherBatch"]
    assert single.severity == "medium" and not single.details["critical"]
    assert len(batch) == 2 and all(f.severity == "high" and f.details["batch_actions_in_try"] == 2 for f in batch)
    assert any("share one silent try" in r for r in batch[0].details["reasons"])
    exit_row = j10["Close-AllThing"][0]
    assert exit_row.severity == "high" and exit_row.details["critical"]
    assert any("exit/shutdown path" in r for r in exit_row.details["reasons"])
    # the same escalations apply to the matching JWL001 findings
    j1 = by_function(result, "JWL001")
    assert j1["Case-ObsOtherBatch"][0].severity == "high"
    assert j1["Case-ObsOtherSingle"][0].severity == "medium"


@needs_pwsh
def test_failure_is_traced_through_callers(result):
    rel = result.ctx.reliability
    call = next(c for c in result.ctx.calls if c["fn"] == idx(result.ctx, "Case-ObsViaCaller") and c["name"] == "Invoke-ObsRequest")
    kinds = {t.kind for t in rel.trace_call(call)}
    assert kinds == {"logged"}  # followed to Case-SafeCaller, whose catch logs
    handler_call = next(c for c in result.ctx.calls if c["fn"] == idx(result.ctx, "Case-HandlerReq") and c["name"] == "Invoke-ObsRequest")
    assert {t.kind for t in rel.trace_call(handler_call)} == {"uncaught-handler"}


@needs_pwsh
def test_rules_register_and_report_renders(result):
    from jwl_analyzer.report.markdown import render_report
    from jwl_analyzer.rules import RULES, load_all

    load_all()
    assert {"JWL001", "JWL002", "JWL010"} <= set(RULES)
    text = render_report(result)
    assert "handled and logged, or lost" in text and "OBS requests: what happens when OBS does not answer" in text
