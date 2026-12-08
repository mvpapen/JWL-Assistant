"""Runs the Pester tests (PowerShell-side extractor facts) as part of the pytest run."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

import pytest

TESTS = Path(__file__).parent
PWSH = shutil.which("pwsh")

SCRIPT = (
    "Import-Module Pester -RequiredVersion 6.2.0 -ErrorAction Stop; "
    "$r = Invoke-Pester -Path '{path}' -PassThru -Output None; "
    "Write-Output \"PESTER passed=$($r.PassedCount) failed=$($r.FailedCount)\""
)


def _pester_available() -> bool:
    if not PWSH:
        return False
    probe = subprocess.run(
        [PWSH, "-NoProfile", "-Command", "if (Get-Module -ListAvailable Pester | Where-Object Version -eq '6.2.0') { 'yes' }"],
        capture_output=True,
        text=True,
    )
    return "yes" in probe.stdout


@pytest.mark.skipif(not _pester_available(), reason="PowerShell 7 with Pester 6.2.0 not available")
@pytest.mark.parametrize("suite", ["Extractor.Tests.ps1"])
def test_pester_suite_passes(suite):
    proc = subprocess.run(
        [PWSH, "-NoProfile", "-Command", SCRIPT.format(path=str(TESTS / suite))],
        capture_output=True,
        text=True,
        timeout=300,
    )
    line = next((l for l in proc.stdout.splitlines() if l.startswith("PESTER ")), "")
    assert line, f"Pester did not report a result:\n{proc.stdout}\n{proc.stderr}"
    passed = int(line.split("passed=")[1].split()[0])
    failed = int(line.split("failed=")[1].split()[0])
    assert failed == 0, f"{failed} Pester test(s) failed in {suite}"
    assert passed > 0
