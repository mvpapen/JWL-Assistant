from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from jwl_analyzer.analysis import analyze
from jwl_analyzer.areas import load_areas
from jwl_analyzer.cli import main
from jwl_analyzer.context import AnalysisContext
from jwl_analyzer.embedded import classify_here_string
from jwl_analyzer.extract import find_pwsh, run_extractor
from jwl_analyzer.rules.ui_blocking import sleep_ms
from jwl_analyzer.safety import ReadOnlyGuard, SafetyError, read_source_text, validate_output_dir

FIXTURE = Path(__file__).parent / "fixtures" / "sample.ps1"
needs_pwsh = pytest.mark.skipif(find_pwsh() is None, reason="PowerShell 7 (pwsh) not installed")


@pytest.fixture(scope="module")
def result():
    data = run_extractor(FIXTURE, find_pwsh(), cache_dir=None)
    ctx = AnalysisContext(data, read_source_text(FIXTURE), load_areas())
    return analyze(ctx)


def findings(result, rule_id):
    return [f for f in result.findings if f.rule_id == rule_id]


@needs_pwsh
def test_extractor_reports_functions_and_scoping(result):
    ctx = result.ctx
    names = [f.name for f in ctx.functions]
    assert len(ctx.parse_errors) == 0
    assert names.count("Dup") == 2
    inner = ctx.fn_index["inner"][0]
    outer = ctx.fn_index["outer"][0]
    assert ctx.functions[inner].parent == outer
    assert ctx.resolve_function("Inner", ctx.functions[outer].start + 1) == inner
    assert ctx.resolve_function("Inner", 1) is None  # nested functions are not visible elsewhere
    new_object = ctx.functions[ctx.fn_index["new-object"][0]]
    assert new_object.conditional and ctx.resolve_function("New-Object", 5) is None


@needs_pwsh
def test_empty_catch_is_classified_not_blanket_error(result):
    by_fn = {f.function: f for f in findings(result, "JWL001")}
    assert by_fn["Connect-Obs"].category == "network-action" and by_fn["Connect-Obs"].severity == "high"
    assert by_fn["Show-Mixer"].category == "cleanup" and by_fn["Show-Mixer"].severity == "low"


@needs_pwsh
def test_ui_thread_and_tick_findings(result):
    sleep = findings(result, "JWL004")[0]
    assert sleep.severity == "high" and sleep.details["context"] == "ui-handler" and sleep.details["ms"] == 800
    tick = [f for f in findings(result, "JWL101") if f.details.get("command") == "Get-Process"]
    assert tick and tick[0].severity == "high"


@needs_pwsh
def test_shared_variable_and_call_graph_analysis(result):
    counter = result.var_stats["counter"]
    assert len(counter.assigners) >= 2
    assert "multi_assigner" in counter.categories(result.ctx)
    dead = {d["function"]: d["confidence"] for d in result.dead}
    assert dead["Unused-Helper"] == "high"
    assert "Inner" not in dead and "New-Object" not in dead
    assert len(findings(result, "JWL003")) == 1


@needs_pwsh
def test_cli_is_read_only_and_writes_reports(tmp_path):
    before = hashlib.sha256(FIXTURE.read_bytes()).hexdigest()
    out = tmp_path / "out"
    assert main([str(FIXTURE), "--out", str(out), "--no-cache", "--module", "Show-*"]) == 0
    assert {"report.md", "analysis.json", "findings.json"} <= {p.name for p in out.iterdir()}
    assert json.loads((out / "findings.json").read_text(encoding="utf-8"))
    assert hashlib.sha256(FIXTURE.read_bytes()).hexdigest() == before


def test_output_directory_cannot_be_the_targets_directory():
    with pytest.raises(SafetyError):
        validate_output_dir(FIXTURE, FIXTURE.parent)
    assert main([str(FIXTURE), "--out", str(FIXTURE.parent)]) == 2


def test_read_only_guard_detects_modification(tmp_path):
    f = tmp_path / "t.ps1"
    f.write_text("a", encoding="utf-8")
    with ReadOnlyGuard(f) as guard:
        f.write_text("b", encoding="utf-8")
        with pytest.raises(SafetyError):
            guard.verify()


@pytest.mark.parametrize(
    "text,expected",
    [
        ("Start-Sleep -Milliseconds 250", 250),
        ("Start-Sleep -Seconds 2", 2000),
        ("Start-Sleep -s 1", 1000),
        ("Start-Sleep 3", 3000),
        ("Start-Sleep -Milliseconds $delay", None),
    ],
)
def test_sleep_duration_parsing(text, expected):
    assert sleep_ms(text) == expected


def test_here_string_classification():
    assert classify_here_string("using System; public class X {}") == "csharp"
    assert classify_here_string('<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">') == "xaml"
    assert classify_here_string("just some text") == "text"
