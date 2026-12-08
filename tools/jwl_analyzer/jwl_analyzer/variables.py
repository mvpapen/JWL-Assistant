"""Shared-variable analysis for `$script:` / `$global:` state and top-level script variables."""

from __future__ import annotations

from collections import Counter, defaultdict
from dataclasses import dataclass, field

from .context import AnalysisContext


@dataclass
class VarStat:
    key: str
    scope: str
    var_area: str | None
    ui_control: bool
    accesses: int = 0
    readers: Counter = field(default_factory=Counter)  # owner idx -> count
    assigners: Counter = field(default_factory=Counter)  # full (re)assignments
    mutators: Counter = field(default_factory=Counter)  # member/index writes on the value
    first_assign: tuple[int, int] | None = None  # (line, owner idx)
    lines: list[int] = field(default_factory=list)

    @property
    def owners(self) -> set[int]:
        return set(self.readers) | set(self.assigners) | set(self.mutators)

    def categories(self, ctx: AnalysisContext) -> list[str]:
        cats = []
        owners = self.owners
        cats.append("single_owner" if len(owners) == 1 else "shared")
        areas = {ctx.area_of(o) for o in owners} - {"main", "unclassified"}
        if len(areas) >= 2:
            cats.append("cross_area")
        if len(self.assigners) >= 2:
            cats.append("multi_assigner")
        if self.first_assign is not None:
            init_owner = self.first_assign[1]
            others = (set(self.assigners) | set(self.mutators)) - {init_owner}
            if others:
                cats.append("initialized_then_modified_elsewhere")
        if not self.assigners and not self.mutators:
            cats.append("never_assigned")
        if not self.readers and not self.mutators and self.assigners:
            cats.append("never_read")
        return cats

    def to_dict(self, ctx: AnalysisContext) -> dict:
        names = lambda c: sorted(ctx.owner(i) for i in c)  # noqa: E731
        return {
            "variable": self.key,
            "scope": self.scope,
            "var_area": self.var_area,
            "ui_control": self.ui_control,
            "accesses": self.accesses,
            "owners": names(self.owners),
            "owner_areas": sorted({ctx.area_of(o) for o in self.owners}),
            "assigned_in": names(self.assigners),
            "mutated_in": names(self.mutators),
            "read_in": names(self.readers),
            "first_assignment_line": self.first_assign[0] if self.first_assign else None,
            "categories": self.categories(ctx),
        }


def compute_var_stats(ctx: AnalysisContext) -> dict[str, VarStat]:
    stats: dict[str, VarStat] = {}
    for r in ctx.var_rows:
        key = r["key"]
        st = stats.get(key)
        if st is None:
            scope = "global" if r["scope"] == "global" else ("script" if r["scope"] == "script" else "top-level")
            st = stats[key] = VarStat(
                key=key,
                scope=scope,
                var_area=ctx.areas.classify_variable(r["name"]),
                ui_control=ctx.areas.is_ui_control(r["name"]),
            )
        st.accesses += 1
        owner = r["fn"]
        kind = r["kind"]
        if kind == "read":
            st.readers[owner] += 1
        elif kind == "mutate":
            st.mutators[owner] += 1
        else:  # write / readwrite
            st.assigners[owner] += 1
            if kind == "readwrite":
                st.readers[owner] += 1
            if kind == "write" and (st.first_assign is None or r["line"] < st.first_assign[0]):
                st.first_assign = (r["line"], owner)
    return stats


def summarize_vars(ctx: AnalysisContext, stats: dict[str, VarStat]) -> dict:
    cat_counts: Counter = Counter()
    by_cat: dict[str, list[VarStat]] = defaultdict(list)
    for st in stats.values():
        for c in st.categories(ctx):
            cat_counts[c] += 1
            by_cat[c].append(st)
    return {
        "total": len(stats),
        "category_counts": dict(cat_counts),
        "by_category": by_cat,
    }
