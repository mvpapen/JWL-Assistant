"""Stage 4: component / architecture analysis (components.py, architecture.py, arch_cli.py, report/architecture_md.py)."""

from __future__ import annotations

import json
import re

import pytest

from conftest import FIXTURES, analyze_path
from jwl_analyzer import arch_cli
from jwl_analyzer.arch_cli import build
from jwl_analyzer.components import Architecture, load_specs
from jwl_analyzer.report.architecture_md import render_all


@pytest.fixture(scope="module")
def fx(pwsh_available):
    res = analyze_path(FIXTURES / "components.ps1")
    arch = Architecture(res.ctx)
    return arch, build(arch), res.ctx


def verdicts(arch, comp):
    return {u.name: arch.rel[comp][k] for k, u in arch.units.items() if k in arch.rel[comp]}


# ------------------------------------------------------------------------------------------------- evidence, not names
class TestMembershipIsEvidence:
    def test_boundary_code_makes_a_function_core(self, fx):
        arch, *_ = fx
        v = verdicts(arch, "xr")
        assert v["Set-XrFader"] == "core" and v["Show-MixerPanel"] == "core" and v["Test-MixerPing"] == "core"  # '/ch/01/mix/fader' etc.
        assert verdicts(arch, "zoom")["Join-ZoomMeeting"] == "core"  # the 'Zoom Meeting' window and zoom.exe

    def test_a_matching_name_without_evidence_is_not_membership(self, fx):
        arch, *_ = fx
        assert verdicts(arch, "xr")["ConvertTo-XrDb"] == "name-only"
        assert verdicts(arch, "zoom")["Show-ZoomWebPage"] == "name-only"  # web-page zoom: the real-script false positive

    def test_name_match_plus_a_call_or_settings_or_state_is_support(self, fx):
        arch, *_ = fx
        v = verdicts(arch, "xr")
        assert v["Update-XrStatus"] == "support"  # calls members
        assert v["Read-XrSettings"] == "support"  # reads Cfg.XR.*
        assert v["Send-XrOsc"] == "support"  # only the endpoint setting (config), not protocol bytes in its own text
        z = verdicts(arch, "zoom")
        assert z["Read-ZoomName"] == "support" and z["Get-ZoomLevel"] == "support"

    def test_a_function_not_named_for_the_component_joins_when_only_it_calls_it(self, fx):
        arch, *_ = fx
        assert verdicts(arch, "xr")["Helper-OnlyXr"] == "support"
        assert arch.why["xr"][next(k for k, u in arch.units.items() if u.name == "Helper-OnlyXr")] == ["only called from this component"]

    def test_one_boundary_mention_in_an_unrelated_function_is_incidental(self, fx):
        arch, *_ = fx
        assert verdicts(arch, "zoom")["Show-Banner"] == "incidental"

    def test_config_reference_alone_is_not_transport(self, fx):
        arch, *_ = fx
        send = next(k for k, u in arch.units.items() if u.name == "Send-XrOsc")
        assert arch.rel["xr"][send] != "core"

    def test_other_components_are_not_confused(self, fx):
        arch, *_ = fx
        assert verdicts(arch, "obs")["Set-ObsScene"] == "core" and "Set-XrFader" not in verdicts(arch, "obs")
        assert verdicts(arch, "xr")["Set-ObsScene"] == "touches"  # calls XR but is not XR


class TestSpecs:
    def test_specs_load_with_kinds(self):
        specs = load_specs()
        assert set(specs) >= {"xr", "zoom", "obs"}
        kinds = {b.kind for s in specs.values() for b in s.boundary}
        assert kinds == {"transport", "config", "weak"}
        assert specs["xr"].cfg_section == "XR" and specs["zoom"].cfg_section == "Zoom"

    def test_mention_patterns_are_case_sensitive(self):
        specs = load_specs()
        assert specs["xr"].mention.search("RectangleToScreen") is None  # 'osc' inside 'ToScreen' is not an OSC identifier
        assert specs["xr"].mention.search("Send-XrOsc")
        assert specs["xr"].mention.search("xray") is None and specs["xr"].mention.search("an xr_machine") is None  # lower-case 'xr' + letter is not an XR identifier
        assert specs["obs"].mention.search("observer") is None


