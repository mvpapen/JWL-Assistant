"""Stage 3: unusual PowerShell constructs, perf/compat/structure fixtures, CLI, compare and extract behaviour."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest

from conftest import FIXTURES, analyze_path
from jwl_analyzer import cli, compare
from jwl_analyzer.areas import load_areas
from jwl_analyzer.extract import ExtractError, find_pwsh, find_windows_powershell, run_extractor
from jwl_analyzer.refactor import members_from_spec, module_report


def by_fn(result, rule):
    """{function: [(severity, category, line), ...]} for one rule."""
    out: dict[str, list] = {}
    for f in result.findings:
        if f.rule_id == rule:
            out.setdefault(f.function, []).append((f.severity, f.category, f.line))
    return out


def sev(result, rule, fn, category=None):
    rows = [r for r in by_fn(result, rule).get(fn, []) if category in (None, r[1])]
    return sorted(r[0] for r in rows)


# --------------------------------------------------------------------------------------------------
# Unusual constructs
# --------------------------------------------------------------------------------------------------
class TestUnusualConstructs:
    def test_empty_file(self, analyze_text):
        r = analyze_text("")
        assert r.ctx.functions == [] and r.findings == [] and r.ctx.parse_errors == []

    def test_comment_only_file(self, analyze_text):
        r = analyze_text("# nothing here\n<# block #>\n")
        assert r.ctx.functions == [] and r.ctx.parse_errors == []

    def test_class_methods_are_functions_with_their_calls(self, analyze_text):
        r = analyze_text("function Helper { 1 }\nclass Widget {\n [void] Run() { Helper }\n}\nenum Color { Red; Green }\n")
        names = {f.name for f in r.ctx.functions}
        assert {"Helper", "Run"} <= names
        assert ("Run", "Helper") in {(r.ctx.owner(c["fn"]), c["name"]) for c in r.ctx.calls}

    def test_here_string_text_is_not_code(self, analyze_text):
        r = analyze_text("$t = @'\nfunction Fake { Start-Sleep 5 }\ntry { 1 } catch { }\n'@\nfunction Real { 1 }\n")
        assert [f.name for f in r.ctx.functions] == ["Real"]
        assert not [c for c in r.ctx.calls if c["name"] == "Start-Sleep"]
        assert r.ctx.tries == []

    def test_nested_function_is_recorded_separately(self, analyze_text):
        r = analyze_text("function Outer {\n function Inner { Get-Date }\n Inner\n}\n")
        assert {f.name for f in r.ctx.functions} == {"Outer", "Inner"}
        assert any(c["name"] == "Inner" and r.ctx.owner(c["fn"]) == "Outer" for c in r.ctx.calls)

    def test_unicode_names_and_crlf_and_bom(self, tmp_path, pwsh_available):
        p = tmp_path / "u.ps1"
        p.write_bytes("﻿function Mostrar-Ñandú {\r\n\t1\r\n}\r\nMostrar-Ñandú".encode("utf-8"))  # BOM, CRLF, no final newline
        r = analyze_path(p)
        assert [f.name for f in r.ctx.functions] == ["Mostrar-Ñandú"]
        assert r.ctx.parse_errors == []

    def test_backtick_continuation_and_splatting_keep_one_call(self, analyze_text):
        r = analyze_text("function F {\n $p = @{ Path = 'x' }\n Get-Content `\n  @p\n}\n")
        assert sum(1 for c in r.ctx.calls if c["name"] == "Get-Content") == 1

    def test_invoke_expression_counts_as_dynamic(self, analyze_text):
        r = analyze_text("function F { Invoke-Expression $cmd; iex $cmd; & $fn; . $other }\n")
        assert r.graph.dynamic_calls == 4

    def test_begin_process_end_blocks_belong_to_the_function(self, analyze_text):
        r = analyze_text("function Pipe {\n begin { $script:Count = 0 }\n process { $script:Count++ }\n end { Helper }\n}\nfunction Helper { 1 }\n")
        assert ("Pipe", "Helper") in {(r.ctx.owner(c["fn"]), c["name"]) for c in r.ctx.calls}
        assert r.var_stats["count"].assigners  # begin/process writes are attributed to Pipe

    def test_syntax_error_is_reported_not_hidden(self, analyze_text):
        r = analyze_text("function Good { 1 }\nfunction Bad { if ( }\n")
        assert r.ctx.parse_errors and r.ctx.parse_errors[0]["line"] == 2

    def test_dollar_using_in_runspace_is_not_a_script_variable(self, analyze_text):
        r = analyze_text("function F {\n $x = 1\n $ps = [powershell]::Create()\n [void]$ps.AddScript({ $using:x })\n}\n")
        assert "x" not in r.var_stats

    def test_throw_in_expression_context(self, analyze_text):
        r = analyze_text("function F { $v = $a -or $(throw 'no') }\n")
        assert len(r.ctx.functions) == 1 and r.ctx.parse_errors == []

    def test_many_trys_on_one_line(self, analyze_text):
        r = analyze_text("function F { " + "try { Get-Date } catch { } " * 50 + "}\n")
        assert len(r.ctx.tries) == 50
        assert len(by_fn(r, "JWL001")["F"]) == 50


# --------------------------------------------------------------------------------------------------
# Real Windows PowerShell 5.1 pass
# --------------------------------------------------------------------------------------------------
@pytest.mark.skipif(find_windows_powershell() is None, reason="Windows PowerShell 5.1 not installed")
class TestCompat51:
    def test_pwsh7_syntax_does_not_parse_under_51(self):
        data = run_extractor(FIXTURES / "syntax7.ps1", find_windows_powershell(), parse_only=True, cache_dir=None)
        assert str(data["psVersion"]).startswith("5.1")
        lines = {e["line"] for e in data["parseErrors"]}
        assert {4, 6, 7} <= lines  # ??, ternary, &&
        # Known limitation: `$a?.Name` (line 5) is valid 5.1 syntax (a variable named `a?`), so it parses and silently
        # behaves differently. The parse pass cannot see it.
        assert 5 not in lines

    def test_pwsh7_syntax_parses_under_pwsh7(self, pwsh_available):
        data = run_extractor(FIXTURES / "syntax7.ps1", find_pwsh(), parse_only=True, cache_dir=None)
        assert data["parseErrors"] == []

    def test_cli_compat51_reports_high_findings(self, tmp_path, pwsh_available):
        out = tmp_path / "out"
        rc = cli.main([str(FIXTURES / "syntax7.ps1"), "--out", str(out), "--no-cache", "--compat51"])
        assert rc == 0
        data = json.loads((out / "analysis.json").read_text(encoding="utf-8"))
        high = [f for f in data["findings"] if f["rule"] == "JWL005" and f["severity"] == "high"]
        assert {f["line"] for f in high} >= {4, 6, 7}
        assert all(f["category"] == "parse-5.1" for f in high)

    def test_valid_51_file_has_no_parse_findings(self, tmp_path, pwsh_available):
        out = tmp_path / "out"
        cli.main([str(FIXTURES / "sample.ps1"), "--out", str(out), "--no-cache", "--compat51"])
        data = json.loads((out / "analysis.json").read_text(encoding="utf-8"))
        assert not [f for f in data["findings"] if f["category"] == "parse-5.1"]


class TestCompatRuntime:
    def test_each_pwsh7_only_construct_is_flagged_once(self, fixture_result):
        r = fixture_result("compat7.ps1")
        found = by_fn(r, "JWL005")
        assert set(found) == {"Use-Seven"}  # Use-Five is clean
        lines = sorted(row[2] for row in found["Use-Seven"])
        assert lines == [4, 5, 6, 7, 8, 9, 10, 11, 12, 13]
        assert {row[1] for row in found["Use-Seven"]} == {"runtime-5.1"}

    def test_timeoutsec_alone_is_not_flagged(self, fixture_result):
        r = fixture_result("compat7.ps1")
        assert 10 in {row[2] for row in by_fn(r, "JWL005")["Use-Seven"]}  # SkipHttpErrorCheck line
        assert not any("TimeoutSec" in f.message for f in r.findings)

    def test_synthetic_compat51_parse_errors_become_high_findings(self, fixture_result):
        from jwl_analyzer.context import AnalysisContext
        from jwl_analyzer.rules.compat import compat51

        base = fixture_result("compat7.ps1").ctx
        ctx = AnalysisContext(base.data, base.source_text, load_areas(), compat51={"parseErrors": [{"id": "X", "message": "boom", "line": 3, "column": 2, "text": "??"}], "psVersion": "5.1"})
        got = [f for f in compat51(ctx) if f.category == "parse-5.1"]
        assert len(got) == 1 and got[0].severity == "high" and got[0].line == 3 and "boom" in got[0].message


# --------------------------------------------------------------------------------------------------
# Performance / UI-thread rules (JWL004, JWL101-105)
# --------------------------------------------------------------------------------------------------
class TestPerformanceRules:
    def test_jwl102_repeated_reads(self, fixture_result):
        r = fixture_result("perf.ps1")
        assert sev(r, "JWL102", "Get-ConfigTwice") == ["medium"]
        assert "Read-Once" not in by_fn(r, "JWL102")
        assert "3 file/registry reads" in next(f.message for f in r.findings if f.rule_id == "JWL102")

    def test_jwl103_gdi_objects(self, fixture_result):
        r = fixture_result("perf.ps1")
        assert sev(r, "JWL103", "Paint-Leaks") == ["high"]
        assert sev(r, "JWL103", "Paint-Disposes") == ["low"]
        assert sev(r, "JWL103", "Loop-Gdi") == ["medium"]
        assert "Gdi-Once" not in by_fn(r, "JWL103")

    def test_jwl104_runtime_compilation(self, fixture_result):
        r = fixture_result("perf.ps1")
        assert sev(r, "JWL104", "Compile-Each") == ["medium"]
        assert sev(r, "JWL104", "Compile-Guarded") == ["low"]
        assert "Load-Assembly" not in by_fn(r, "JWL104")

    def test_jwl105_waits_and_web_calls(self, fixture_result):
        r = fixture_result("perf.ps1")
        assert sev(r, "JWL105", "Wait-In-Click", "wait") == ["high", "high", "high"]
        assert sev(r, "JWL105", "Wait-In-Loop") == ["medium"]
        assert sev(r, "JWL105", "Wait-Plain") == ["low"]
        assert sev(r, "JWL105", "Web-NoTimeout") == ["low"]
        assert sev(r, "JWL105", "Web-NoTimeout-Click") == ["medium"]
        assert "Web-Timeout" not in by_fn(r, "JWL105")

    def test_jwl004_sleep_severity_by_context_and_duration(self, fixture_result):
        r = fixture_result("perf.ps1")
        assert sev(r, "JWL004", "Sleep-Click", "start-sleep") == ["high"]
        assert sev(r, "JWL004", "Sleep-Click", "sleep") == ["high"]  # Thread.Sleep
        assert sev(r, "JWL004", "Sleep-Click", "doevents") == ["medium"]
        assert sev(r, "JWL004", "Sleep-Click-Short") == ["low"]
        assert sev(r, "JWL004", "Sleep-Click-Unknown") == ["medium"]  # unknown duration is not assumed harmless
        assert sev(r, "JWL004", "Sleep-Loop-Long") == ["medium"]
        assert sev(r, "JWL004", "Sleep-Loop-Short") == ["low"]
        assert sev(r, "JWL004", "Sleep-Plain-Long") == ["low"]
        assert sev(r, "JWL004", "Sleep-Plain-Short") == ["info"]
        assert sev(r, "JWL004", "Pump-In-Function") == ["medium"]

    def test_jwl101_tick_reachability_and_depth(self, fixture_result):
        r = fixture_result("perf.ps1")
        assert sev(r, "JWL101", "Tick-Direct") == ["high"]
        assert sev(r, "JWL101", "Tick-Level1") == ["medium"]
        assert sev(r, "JWL101", "Tick-Level2") == ["low"]
        assert sev(r, "JWL101", "Tick-Level3") == ["low"]
        assert "Tick-Level4" not in by_fn(r, "JWL101")  # beyond the reachability depth
        assert sev(r, "JWL101", "Tick-Io") == ["medium"]
        assert sev(r, "JWL101", "Paint-Io") == ["high"]
        assert sev(r, "JWL101", "Click-Heavy") == ["medium"]
        assert "Click-Io" not in by_fn(r, "JWL101")


# --------------------------------------------------------------------------------------------------
# Structure: call graph, metrics, variables, handlers, areas, refactoring boundary
# --------------------------------------------------------------------------------------------------
class TestStructure:
    def test_cycle_detected(self, fixture_result):
        r = fixture_result("structure.ps1")
        names = [sorted(r.ctx.functions[i].name for i in c) for c in r.cycles]
        assert names == [["Cyc-A", "Cyc-B"]]

    def test_dead_code_confidence(self, fixture_result):
        r = fixture_result("structure.ps1")
        conf = {d["function"]: d["confidence"] for d in r.dead}
        assert conf["Dead-High"] == "high"
        assert conf["Dead-Low"] == "low"  # named inside a string literal
        assert conf["Dead-Self"] == "medium"  # only calls itself
        assert "Alive" not in conf

    def test_complexity_and_nesting(self, fixture_result):
        fns = {f.name: f for f in fixture_result("structure.ps1").ctx.functions}
        assert (fns["Cx-Simple"].complexity, fns["Cx-Simple"].nesting) == (1, 0)
        assert (fns["Cx-Branchy"].complexity, fns["Cx-Branchy"].nesting) == (9, 2)

    def test_variable_access_kinds(self, fixture_result):
        r = fixture_result("structure.ps1")
        owner = r.ctx.owner
        assert {owner(i) for i in r.var_stats["obj"].mutators} == {"Var-Writer"}  # $script:Obj.Name = ...
        assert {owner(i) for i in r.var_stats["list"].mutators} == {"Var-Writer"}  # $script:List[0] = ...
        assert not r.var_stats["obj"].assigners
        assert {owner(i) for i in r.var_stats["counter"].assigners} == {"Var-Writer"}  # ++
        assert {owner(i) for i in r.var_stats["shared"].assigners} == {"Var-Writer", "<main>"}

    def test_variable_categories(self, fixture_result):
        r = fixture_result("structure.ps1")
        cats = lambda v: set(r.var_stats[v].categories(r.ctx))  # noqa: E731
        assert "initialized_then_modified_elsewhere" in cats("shared")
        assert {"single_owner", "never_read"} <= cats("note")
        assert "never_assigned" in cats("xrreadonly")

    def test_handlers_and_runspaces(self, fixture_result):
        h = [(x["event"], x["kind"]) for x in fixture_result("structure.ps1").ctx.handlers]
        assert ("Register-ObjectEvent", "ui") in h and ("Add_Tick", "ui") in h
        assert ("Start-Job", "runspace") in h and ("AddScript", "runspace") in h

    def test_loop_flag_on_calls(self, fixture_result):
        calls = [c["loop"] for c in fixture_result("structure.ps1").ctx.calls if c["name"] == "Loop-Target"]
        assert sorted(calls) == [0, 1]

    def test_area_matrix(self, fixture_result):
        m = fixture_result("structure.ps1").matrix
        assert m[("obs", "xr_mixer")] == {"pairs": 1, "calls": 2}  # one caller/callee pair, called twice
        assert m[("xr_mixer", "settings_config")] == {"pairs": 1, "calls": 1}
        assert all(a != b for a, b in m)  # calls inside one area (Send-XrFirst -> Send-XrSecond) are not dependencies

    def test_module_report_boundary(self, fixture_result):
        r = fixture_result("structure.ps1")
        name, members = members_from_spec(r.ctx, "xr_mixer")
        rep = module_report(r.ctx, r.var_stats, r.graph, name, members)
        assert rep["function_count"] == 2
        assert [(c["caller"], c["callee"]) for c in rep["inbound_calls"]] == [("Set-ObsThing", "Send-XrFirst")]
        assert [(c["caller"], c["callee"]) for c in rep["outbound_calls"]] == [("Send-XrFirst", "Get-ConfigValue")]
        assert rep["private_variables"] == ["xrprivate"]
        assert {v["variable"]: v["direction"] for v in rep["shared_variables"]} == {
            "xrboth": "written on both sides",
            "xroutwrite": "written outside, read inside",
            "xrinwrite": "written inside, read outside",
            "btnxr": "read on both sides",
            "xrreadonly": "read on both sides",
        }
        assert [v["variable"] for v in rep["shared_variables"] if v["ui_control"]] == ["btnxr"]
        assert rep["disposable_objects_created"] == {"System.Net.Sockets.UdpClient": 1}
        assert rep["dispose_gap"] is True
        assert [e["event"] for e in rep["event_handlers"]] == ["Add_Click"]
        assert [e["event"] for e in rep["background_runspaces"]] == ["AddScript"]


class TestAreaPatterns:
    @pytest.mark.parametrize("name", ["Get-AfHandles", "Get-HotKeyWindowHandle", "Get-CameraPreviewHostHandle", "Add-ClickHandler", "Handle-Error"])
    def test_window_handle_and_handler_names_are_not_hand_alert(self, name):
        assert load_areas().classify_function(name) != "hand_alert"

    @pytest.mark.parametrize("name", ["Show-HandAlertOverlay", "Start-AutoHandScan", "New-HandBadgeBitmap", "Test-AutoHandAlertEnabled"])
    def test_hand_raise_names_still_classify(self, name):
        assert load_areas().classify_function(name) == "hand_alert"


# --------------------------------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------------------------------
@pytest.fixture
def script(tmp_path):
    p = tmp_path / "t.ps1"
    p.write_text("function Run { try { Get-Date } catch { } }\n", encoding="utf-8")
    return p


class TestCli:
    def test_report_is_written_and_source_untouched(self, script, tmp_path, pwsh_available, capsys):
        before = (script.read_bytes(), script.stat().st_mtime_ns)
        out = tmp_path / "out"
        assert cli.main([str(script), "--out", str(out), "--no-cache"]) == 0
        assert {p.name for p in out.iterdir()} == {"report.md", "analysis.json", "findings.json"}
        assert (script.read_bytes(), script.stat().st_mtime_ns) == before
        assert {p.name for p in tmp_path.iterdir()} == {"t.ps1", "out"}  # nothing created beside the script
        assert "1 functions" in capsys.readouterr().out

    def test_existing_analysis_is_not_overwritten_without_flag(self, script, tmp_path, pwsh_available, capsys):
        out = tmp_path / "out"
        assert cli.main([str(script), "--out", str(out), "--no-cache"]) == 0
        stamp = (out / "analysis.json").read_bytes()
        assert cli.main([str(script), "--out", str(out), "--no-cache"]) == 2
        assert "already contains an analysis" in capsys.readouterr().err
        assert (out / "analysis.json").read_bytes() == stamp
        assert cli.main([str(script), "--out", str(out), "--no-cache", "--overwrite"]) == 0

    def test_output_beside_the_script_is_refused(self, script, pwsh_available, capsys):
        assert cli.main([str(script), "--out", str(script.parent)]) == 2
        assert "must not be the directory" in capsys.readouterr().err

    def test_missing_target(self, tmp_path, capsys):
        assert cli.main([str(tmp_path / "nope.ps1")]) == 2
        assert "target not found" in capsys.readouterr().err

    def test_unknown_rule_id_is_an_error(self, script, tmp_path, pwsh_available, capsys):
        assert cli.main([str(script), "--out", str(tmp_path / "o"), "--no-cache", "--rules", "JWL001,JWL999"]) == 2
        assert "JWL999" in capsys.readouterr().err
        assert not (tmp_path / "o").exists()

    def test_rules_and_min_severity_filter(self, script, tmp_path, pwsh_available):
        out = tmp_path / "o"
        cli.main([str(script), "--out", str(out), "--no-cache", "--rules", "jwl001"])
        rules = {f["rule"] for f in json.loads((out / "findings.json").read_text(encoding="utf-8"))}
        assert rules == {"JWL001"}
        out2 = tmp_path / "o2"
        cli.main([str(script), "--out", str(out2), "--no-cache", "--min-severity", "high"])
        assert json.loads((out2 / "findings.json").read_text(encoding="utf-8")) == []

    def test_fail_on(self, script, tmp_path, pwsh_available):
        assert cli.main([str(script), "--out", str(tmp_path / "a"), "--no-cache", "--fail-on", "info"]) == 1
        assert cli.main([str(script), "--out", str(tmp_path / "b"), "--no-cache", "--fail-on", "high"]) == 0

    def test_parse_errors_warn_and_strict_exits_3(self, tmp_path, pwsh_available, capsys):
        bad = tmp_path / "bad.ps1"
        bad.write_text("function Good { 1 }\nfunction Bad { if ( }\n", encoding="utf-8")
        assert cli.main([str(bad), "--out", str(tmp_path / "a"), "--no-cache"]) == 0
        err = capsys.readouterr().err
        assert "parse error" in err and "line 2" in err
        report = (tmp_path / "a" / "report.md").read_text(encoding="utf-8")
        assert "Warning: 1 parse error" in report
        assert cli.main([str(bad), "--out", str(tmp_path / "b"), "--no-cache", "--strict"]) == 3

    def test_empty_script_produces_a_report(self, tmp_path, pwsh_available):
        e = tmp_path / "empty.ps1"
        e.write_text("", encoding="utf-8")
        assert cli.main([str(e), "--out", str(tmp_path / "o"), "--no-cache"]) == 0
        assert "No functions found" in (tmp_path / "o" / "report.md").read_text(encoding="utf-8")

    def test_module_report_and_unmatched_module_warning(self, script, tmp_path, pwsh_available, capsys):
        out = tmp_path / "o"
        assert cli.main([str(script), "--out", str(out), "--no-cache", "--module", "Run*", "--module", "Zzz*"]) == 0
        assert (out / "refactor-Run.md").exists() and (out / "refactor-Run.json").exists()
        assert "matched no functions" in capsys.readouterr().err

    def test_python_dash_m_entry_point(self, script, tmp_path, pwsh_available):
        root = Path(__file__).resolve().parent.parent
        proc = subprocess.run([sys.executable, "-m", "jwl_analyzer", str(script), "--out", str(tmp_path / "o"), "--no-cache"], cwd=root, capture_output=True, text=True)
        assert proc.returncode == 0, proc.stderr
        assert "Analyzed t.ps1" in proc.stdout

    def test_version_flag(self, capsys):
        with pytest.raises(SystemExit) as e:
            cli.main(["--version"])
        assert e.value.code == 0 and "jwl-analyzer" in capsys.readouterr().out


# --------------------------------------------------------------------------------------------------
# extract.py
# --------------------------------------------------------------------------------------------------
class TestExtract:
    def test_find_pwsh_explicit_path_and_missing(self, pwsh_available):
        exe = find_pwsh()
        assert find_pwsh(exe) == exe
        assert find_pwsh(r"C:\definitely\not\here\pwsh.exe") is None

    def test_cache_hit_and_miss(self, tmp_path, monkeypatch, pwsh_available):
        src = tmp_path / "c.ps1"
        src.write_text("function A { 1 }\n", encoding="utf-8")
        cache = tmp_path / "cache"
        first = run_extractor(src, find_pwsh(), cache_dir=cache)
        entries = list(cache.glob("*.json"))
        assert len(entries) == 1 and not list(cache.glob("*.tmp"))

        def boom(*a, **k):
            raise AssertionError("extractor was re-run despite a cache hit")

        monkeypatch.setattr(subprocess, "run", boom)
        assert run_extractor(src, find_pwsh(), cache_dir=cache) == first
        monkeypatch.undo()

        src.write_text("function A { 1 }\nfunction B { 2 }\n", encoding="utf-8")  # changed content -> new key
        second = run_extractor(src, find_pwsh(), cache_dir=cache)
        assert len(list(cache.glob("*.json"))) == 2
        assert [f["name"] for f in second["functions"]] == ["A", "B"]

    def test_cache_key_depends_on_content_mode_host_and_extractor(self, tmp_path, monkeypatch):
        from jwl_analyzer import extract

        src = tmp_path / "k.ps1"
        src.write_text("function A { 1 }\n", encoding="utf-8")
        ext = tmp_path / "ext.ps1"
        ext.write_text("# extractor v1\n", encoding="utf-8")
        monkeypatch.setattr(extract, "EXTRACTOR", ext)
        base = extract._cache_key(src, "full", "pwsh.exe")
        assert base == extract._cache_key(src, "full", "pwsh.exe")  # stable
        assert extract._cache_key(src, "parse-only", "pwsh.exe") != base
        assert extract._cache_key(src, "full", "powershell.exe") != base
        src.write_text("function A { 2 }\n", encoding="utf-8")
        assert extract._cache_key(src, "full", "pwsh.exe") != base
        src.write_text("function A { 1 }\n", encoding="utf-8")
        ext.write_text("# extractor v2\n", encoding="utf-8")
        assert extract._cache_key(src, "full", "pwsh.exe") != base

    def test_corrupt_cache_entry_is_regenerated(self, tmp_path, pwsh_available):
        src = tmp_path / "c.ps1"
        src.write_text("function A { 1 }\n", encoding="utf-8")
        cache = tmp_path / "cache"
        run_extractor(src, find_pwsh(), cache_dir=cache)
        entry = next(cache.glob("*.json"))
        entry.write_text('{"truncated": ', encoding="utf-8")
        data = run_extractor(src, find_pwsh(), cache_dir=cache)
        assert [f["name"] for f in data["functions"]] == ["A"]
        assert json.loads(entry.read_text(encoding="utf-8"))["functions"]  # repaired

    def test_parse_only_mode_has_no_functions(self, tmp_path, pwsh_available):
        src = tmp_path / "c.ps1"
        src.write_text("function A { 1 }\n", encoding="utf-8")
        data = run_extractor(src, find_pwsh(), parse_only=True, cache_dir=None)
        assert data["parseErrors"] == [] and not data.get("functions")

    def test_missing_host(self, tmp_path):
        src = tmp_path / "c.ps1"
        src.write_text("1\n", encoding="utf-8")
        with pytest.raises(ExtractError, match="not found"):
            run_extractor(src, str(tmp_path / "no_such_host.exe"), cache_dir=None)

    def test_failing_host_raises_with_exit_code(self, tmp_path):
        src = tmp_path / "c.ps1"
        src.write_text("1\n", encoding="utf-8")
        with pytest.raises(ExtractError, match="Extractor failed"):
            run_extractor(src, sys.executable, cache_dir=None)  # python rejects -NoProfile and exits non-zero

    def test_timeout(self, tmp_path, pwsh_available):
        src = tmp_path / "c.ps1"
        src.write_text("1\n", encoding="utf-8")
        with pytest.raises(ExtractError, match="timed out"):
            run_extractor(src, find_pwsh(), cache_dir=None, timeout=0.01)


# --------------------------------------------------------------------------------------------------
# compare.py
# --------------------------------------------------------------------------------------------------
def _finding(rule, line, fn, severity, category="c", message="m"):
    return {"rule": rule, "line": line, "function": fn, "severity": severity, "category": category, "message": message}


def _run(findings, version="1.0", functions=None, handlers=1, **perf):
    return {
        "meta": {"analyzer_version": version},
        "findings": findings,
        "functions": functions if functions is not None else [{"name": "F", "line": 1, "area": "obs"}],
        "performance": {
            "startup_path_functions": 5,
            "startup_literal_sleep_ms": 100,
            "startup_runtime_compiles": [{"line": 7}],
            **perf,
        },
        "summary": {"functions": 1, "handlers": handlers},
        "dead_function_candidates": [],
        "variable_category_counts": {},
        "call_cycles": [],
    }


class TestCompare:
    def test_counts_and_per_finding_diff(self):
        old = _run([_finding("JWL001", 1, "A", "high"), _finding("JWL001", 2, "B", "high"), _finding("JWL004", 3, "C", "low")])
        new = _run(
            [_finding("JWL001", 1, "A", "low"), _finding("JWL004", 3, "C", "low"), _finding("JWL010", 9, "D", "high", "new-cat")],
            version="2.0",
        )
        text = compare.compare(old, new)
        assert "Old analyzer 1.0 -> new 2.0" in text
        assert "| JWL001 | 2 -> 0 | 0 -> 0 | 0 -> 1 | 0 -> 0 | 2 -> 1 |" in text
        assert "Total findings: 3 -> 3" in text
        assert "- Unchanged: 1" in text and "- Severity changed: 1" in text
        assert "- Removed (no longer reported): 1" in text and "- Added: 1" in text
        assert "- JWL001: high -> low x1" in text
        assert "JWL001 L2 `B` (high)" in text  # the removed finding is itemised, not just counted
        assert "JWL010 L9 `D` (high)" in text

    def test_findings_sharing_a_line_are_compared_individually(self):
        old = _run([_finding("JWL001", 5, "F", "low"), _finding("JWL001", 5, "F", "medium")])
        new = _run([_finding("JWL001", 5, "F", "low"), _finding("JWL001", 5, "F", "medium")])
        text = compare.compare(old, new)
        assert "- Unchanged: 2" in text and "- Severity changed: 0" in text and "- Removed (no longer reported): 0" in text
        new2 = _run([_finding("JWL001", 5, "F", "low"), _finding("JWL001", 5, "F", "high")])
        assert "- JWL001: medium -> high x1" in compare.compare(old, new2)

    def test_area_moves_and_model_facts(self):
        old = _run([], functions=[{"name": "Get-H", "line": 4, "area": "hand_alert"}])
        new = _run([], functions=[{"name": "Get-H", "line": 4, "area": "camera_af"}], handlers=2)
        text = compare.compare(old, new)
        assert "Functions whose area changed: 1" in text
        assert "`Get-H` (L4): hand_alert -> camera_af" in text
        assert "- handlers: 1 -> 2" in text

    def test_unresolved_sections_only_when_present(self):
        new = _run([])
        assert "AddScript arguments" not in compare.compare(_run([]), new)
        new["unresolved_runspace_scripts"] = [{"line": 5, "host_function": "H", "argument": "$x"}]
        new["runspace_unresolved_calls"] = [{"host_function": "H", "callee": "Missing", "calls": 2}]
        text = compare.compare(_run([]), new)
        assert "L5 in `H`: `$x`" in text and "`H` -> `Missing` x2" in text

    def test_module_compare(self, tmp_path):
        def module(n_funcs, shared):
            return {
                "function_count": n_funcs, "loc": 10, "boundary_items": 3, "difficulty": "easy",
                "inbound_calls": [{"caller": "X", "callee": "Y"}], "outbound_calls": [], "private_variables": [],
                "event_handlers": [], "shared_variables": [{"variable": v} for v in shared],
                "functions": [{"name": f"F{i}", "line": i} for i in range(n_funcs)],
            }

        old_dir, new_dir = tmp_path / "old", tmp_path / "new"
        old_dir.mkdir(); new_dir.mkdir()
        (old_dir / "refactor-m.json").write_text(json.dumps(module(2, ["a", "b"])), encoding="utf-8")
        (new_dir / "refactor-m.json").write_text(json.dumps(module(3, ["b", "c"])), encoding="utf-8")
        text = compare.module_compare(old_dir, new_dir, "m")
        assert "| functions | 2 | 3 |" in text
        assert "Members added: F2" in text and "Members removed: none" in text
        assert "Shared variables dropped: a" in text and "Shared variables added: c" in text
        assert compare.module_compare(old_dir, new_dir, "absent") == ""

    def test_main_writes_markdown_file(self, tmp_path):
        for name, findings in (("old", [_finding("JWL001", 1, "A", "high")]), ("new", [])):
            (tmp_path / name).mkdir()
            (tmp_path / name / "analysis.json").write_text(json.dumps(_run(findings)), encoding="utf-8")
        out = tmp_path / "cmp.md"
        assert compare.main([str(tmp_path / "old"), str(tmp_path / "new"), "--out", str(out), "--modules", "nothing"]) == 0
        assert "Removed (no longer reported): 1" in out.read_text(encoding="utf-8")

    def test_main_prints_to_stdout(self, tmp_path, capsys):
        for name in ("old", "new"):
            (tmp_path / name).mkdir()
            (tmp_path / name / "analysis.json").write_text(json.dumps(_run([])), encoding="utf-8")
        assert compare.main([str(tmp_path / "old"), str(tmp_path / "new"), "--modules"]) == 0
        assert "# Analyzer comparison" in capsys.readouterr().out
