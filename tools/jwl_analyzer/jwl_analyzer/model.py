"""Plain data structures shared across the analyzer."""

from __future__ import annotations

from dataclasses import dataclass, field

SEVERITY_ORDER = {"info": 0, "low": 1, "medium": 2, "high": 3}
MAIN = "<main>"


def severity_at_least(severity: str, minimum: str) -> bool:
    return SEVERITY_ORDER[severity] >= SEVERITY_ORDER[minimum]


def lower_severity(severity: str, steps: int = 1) -> str:
    order = ["info", "low", "medium", "high"]
    return order[max(0, order.index(severity) - steps)]


@dataclass
class Function:
    idx: int
    name: str
    start: int
    end: int
    params: list[str]
    complexity: int
    nesting: int
    handlers: int
    area: str = "unclassified"
    area_inferred: bool = False
    parent: int | None = None  # index of the enclosing function for nested function definitions
    conditional: bool = False  # defined inside an if/try/loop/scriptblock rather than unconditionally
    rs: int = -1  # runspace group when defined inside a runspace scriptblock (-1: main session)
    conds: list = field(default_factory=list)  # if-conditions guarding the definition
    body_hash: str = ""  # hash of the body tokens (comments/layout ignored)

    @property
    def loc(self) -> int:
        return self.end - self.start + 1


@dataclass
class Finding:
    rule_id: str
    severity: str
    message: str
    line: int
    function: str | None = None
    area: str | None = None
    category: str | None = None
    details: dict = field(default_factory=dict)
    # How well the evidence supports the finding (reliability rules only): confirmed | inferred | name-only | uncertain
    confidence: str | None = None

    def to_dict(self) -> dict:
        return {
            "rule": self.rule_id,
            "severity": self.severity,
            "message": self.message,
            "line": self.line,
            "function": self.function,
            "area": self.area,
            "category": self.category,
            "confidence": self.confidence,
            "details": self.details,
        }