# ------------------------------------------------------------------------------------------------- variables
class TestVariableOwnership:
    def test_home_follows_the_writers_not_the_readers(self, fx):
        arch, *_ = fx
        assert arch.var_home["_xrbusy"] == "xr"
        assert arch.var_home["_lastprogramscene"] == "obs"  # written by OBS code, only read by XR
        assert arch.var_home["xrlevels"] == "xr"  # written by XR, read by Zoom
        assert arch.var_home["zoomraised"] == "zoom"

    def test_infrastructure_is_not_owned_by_a_component(self, fx):
        arch, *_ = fx
        assert arch.var_home["cfg"] == "main" and arch.exclusive_comps("cfg") == []

    def test_a_variable_written_by_a_component_and_by_ordinary_code_is_infrastructure(self, fx):
        arch, m, _ = fx
        assert arch.var_home["statustext"] == "shared:main+xr"
        assert arch.exclusive_comps("statustext") == []  # shared with the main application: nobody owns it
        v = m["components"]["xr"]["variables"]
        assert "StatusText" in [r["variable"] for r in v["infrastructure"]] and "StatusText" not in [r["variable"] for r in v["private"]]
        assert all(not any(x["variable"] == "StatusText" for x in e["variables"]["items"]) for e in m["edges"].values())

    def test_settings_keys_are_attributed_by_section(self, fx):
        arch, *_ = fx
        zoom_reader = next(u for u in arch.units.values() if u.name == "Read-ZoomName")
        xr_reader = next(u for u in arch.units.values() if u.name == "Read-XrSettings")
        assert [k[2] for k in arch.cfg_in("Zoom", zoom_reader.line, zoom_reader.end)] == ["JoinName"]
        assert arch.cfg_in("XR", zoom_reader.line, zoom_reader.end) == []  # a Zoom key is not an XR setting
        assert [k[2] for k in arch.cfg_in("XR", xr_reader.line, xr_reader.end)] == ["Ducking"]

    def test_groups_for_the_xr_component(self, fx):
        _, m, _ = fx
        v = m["components"]["xr"]["variables"]
        assert [r["variable"] for r in v["private"]] == ["_scanDlg", "_xrBusy", "btnXrScan"]  # original spelling, not the lower-case key
        assert [r["variable"] for r in v["state_used_outside"]] == ["XrLevels"]
        assert [r["variable"] for r in v["infrastructure"]] == ["Cfg", "StatusText"]
        assert [r["variable"] for r in v["named_but_outside"]] == ["XrTimer"]
        out = v["state_used_outside"][0]["outside"]
        assert [(o["unit"], o["component"]) for o in out if o["unit"] == "Get-ZoomLevel"] == [("Get-ZoomLevel", "zoom")]

    def test_ui_elements_are_found_by_name_and_by_how_they_are_created(self, fx):
        _, m, _ = fx
        ui = {u["variable"]: u for u in m["components"]["xr"]["ui_controls"]}
        assert set(ui) == {"btnXrScan", "_scanDlg"}  # `_scanDlg` has no UI-looking name: it is found because it is created with New-Object ...Panel
        assert ui["btnXrScan"]["created_in"] == "Show-MixerPanel" and ui["btnXrScan"]["scope"] == "private"
        assert "XrTimer" not in ui and "_xrBusy" not in ui  # a timer is not a control

    def test_display_names_use_the_spelling_in_the_script(self, fx):
        arch, *_ = fx
        assert [arch.disp(v) for v in ("_xrbusy", "xrlevels", "global:cfg", "nonexistent")] == ["_xrBusy", "XrLevels", "Cfg", "nonexistent"]

    def test_top_level_initialisation_does_not_make_main_an_owner(self, fx):
        _, m, _ = fx
        rows = {r["variable"]: r for r in m["components"]["xr"]["variables"]["private"]}
        assert rows["_xrBusy"]["initialised_at_top_level"]  # `$script:_xrBusy = $false` at the top level
        assert rows["btnXrScan"]["initialised_at_top_level"] == []  # created inside a function: no top-level initialisation


