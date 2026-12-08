"""Real-script validation of the architecture analysis (Stage 4). Slow: marked `real_script`.

Facts are pinned to JWL+OBS Assistant v7.1.0 (SHA-256 below). If the script changes, the exact-fact tests skip and only
structural checks run.
"""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from jwl_analyzer.extract import find_pwsh

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT.parent.parent / "JWL+OBS Assistant v7.1.0.ps1"
KNOWN_SHA256 = "f755cf86b960e5acbdd9b0b5fa7cd9ef17ecde0d21594baf8d6f01894a49c804"  # v7.1.0 with the Zoom polling corrections 1 and 2 (was 623446a7...d0a4, originally 71fba07d...83fe)

pytestmark = [
    pytest.mark.real_script,
    pytest.mark.skipif(not SCRIPT.exists(), reason="JWL Assistant script not present"),
    pytest.mark.skipif(find_pwsh() is None, reason="PowerShell 7 (pwsh) not installed"),
]


def sha(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def run(out: Path, seed: str) -> subprocess.CompletedProcess:
    env = {**os.environ, "PYTHONHASHSEED": seed, "PYTHONIOENCODING": "utf-8"}
    return subprocess.run([sys.executable, "-m", "jwl_analyzer.arch_cli", str(SCRIPT), "--out", str(out), "--no-cache"], cwd=ROOT, capture_output=True, text=True, env=env, timeout=900)


@pytest.fixture(scope="module")
def runs(tmp_path_factory):
    before = {"sha": sha(SCRIPT), "stat": (SCRIPT.stat().st_size, SCRIPT.stat().st_mtime_ns), "siblings": sorted(p.name for p in SCRIPT.parent.iterdir())}
    outs = []
    for seed in ("3", "999"):
        out = tmp_path_factory.mktemp(f"arch_{seed}") / "out"
        proc = run(out, seed)
        assert proc.returncode == 0, proc.stderr
        outs.append(out)
    after = {"sha": sha(SCRIPT), "stat": (SCRIPT.stat().st_size, SCRIPT.stat().st_mtime_ns), "siblings": sorted(p.name for p in SCRIPT.parent.iterdir())}
    return {"before": before, "after": after, "outs": outs, "model": json.loads((outs[0] / "architecture.json").read_text(encoding="utf-8"))}


def test_source_untouched_and_outputs_deterministic(runs):
    assert runs["before"] == runs["after"]
    a, b = runs["outs"]
    names = sorted(p.name for p in a.iterdir())
    assert names == ["architecture.json", "architecture_report.md", "dependency_diagram.md", "plan_XR_Mixer.md", "plan_Zoom.md"]
    for n in names:
        assert (a / n).read_bytes() == (b / n).read_bytes(), f"{n} differs between runs"


def test_structure(runs):
    m = runs["model"]
    assert m["meta"]["parse_errors"] == 0 and m["meta"]["functions"] > 500
    for comp in ("xr", "zoom", "obs"):
        c = m["components"][comp]
        assert c["member_functions"] > 20 and c["functions"] and c["settings"]["keys"]
        # every member function is unique and has a verdict that grants membership
        assert len({(f["name"], f["line"]) for f in c["functions"]}) == len(c["functions"])
        assert {f["verdict"] for f in c["functions"]} <= {"core", "support"}


@pytest.mark.skipif(sha(SCRIPT) != KNOWN_SHA256 if SCRIPT.exists() else True, reason="script changed since the facts below were recorded")
class TestKnownFactsOfV710:
    def test_member_counts(self, runs):
        c = runs["model"]["components"]
        assert (c["xr"]["member_functions"], c["zoom"]["member_functions"], c["obs"]["member_functions"]) == (36, 76, 77)  # Zoom was 71: +3 helpers (correction 1), +2 (correction 2)

    def test_independence_verdicts(self, runs):
        ind = runs["model"]["independence"]
        assert ind["zoom->xr"]["direct_dependency"] is True  # Test-ZoomAudioActive reads XrMeterLevels
        assert [e["from"] for e in ind["zoom->xr"]["evidence"]["variables"]] == ["Test-ZoomAudioActive"]
        assert ind["xr->zoom"]["direct_dependency"] is False
        assert ind["zoom->obs"]["direct_dependency"] is False and ind["obs->zoom"]["direct_dependency"] is False

    def test_obs_pushes_to_xr_and_xr_polls_obs(self, runs):
        m = runs["model"]
        ind = m["independence"]
        calls = {(e["from"].split("@")[0], e["to"]) for e in ind["obs->xr"]["evidence"]["calls"]}
        assert calls == {("Invoke-AutoStartScenes", "Restore-XrSnapshot"), ("Invoke-ObsSceneChange", "Restore-XrSnapshot")}  # exact: OBS member code
        adjacent = {(d["unit"].split("@")[0], d["line"]) for d in m["obs_driving_xr"] if d["kind"] == "adjacent" and d["calls"] == "Restore-XrSnapshot"}
        assert adjacent == {("$btnCut.Add_Click", 14609), ("$btnCut.Add_Click", 14659), ("$script:meetingTimer.Add_Tick", 28104)}  # were 14566, 14616, 27940 originally (+43, +43, +164)
        polled = {e["variable"] for e in ind["xr->obs"]["evidence"]["variables"]}
        assert polled == {"_lastProgramScene"}  # XR's ducking timer reads the OBS scene variable; XR has no OBS call of its own
        assert ind["xr->obs"]["calls"] == 0

    def test_xr_zoom_bridge_is_in_main(self, runs):
        names = {b["unit"].split("@")[0] for b in runs["model"]["independence"]["units_that_bridge_xr_and_zoom"]}
        assert "$script:ZoomRaiseTimer.Add_Tick" in names

    def test_name_based_false_positives_are_not_members(self, runs):
        zoom = runs["model"]["components"]["zoom"]
        members = {f["name"] for f in zoom["functions"]}
        assert not members & {"Get-WebPresenterUserZoom", "Sync-WebPresenterZoom", "Step-WebPresenterZoom"}  # web-page zoom, not Zoom Meeting
        assert {f["name"] for f in zoom["name_only"]} >= {"Sync-WebPresenterZoom", "Step-WebPresenterZoom"}
        assert "Start-AutoHandScan" in members  # evidence (the Zoom window) finds it though its name does not say Zoom

    def test_mixer_boundary(self, runs):
        mb = runs["model"]["mixer_boundary"]
        assert mb["endpoint_settings"] == ["MixerIP", "OscPort"]
        assert {u["unit"] for u in mb["transport_units"]} >= {"Send-XrOsc", "Start-XrMeterReceiver", "Receive-XrMeterPackets"}
        assert mb["send_xrosc_call_sites"] == 18

    def test_shutdown_calls_are_found(self, runs):
        where = {r["where"].split("@")[0] for r in runs["model"]["components"]["xr"]["shutdown"]["called_during_exit"]}
        assert "$script:form.Add_FormClosing" in where
