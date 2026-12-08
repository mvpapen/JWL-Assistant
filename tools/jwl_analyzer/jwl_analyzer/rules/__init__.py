"""Rule registry. Add a rule by writing a function in a module under `rules/` and decorating it."""

from __future__ import annotations

import importlib
import pkgutil
from dataclasses import dataclass
from typing import Callable, Iterable

from ..context import AnalysisContext
from ..model import Finding, SEVERITY_ORDER, severity_at_least

RuleFn = Callable[[AnalysisContext], Iterable[Finding]]


@dataclass(frozen=True)
class RuleInfo:
    rule_id: str
    title: str
    fn: RuleFn


RULES: dict[str, RuleInfo] = {}


def rule(rule_id: str, title: str) -> Callable[[RuleFn], RuleFn]:
    def deco(fn: RuleFn) -> RuleFn:
        if rule_id in RULES:
            raise ValueError(f"Duplicate rule id {rule_id}")
        RULES[rule_id] = RuleInfo(rule_id, title, fn)
        return fn

    return deco


def load_all() -> dict[str, RuleInfo]:
    for mod in pkgutil.iter_modules(__path__):  # type: ignore[name-defined]
        importlib.import_module(f"{__name__}.{mod.name}")
    return RULES


def run_rules(ctx: AnalysisContext, selected: set[str] | None = None, min_severity: str = "info") -> list[Finding]:
    load_all()
    findings: list[Finding] = []
    for rid in sorted(RULES):
        if selected and rid not in selected:
            continue
        for f in RULES[rid].fn(ctx):
            if severity_at_least(f.severity, min_severity):
                findings.append(f)
    findings.sort(key=lambda f: (-SEVERITY_ORDER[f.severity], f.rule_id, f.line))
    return findings
