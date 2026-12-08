"""Area configuration: maps function and variable names to functional areas."""

from __future__ import annotations

import re
import tomllib
from dataclasses import dataclass, field
from pathlib import Path

DEFAULT_AREAS_FILE = Path(__file__).resolve().parent / "areas.toml"
UNCLASSIFIED = "unclassified"


@dataclass
class Area:
    name: str
    description: str
    fn_res: list[re.Pattern] = field(default_factory=list)
    var_res: list[re.Pattern] = field(default_factory=list)


@dataclass
class AreaConfig:
    areas: list[Area]
    ui_control_re: re.Pattern

    def names(self) -> list[str]:
        return [a.name for a in self.areas]

    def description(self, name: str) -> str:
        for a in self.areas:
            if a.name == name:
                return a.description
        return ""

    def classify_function(self, name: str) -> str | None:
        for a in self.areas:
            if any(r.search(name) for r in a.fn_res):
                return a.name
        return None

    def classify_variable(self, name: str) -> str | None:
        for a in self.areas:
            if any(r.search(name) for r in a.var_res):
                return a.name
        return None

    def is_ui_control(self, var_name: str) -> bool:
        return bool(self.ui_control_re.match(var_name))


def load_areas(path: Path | None = None) -> AreaConfig:
    raw = tomllib.loads((path or DEFAULT_AREAS_FILE).read_text(encoding="utf-8"))
    areas = [
        Area(
            name=a["name"],
            description=a.get("description", ""),
            fn_res=[re.compile(p) for p in a.get("fn_patterns", [])],
            var_res=[re.compile(p) for p in a.get("var_patterns", [])],
        )
        for a in raw.get("area", [])
    ]
    ui_pat = raw.get("ui_controls", {}).get("var_pattern", r"^(btn|lbl|chk|txt|cmb|pnl|pb)[a-z0-9_]*$")
    return AreaConfig(areas=areas, ui_control_re=re.compile(ui_pat))