# ------------------------------------------------------------------------------------------------- edges and independence
class TestDependencies:
    def test_obs_pushes_into_xr_with_a_call(self, fx):
        _, m, _ = fx
        e = m["edges"]["obs->xr"]
        assert e["counts"]["calls"] == 1 and e["calls"]["items"][0]["from"] == "Set-ObsScene" and e["calls"]["items"][0]["to"] == "Set-XrFader"

    def test_zoom_reading_xr_state_is_a_dependency(self, fx):
        _, m, _ = fx
        ind = m["independence"]["zoom->xr"]
        assert ind["direct_dependency"] and ind["variables"] == 1
        assert ind["evidence"]["variables"][0]["from"] == "Get-ZoomLevel" and ind["evidence"]["variables"][0]["variable"] == "XrLevels"

    def test_independent_pairs_are_reported_independent(self, fx):
        _, m, _ = fx
        for k in ("xr->zoom", "zoom->obs", "obs->zoom"):
            assert not m["independence"][k]["direct_dependency"], k

    def test_infrastructure_creates_no_edge(self, fx):
        _, m, _ = fx
        assert all(not any(v["variable"] == "Cfg" for v in e["variables"]["items"]) for e in m["edges"].values())

    def test_textual_mentions_are_not_dependencies(self, fx):
        _, m, _ = fx
        assert m["edges"]["zoom->xr"]["counts"]["mentions"] >= 1 and m["independence"]["obs->zoom"]["mentions"] == 0

    def test_units_that_use_both_xr_and_zoom_are_bridges(self, fx):
        _, m, _ = fx
        names = {b["unit"].split("@")[0] for b in m["independence"]["units_that_bridge_xr_and_zoom"]}
        assert names == {"$timerBridge.Add_Tick", "$timerOrchestrate.Add_Tick"}
        hubs = {h["unit"].split("@")[0]: h["components"] for h in m["coupling_hubs"]}
        assert hubs["$timerXrObs.Add_Tick"] == ["obs", "xr"]  # a coupling point, but not an XR-Zoom bridge
        assert "$timerXrObs.Add_Tick" not in names


