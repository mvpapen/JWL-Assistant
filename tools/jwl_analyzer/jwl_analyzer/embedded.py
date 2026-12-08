"""Classification of here-strings (embedded C#, XAML, HTML, scripts) found in the target."""

from __future__ import annotations

import re
from collections import Counter

from .context import AnalysisContext

CSHARP_RE = re.compile(r"\busing\s+System|\bnamespace\s+\w|\bpublic\s+(static\s+|sealed\s+|abstract\s+)?(class|struct|interface)\b|\[DllImport", re.I)
XAML_RE = re.compile(r"<\s*(Window|UserControl|Grid|StackPanel|Border|ResourceDictionary|Canvas)\b|xmlns\s*=", re.I)
HTML_RE = re.compile(r"<!DOCTYPE|<\s*html\b|<\s*script\b", re.I)
POWERSHELL_RE = re.compile(r"\bfunction\s+[\w-]+|\$\w+\s*=|\bparam\s*\(|Add-Type|New-Object", re.I)


def classify_here_string(head: str) -> str:
    if CSHARP_RE.search(head):
        return "csharp"
    if XAML_RE.search(head):
        return "xaml"
    if HTML_RE.search(head):
        return "html"
    if head.lstrip().startswith(("{", "[")):
        return "json"
    if POWERSHELL_RE.search(head):
        return "powershell"
    return "text"


def summarize_embedded(ctx: AnalysisContext) -> dict:
    items = []
    for h in ctx.here_strings:
        kind = classify_here_string(h["head"])
        items.append(
            {
                "kind": kind,
                "line": h["line"],
                "end_line": h["end"],
                "chars": h["len"],
                "function": ctx.owner(h["fn"]),
                "preview": h["head"][:80],
            }
        )
    by_kind = Counter(i["kind"] for i in items)
    chars_by_kind: Counter = Counter()
    for i in items:
        chars_by_kind[i["kind"]] += i["chars"]
    return {
        "count": len(items),
        "by_kind": dict(by_kind),
        "chars_by_kind": dict(chars_by_kind),
        "largest": sorted(items, key=lambda i: -i["chars"])[:10],
    }
