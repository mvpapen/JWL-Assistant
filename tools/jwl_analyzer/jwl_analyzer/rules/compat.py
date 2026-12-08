"""JWL005: Windows PowerShell 5.1 compatibility.

Parse errors come from the optional `--compat51` pass (the extractor run under powershell.exe).
Pattern checks for runtime-only incompatibilities always run.
"""

from __future__ import annotations

import re
from typing import Iterable

from ..context import AnalysisContext
from ..model import Finding
from . import rule

# (regex on the command text, reason)
RUNTIME_PATTERNS = [
    (re.compile(r"ForEach-Object.*\s-Parallel\b|\s%\s.*\s-Parallel\b", re.I), "ForEach-Object -Parallel requires PowerShell 7"),
    (re.compile(r"\s-AsHashtable\b", re.I), "-AsHashtable requires PowerShell 6+"),
    (re.compile(r"\s-AsByteStream\b", re.I), "-AsByteStream requires PowerShell 6+"),
    (re.compile(r"\s-SkipHttpErrorCheck\b|\s-SkipCertificateCheck\b", re.I), "Parameter exists only in PowerShell 7"),
    (re.compile(r"\s-Encoding\s+utf8(NoBOM|BOM)\b", re.I), "Encoding utf8NoBOM/utf8BOM requires PowerShell 6+"),
]
RUNTIME_COMMANDS = {
    "test-json": "Test-Json requires PowerShell 6.1+",
    "join-string": "Join-String requires PowerShell 6+",
    "get-error": "Get-Error requires PowerShell 7.0+",
    "convertfrom-markdown": "ConvertFrom-Markdown requires PowerShell 6.1+",
}


@rule("JWL005", "Windows PowerShell 5.1 compatibility")
def compat51(ctx: AnalysisContext) -> Iterable[Finding]:
    if ctx.compat51 is not None:
        for e in ctx.compat51.get("parseErrors", []):
            yield Finding(
                rule_id="JWL005",
                severity="high",
                message=f"Does not parse under Windows PowerShell 5.1: {e['message']}",
                line=e["line"],
                category="parse-5.1",
                details={"error_id": e["id"], "text": e["text"], "column": e["column"]},
            )
    for c in ctx.calls:
        reason = RUNTIME_COMMANDS.get(c["name"].lower())
        if reason is None:
            for pattern, why in RUNTIME_PATTERNS:
                if pattern.search(c["text"]):
                    reason = why
                    break
        if reason:
            yield Finding(
                rule_id="JWL005",
                severity="medium",
                message=reason,
                line=c["line"],
                function=ctx.owner(c["fn"]),
                area=ctx.area_of(c["fn"]),
                category="runtime-5.1",
                details={"command": c["name"], "text": c["text"][:120]},
            )
