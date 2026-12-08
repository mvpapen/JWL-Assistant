"""Shared test helpers."""

from __future__ import annotations

from pathlib import Path

import pytest

from jwl_analyzer.analysis import AnalysisResult, analyze
from jwl_analyzer.areas import load_areas
from jwl_analyzer.context import AnalysisContext
from jwl_analyzer.extract import find_pwsh, run_extractor
from jwl_analyzer.safety import read_source_text

FIXTURES = Path(__file__).parent / "fixtures"


def pytest_configure(config):
    config.addinivalue_line("markers", "real_script: validation against the real JWL Assistant script (slow, ~1 minute)")


def analyze_path(path: Path, **kw) -> AnalysisResult:
    """Extract and analyze `path` in-process (no cache)."""
    data = run_extractor(path, find_pwsh(), cache_dir=None)
    ctx = AnalysisContext(data, read_source_text(path), load_areas(), **kw)
    return analyze(ctx)


@pytest.fixture(scope="session")
def pwsh_available():
    if find_pwsh() is None:
        pytest.skip("PowerShell 7 (pwsh) not installed")
    return True


@pytest.fixture
def analyze_text(tmp_path, pwsh_available):
    """analyze_text(text) -> AnalysisResult for a temporary .ps1 file."""
    counter = {"n": 0}

    def run(text: str, name: str | None = None) -> AnalysisResult:
        counter["n"] += 1
        p = tmp_path / (name or f"case{counter['n']}.ps1")
        p.write_text(text, encoding="utf-8")
        return analyze_path(p)

    return run


@pytest.fixture(scope="session")
def fixture_result(pwsh_available):
    """fixture_result('perf.ps1') -> AnalysisResult, cached per file for the whole run."""
    cache: dict[str, AnalysisResult] = {}

    def get(name: str) -> AnalysisResult:
        if name not in cache:
            cache[name] = analyze_path(FIXTURES / name)
        return cache[name]

    return get
