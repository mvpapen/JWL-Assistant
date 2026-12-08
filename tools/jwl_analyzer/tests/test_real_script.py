"""Real-script validation: the complete JWL Assistant script, end to end.

Slow (about a minute): marked `real_script`. Skipped when the script is not present.
Run only these with `pytest -m real_script`, or skip them with `pytest -m "not real_script"`.
"""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from jwl_analyzer.extract import find_pwsh, find_windows_powershell

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT.parent.parent / "JWL+OBS Assistant v7.1.0.ps1"
KNOWN_SHA256 = "f755cf86b960e5acbdd9b0b5fa7cd9ef17ecde0d21594baf8d6f01894a49c804"  # v7.1.0 with the Zoom polling corrections 1 and 2 (was 623446a7...d0a4, originally 71fba07d...83fe)

pytestmark = [
    pytest.mark.real_script,
    pytest.mark.skipif(not SCRIPT.exists(), reason="JWL Assistant script not present"),
    pytest.mark.skipif(find_pwsh() is None, reason="PowerShell 7 (pwsh) not installed"),
]


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_cli(out: Path, hash_seed: str, *extra: str) -> subprocess.CompletedProcess:
    env = {**os.environ, "PYTHONHASHSEED": hash_seed, "PYTHONIOENCODING": "utf-8"}
    return subprocess.run(
        [sys.executable, "-m", "jwl_analyzer", str(SCRIPT), "--out", str(out), "--no-cache", "--module", "xr_mixer", *extra],
        cwd=ROOT, capture_output=True, text=True, env=env, timeout=900,
    )


@pytest.fixture(scope="module")
def runs(tmp_path_factory):
    """Two full runs with different hash seeds, plus the script's fingerprint before and after."""
    before = {"sha": sha256(SCRIPT), "stat": (SCRIPT.stat().st_size, SCRIPT.stat().st_mtime_ns), "siblings": sorted(p.name for p in SCRIPT.parent.iterdir())}
    outs = []
    for seed in ("1", "12345"):
        out = tmp_path_factory.mktemp(f"real_{seed}") / "out"
        proc = run_cli(out, seed, "--compat51")
        assert proc.returncode == 0, proc.stderr
        outs.append(out)
    after = {"sha": sha256(SCRIPT), "stat": (SCRIPT.stat().st_size, SCRIPT.stat().st_mtime_ns), "siblings": sorted(p.name for p in SCRIPT.parent.iterdir())}
    return {"before": before, "after": after, "outs": outs, "data": json.loads((outs[0] / "analysis.json").read_text(encoding="utf-8"))}


def test_source_script_is_untouched(runs):
    assert runs["before"] == runs["after"]
    assert runs["data"]["meta"]["sha256"] == runs["after"]["sha"]
    assert "passed" in runs["data"]["meta"]["read_only_check"]


def test_repeated_runs_are_byte_identical(runs):
    a, b = runs["outs"]
    names = sorted(p.name for p in a.iterdir())
    assert names == sorted(p.name for p in b.iterdir()) and "analysis.json" in names and "report.md" in names
    for name in names:
        assert (a / name).read_bytes() == (b / name).read_bytes(), f"{name} differs between runs"


def test_extraction_is_complete_under_both_parsers(runs):
    s = runs["data"]["summary"]
    assert s["parse_errors"] == 0
    if find_windows_powershell():
        assert runs["data"]["meta"]["compat51_status"].startswith("0 parse error(s)")
    assert s["functions"] > 500 and s["lines"] > 30000 and s["handlers"] > 300 and s["runspace_blocks"] >= 10


def test_every_function_has_a_unique_position_and_consistent_area(runs):
    fns = runs["data"]["functions"]
    assert len({(f["name"], f["line"]) for f in fns}) == len(fns)
    assert all(1 <= f["line"] <= f["end_line"] <= runs["data"]["summary"]["lines"] for f in fns)
    assert not [f for f in fns if f["name"] in ("Get-AfHandles", "Get-HotKeyWindowHandle") and f["area"] == "hand_alert"]


def test_every_finding_is_well_formed(runs):
    allowed = {"info", "low", "medium", "high"}
    for f in runs["data"]["findings"]:
        assert f["severity"] in allowed and f["rule"].startswith("JWL") and f["line"] >= 1 and f["message"]
        if f["rule"] in ("JWL001", "JWL002", "JWL010"):
            assert f["confidence"] in ("confirmed", "inferred", "name-only", "uncertain"), f
            assert f["details"].get("reasons") or f["rule"] == "JWL010"