# ------------------------------------------------------------------------------------------------- handlers, timers, runspaces
class TestHandlersAndTimers:
    def test_one_sided_top_level_handlers_join_their_component(self, fx):
        _, m, _ = fx
        assert [h["handler"].split("@")[0] for h in m["components"]["xr"]["top_level_handlers_in_main"]] == ["$timerDuck.Add_Tick"]
        assert [h["handler"].split("@")[0] for h in m["components"]["zoom"]["top_level_handlers_in_main"]] == ["$btnZoomJoin.Add_Click"]

    def test_orchestration_and_bridge_handlers_stay_in_main(self, fx):
        arch, *_ = fx
        for name in ("$timerBridge.Add_Tick", "$timerOrchestrate.Add_Tick", "$script:Form.Add_FormClosing"):
            u = next(u for u in arch.units.values() if u.name.startswith(name))
            assert arch.assigned(u) == [], name

    def test_a_big_one_sided_handler_that_orchestrates_other_features_stays_in_main(self, fx):
        arch, *_ = fx
        u = next(u for u in arch.units.values() if u.name.startswith("$timerBigXr"))
        assert arch.assigned(u) == []  # 9 XR evidence lines, but it also drives four unrelated functions

    def test_a_helper_only_called_by_a_member_handler_joins_after_the_handler_does(self, fx):
        arch, *_ = fx
        assert verdicts(arch, "xr")["Only-DuckHelper"] == "support"  # becomes possible once $timerDuck is an XR member

    def test_a_unit_that_is_core_for_two_components_does_not_pull_in_its_helper(self, fx):
        arch, *_ = fx
        hub = next(u for u in arch.units.values() if u.name == "Hub-Fn")
        assert arch.assigned(hub) == ["xr", "zoom"] and arch._is_hub(hub.key)
        callee = next(u for u in arch.units.values() if u.name == "Hub-Callee")
        assert arch.assigned(callee) == []  # "only called from this component" does not hold for a hub's callee

    def test_obs_to_xr_calls_are_exact_or_adjacent(self, fx):
        _, m, _ = fx
        rows = {(d["unit"].split("@")[0], d["calls"], d["kind"]) for d in m["obs_driving_xr"]}
        assert ("Set-ObsScene", "Set-XrFader", "exact") in rows  # OBS member code
        assert ("$timerOrchestrate.Add_Tick", "Set-XrFader", "adjacent") in rows  # an OBS call sits within 12 lines
        assert not any(d["unit"].startswith("$timerDuck") for d in m["obs_driving_xr"])  # XR-only handler: no OBS call nearby

    def test_a_reused_local_timer_name_is_scoped_to_its_function(self, fx):
        _, m, _ = fx
        local = {t["created_in"]: t["components"] for t in m["timers"] if t["scope"] == "local"}
        assert local == {"Start-XrTimer": ["xr"], "Start-ZoomTimer": ["zoom"]}  # `$t` is not shared between the two
        for t in m["timers"]:
            if t["scope"] == "local":
                assert all(o["unit"] == t["created_in"] for o in t["start_stop_dispose"])

    def test_script_timer_is_recorded_with_interval(self, fx):
        _, m, _ = fx
        t = next(t for t in m["timers"] if t["scope"] == "script")
        assert t["variable"] == "$script:xrtimer" and t["interval"] == "1500" and t["created_in"] == "<main>"


# ------------------------------------------------------------------------------------------------- mixer boundary
class TestMixerBoundary:
    def test_send_xrosc_callers_and_addresses(self, fx):
        _, m, _ = fx
        mb = m["mixer_boundary"]
        by = {d["unit"]: d for d in mb["send_xrosc_callers"]}
        assert by["Start-XrReceiver"]["addresses"] == ["/meters", "/xremote"] and by["Start-XrReceiver"]["sends"] == 2
        assert by["$timerBridge.Add_Tick@64"]["component"] == "main"  # main-script code that talks to the mixer through XR
        assert mb["send_xrosc_call_sites"] == 11  # 9 before Hub-Fn, which adds two more
        assert mb["osc_addresses_sent_via_send_xrosc"]["/lr/mix/fader"] == 2

    def test_socket_is_found_in_the_function_that_creates_it(self, fx):
        _, m, _ = fx
        tu = {u["unit"]: u for u in m["mixer_boundary"]["transport_units"]}
        assert "Send-XrOsc" in tu and tu["Send-XrOsc"]["udp_clients_created"]
        assert {o["op"] for o in tu["Send-XrOsc"]["socket_operations"]} >= {"Connect", "Send", "Close"}
        assert tu["Send-XrOsc"]["direction"] == "send"
        assert m["mixer_boundary"]["endpoint_settings"] == ["MixerIP", "OscPort"]


# ------------------------------------------------------------------------------------------------- plan inputs
class TestPlanInputs:
    def test_shutdown_records_calls_and_stops_in_the_closing_handler(self, fx):
        _, m, _ = fx
        row = m["components"]["xr"]["shutdown"]["called_during_exit"][0]
        assert "FormClosing" in row["where"]
        assert [c["call"] for c in row["calls"]] == ["Stop-XrReceiver"]
        assert [s["op"] for s in row["stops"]] == ["$script:XrTimer.Stop()"]  # a timer named for XR is stopped here
        assert {t["name"] for t in m["components"]["xr"]["shutdown"]["teardown_functions"]} == {"Stop-XrReceiver", "Hide-MixerPanel"}

    def test_load_blocks_split_around_unrelated_code(self, fx):
        _, m, _ = fx
        blocks = m["components"]["xr"]["load"]["blocks"]
        assert len(blocks) >= 3
        assert any("Unrelated-Thing" not in b["names"] for b in blocks)
        first = blocks[0]
        assert first["start"] < blocks[-1]["start"]

    def test_extraction_order_puts_leaves_first(self, fx):
        _, m, _ = fx
        order = {f: e["level"] for e in m["components"]["xr"]["extraction_order"] for f in e["functions"]}
        assert order["Send-XrOsc"] == 0 and order["Set-XrFader"] == 1 and order["Update-XrStatus"] == 2
        assert order["Update-XrStatus"] > order["Start-XrReceiver"] > order["Send-XrOsc"]

    def test_scope_risks(self, fx):
        _, m, _ = fx
        s = m["components"]["xr"]["scope_risks"]
        assert s["script_path_dependent_code"]["count"] == 1  # $PSScriptRoot
        assert s["closures"]["count"] == 1
        assert [d["name"] for d in s["duplicate_definitions"]] == ["Test-MixerPing"]  # listed once, not once per definition

    def test_top_level_touchpoints(self, fx):
        _, m, _ = fx
        kinds = {k for t in m["components"]["xr"]["top_level_touchpoints"] for k in t["kinds"]}
        assert {"variable assigned", "handler registered"} <= kinds

    def test_interface_lists_functions_called_from_outside(self, fx):
        _, m, _ = fx
        names = {i["name"] for i in m["components"]["xr"]["interface"]}
        assert {"Set-XrFader", "Stop-XrReceiver", "Send-XrOsc"} <= names

    def test_movability_grades(self, fx):
        _, m, _ = fx
        g = {x["name"]: x["grade"] for x in m["components"]["xr"]["movability"]}
        assert g["Send-XrOsc"] == "B"  # uses the configuration object (infrastructure)
        assert g["Helper-OnlyXr"] == "A"
        z = {x["name"]: x["grade"] for x in m["components"]["zoom"]["movability"]}
        assert z["Get-ZoomLevel"] == "C"  # reads XR state

    def test_consumers_outside_and_shared_utilities(self, fx):
        _, m, _ = fx
        cons = {c["unit"].split("@")[0]: c for c in m["components"]["xr"]["consumers_outside"]}
        assert cons["$timerOrchestrate.Add_Tick"]["serves_only_this_component"] is False
        assert "Set-XrFader" in cons["Set-ObsScene"]["calls"] and cons["Set-ObsScene"]["other_components_touched"] == ["obs"]
        out = {r["name"]: r for r in m["components"]["xr"]["shared_utilities"]["outbound"]}
        assert out["Log"]["calls_from_component"] == 1 and out["Log"]["verdict"] == "shared utility: retain in main"
        assert "Only-DuckHelper" not in out  # a member is never reported as an outbound utility


class TestRegions:
    def test_code_inside_large_units_counts_only_this_components_lines(self, fx):
        arch, *_ = fx
        from jwl_analyzer.architecture import Analyses

        rows = {r["unit"].split("@")[0]: r for r in Analyses(arch).large_unit_regions("xr", min_loc=3, gap=0)}
        assert rows["$timerBigXr.Add_Tick"]["evidence_lines"] == 9  # nine XR calls
        assert rows["$timerOrchestrate.Add_Tick"]["evidence_lines"] == 1  # its Zoom and OBS lines are not counted for XR
        assert rows["$timerBridge.Add_Tick"]["evidence_lines"] == 2
        assert "Show-MixerPanel" not in rows and "Hub-Fn" not in rows  # members are not "inside another unit"
        assert Analyses(arch).large_unit_regions("xr") == []  # nothing in the fixture is 300 lines long

    def test_regions_inside_a_mixed_unit(self, fx):
        arch, m, ctx = fx
        from jwl_analyzer.architecture import Analyses

        u = next(u for u in arch.units.values() if u.name.startswith("$timerOrchestrate"))
        regs = Analyses(arch).regions(u.line, u.end, ("xr", "zoom", "obs"), gap=0)
        comps = [tuple(r["components"]) for r in regs]
        assert ("xr",) in comps and ("zoom",) in comps and ("obs",) in comps