@pytest.mark.skipif(sha256(SCRIPT) != KNOWN_SHA256 if SCRIPT.exists() else True, reason="script changed since the facts below were recorded")
class TestKnownFactsOfV710:
    """Exact facts recorded for JWL+OBS Assistant v7.1.0 with the Zoom polling corrections 1 and 2 (SHA-256 pinned above).

    Moved by the Zoom transfers (+261 lines, +5 functions): correction 1: Get-ZoomScanPauseMs, Reset-ZoomWaitingRoomPacing, Register-ZoomScanLoad;
    correction 2: Test-ZoomAttendanceYield (swallows +1), Stop-ZoomScanners (unguarded +1). Unresolved dynamic calls 151 -> 155 -> 161 (the `& $pct`
    and `& $isPartRow` calls). Line numbers after an edit shift: +28 at the fade-to-black code after correction 1, +15 more after correction 2.
    """

    def test_model_counts(self, runs):
        s = runs["data"]["summary"]
        assert (s["lines"], s["functions"], s["handlers"], s["runspace_blocks"], s["runspace_local_functions"]) == (33741, 569, 401, 18, 4)
        assert s["unresolved_dynamic_calls"] == 161

    def test_startup_compiles(self, runs):
        tiers = {k: len(v) for k, v in runs["data"]["performance"]["compiles_by_tier"].items()}
        assert tiers["startup"] == 16

    def test_obs_exit_path_failures_are_reported(self, runs):
        rows = [f for f in runs["data"]["findings"] if f["rule"] == "JWL010" and f["function"] == "Stop-ObsOutputsForExit"]
        by_request = {f["details"]["request"]: f for f in rows}
        assert {f["category"] for f in rows} == {"lost"}
        assert by_request["<dynamic .Stop>"]["severity"] == "high"  # stopping a live output on exit
        assert by_request["<dynamic .Status>"]["severity"] == "medium"  # a status query on the exit path
        assert {f["confidence"] for f in rows} == {"inferred"}  # the request type is computed at run time

    def test_fade_to_black_transition_failures_are_reported(self, runs):
        rows = [f for f in runs["data"]["findings"] if f["rule"] == "JWL010" and f["severity"] == "high" and f["function"] == "<main>"]
        assert {f["line"] for f in rows} >= {14603, 14604, 14605, 14623, 14624, 14635, 14636}  # were 14560-14593 originally (+28 correction 1, +15 correction 2)
        assert {f["confidence"] for f in rows} == {"confirmed"}

    def test_unclassified_silent_catches_stay_visible(self, runs):
        r = runs["data"]["reliability"]["review"]
        listed = {(x["rule"], x["line"], x["function"]) for x in r["needs_manual_investigation"]}
        unclassified = {(f["rule"], f["line"], f["function"]) for f in runs["data"]["findings"] if f["category"] == "unclassified"}
        assert unclassified and unclassified <= listed
        assert len([f for f in runs["data"]["findings"] if f["category"] == "unclassified" and f["rule"] in ("JWL001", "JWL002")]) >= 78
        assert all(f["severity"] in ("medium", "low") for f in runs["data"]["findings"] if f["category"] == "unclassified")

    def test_no_finding_is_confirmed_by_name_alone(self, runs):
        assert not [f for f in runs["data"]["findings"] if f["confidence"] == "name-only" and f["severity"] == "high"]

    def test_failure_mode_counts(self, runs):
        assert runs["data"]["reliability"]["mode_counts"] == {"unguarded": 283, "swallows": 128, "logs": 97, "partial": 45, "handles": 10, "throws": 6}


def test_default_output_dir_refuses_to_overwrite_preserved_reports():
    """Running with no --out would target the preserved reports/JWL_OBS_Assistant_v7.1.0 folder."""
    preserved = ROOT / "reports" / "JWL_OBS_Assistant_v7.1.0"
    if not (preserved / "analysis.json").exists():
        pytest.skip("original report folder not present")
    before = sha256(preserved / "analysis.json")
    proc = subprocess.run([sys.executable, "-m", "jwl_analyzer", str(SCRIPT), "--no-cache"], cwd=ROOT, capture_output=True, text=True, timeout=300)
    assert proc.returncode == 2 and "already contains an analysis" in proc.stderr
    assert sha256(preserved / "analysis.json") == before