# ------------------------------------------------------------------------------------------------- report and CLI
class TestReportAndCli:
    def test_render_all_contents(self, fx):
        _, m, ctx = fx
        m = {**m, "meta": {"file": "x.ps1", "sha256": "0" * 64, "lines": 1, "functions": 1, "parse_errors": 0, "analyzer_version": "t", "read_only_check": "ok"}}
        files = render_all(m, ctx)
        assert set(files) == {"architecture_report.md", "plan_XR_Mixer.md", "plan_Zoom.md", "dependency_diagram.md"}
        assert "flowchart LR" in files["dependency_diagram.md"]
        mermaid = files["dependency_diagram.md"].split("```mermaid")[1].split("```")[0]
        assert 'ZOOM -.->|"DEPENDENCY: Get-ZoomLevel reads XrLevels (1 variable)"| XR' in mermaid  # built from the evidence, not hard-coded names
        assert 'POLL' in mermaid and 'PUSH: 1 direct calls to Set-XrFader' in mermaid
        assert mermaid.count('BRIDGE[') == 1 and "$timerBridge.Add_Tick (L64)" in mermaid  # one node listing the units, not one repeated node id
        plan = files["plan_XR_Mixer.md"]
        for heading in ("Functions to move", "Functions that stay in the main script", "Shared variables required", "Initialisation and shutdown sequence", "Dependencies on other components", "Potential risks", "Recommended extraction order", "Regression tests needed"):
            assert heading in plan, heading
        assert "Proposal only" in plan and "Nothing has been moved" in plan
        assert "127.0.0.2" in plan  # the loopback address that Send-XrOsc accepts
        assert "ConvertTo-XrDb" in plan  # name-only functions are listed as such, not silently moved
        assert re.search(r"Independence guard", files["plan_Zoom.md"])

    def test_cli_writes_reports_and_leaves_the_source_alone(self, tmp_path, pwsh_available, capsys):
        src = tmp_path / "app.ps1"
        src.write_text((FIXTURES / "components.ps1").read_text(encoding="utf-8"), encoding="utf-8")
        before = (src.read_bytes(), src.stat().st_mtime_ns)
        out = tmp_path / "out"
        assert arch_cli.main([str(src), "--out", str(out), "--no-cache"]) == 0
        assert {p.name for p in out.iterdir()} == {"architecture.json", "architecture_report.md", "plan_XR_Mixer.md", "plan_Zoom.md", "dependency_diagram.md"}
        assert (src.read_bytes(), src.stat().st_mtime_ns) == before
        assert {p.name for p in tmp_path.iterdir()} == {"app.ps1", "out"}
        data = json.loads((out / "architecture.json").read_text(encoding="utf-8"))
        assert data["meta"]["parse_errors"] == 0 and "passed" in data["meta"]["read_only_check"]

    def test_cli_refuses_to_overwrite_and_to_write_beside_the_script(self, tmp_path, pwsh_available, capsys):
        src = tmp_path / "app.ps1"
        src.write_text("function A { 1 }\n", encoding="utf-8")
        out = tmp_path / "out"
        assert arch_cli.main([str(src), "--out", str(out), "--no-cache"]) == 0
        assert arch_cli.main([str(src), "--out", str(out), "--no-cache"]) == 2
        assert "already contains an architecture analysis" in capsys.readouterr().err
        assert arch_cli.main([str(src), "--out", str(out), "--no-cache", "--overwrite"]) == 0
        assert arch_cli.main([str(src), "--out", str(tmp_path)]) == 2
        assert arch_cli.main([str(tmp_path / "nope.ps1"), "--out", str(tmp_path / "o2")]) == 2

    def test_empty_script_does_not_crash(self, tmp_path, pwsh_available):
        src = tmp_path / "e.ps1"
        src.write_text("", encoding="utf-8")
        assert arch_cli.main([str(src), "--out", str(tmp_path / "o"), "--no-cache"]) == 0
