"""Command-line entry point and assembly of the complete architecture model (Stage 4). Read-only."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from . import __version__
from .analysis import analyze
from .architecture import Analyses, cap
from .areas import load_areas
from .cli import PACKAGE_ROOT
from .components import MEMBER_VERDICTS, Architecture, load_specs
from .context import AnalysisContext
from .extract import DEFAULT_CACHE, ExtractError, find_pwsh, run_extractor
from .safety import ReadOnlyGuard, SafetyError, read_source_text, validate_output_dir

TARGETS = ("xr", "zoom")  # the components that are to be restructured
CONTEXT = ("obs",)  # components that stay in the main application but are related


def build(arch: Architecture, targets: tuple[str, ...] = TARGETS, context: tuple[str, ...] = CONTEXT) -> dict:
    an = Analyses(arch)
    a = arch
    comps: dict[str, dict] = {}
    timers = an.timers()
    for comp in (*targets, *context):
        fn_rows = an.functions(comp)
        variables = an.variables(comp)
        verdicts = Counter(v for k, v in a.rel[comp].items() if a.units[k].kind == "function" and not a.units[k].nested)
        main_h = [
            {"handler": u.name, "line": u.line, "end": u.end, "why": a.why[comp][u.key][0]}
            for u in sorted(a.members(comp), key=lambda u: u.line)
            if u.kind == "main-handler"
        ]
        entry = {
            "label": a.specs[comp].label,
            "function_verdicts": dict(verdicts),
            "member_functions": len(fn_rows),
            "member_lines": sum(r["loc"] for r in fn_rows),
            "functions": fn_rows,
            "name_only": an.name_only(comp),
            "incidental": an.incidental(comp),
            "members_not_named_for_component": an.foreign_core(comp),
            "top_level_handlers_in_main": main_h,
            "variables": variables,
            "ui_controls": an.ui_controls(comp, variables),
            "timers": [t for t in timers if comp in t["components"]],
            "runspaces": an.runspaces(comp),
            "handlers": an.handlers(comp),
            "settings": an.settings(comp),
            "code_inside_large_units": an.large_unit_regions(comp),
        }
        if comp in targets:
            entry |= {
                "top_level_touchpoints": an.top_level_touchpoints(comp),
                "load": an.load_blocks(comp),
                "shutdown": an.shutdown(comp),
                "scope_risks": an.scope_risks(comp),
                "movability": an.movability(comp, fn_rows),
                "extraction_order": an.extraction_order(comp),
                "shared_utilities": an.shared_utilities(comp),
                "interface": an.interface(comp, fn_rows),
                "consumers_outside": an.touchers(comp),
            }
        comps[comp] = entry
    edges = an.edges()
    hubs = []
    for u in sorted(a.units.values(), key=lambda u: u.line):
        if u.kind == "main" or u.nested:
            continue
        touched = an.range_components(u.line, u.end) & set(a.keys)
        if len(touched & set(targets + context)) >= 2 and not (u.kind == "function" and any(a.rel[c].get(u.key) in MEMBER_VERDICTS for c in a.keys)):
            hubs.append(
                {
                    "unit": u.name,
                    "kind": u.kind,
                    "line": u.line,
                    "end": u.end,
                    "components": sorted(touched & set(targets + context)),
                    "regions": an.regions(u.line, u.end, tuple(targets + context))[:16],
                }
            )
    model = {
        "components": comps,
        "mixer_boundary": an.mixer_boundary(),
        "obs_driving_xr": an.obs_driving_calls("xr", "obs"),
        "edges": edges,
        "cross_settings": an.cross_settings(),
        "timers": timers,
        "coupling_hubs": hubs,
    }
    model["independence"] = independence(model, targets)
    model["_source_lines"] = {str(d["line"]): an.lines_text(d["line"], 100) for d in model["obs_driving_xr"]}
    return model


def independence(model: dict, targets: tuple[str, ...]) -> dict:
    """Is each pair of components independent in the current code? Calls, owned variables and settings count as dependencies;
    textual mentions are listed but do not."""
    edges = model["edges"]
    out = {}
    for a_, b_ in (("zoom", "obs"), ("obs", "zoom"), ("zoom", "xr"), ("xr", "zoom"), ("xr", "obs"), ("obs", "xr")):
        e = edges.get(f"{a_}->{b_}")
        counts = e["counts"] if e else {"calls": 0, "variables": 0, "settings": 0, "mentions": 0}
        hard = counts["calls"] + counts["variables"] + counts["settings"]
        out[f"{a_}->{b_}"] = {
            "means": f"{a_} code uses something of {b_}",
            "calls": counts["calls"],
            "variables": counts["variables"],
            "settings": counts["settings"],
            "mentions": counts["mentions"],
            "direct_dependency": hard > 0,
            "evidence": ({k: e[k]["items"][:6] for k in ("calls", "variables", "settings")} if e else {}),
        }
    bridges = [h for h in model["coupling_hubs"] if {"xr", "zoom"} <= set(h["components"])]
    out["units_that_bridge_xr_and_zoom"] = [{"unit": h["unit"], "line": h["line"]} for h in bridges]
    return out


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="jwl_analyzer.arch", description="Read-only architecture analysis (XR / Zoom / OBS / main). Never modifies the target.")
    p.add_argument("target", type=Path)
    p.add_argument("--out", type=Path, required=True, help="Output directory (must be new or empty unless --overwrite)")
    p.add_argument("--overwrite", action="store_true")
    p.add_argument("--no-cache", action="store_true")
    p.add_argument("--components", type=Path, help="Alternative components.toml")
    args = p.parse_args(argv)
    target = args.target.resolve()
    if not target.is_file():
        print(f"error: target not found: {target}", file=sys.stderr)
        return 2
    try:
        out_dir = validate_output_dir(target, args.out)
    except SafetyError as e:
        print(f"error: {e}", file=sys.stderr)
        return 2
    if (out_dir / "architecture.json").exists() and not args.overwrite:
        print(f"error: {out_dir} already contains an architecture analysis; choose another --out or pass --overwrite", file=sys.stderr)
        return 2
    pwsh = find_pwsh()
    if not pwsh:
        print("error: PowerShell 7+ (pwsh) is required.", file=sys.stderr)
        return 2
    try:
        with ReadOnlyGuard(target) as guard:
            data = run_extractor(target, pwsh, cache_dir=None if args.no_cache else DEFAULT_CACHE)
            ctx = AnalysisContext(data, read_source_text(target), load_areas(), source_sha256=guard.sha256_before)
            arch = Architecture(ctx, load_specs(args.components))
            model = build(arch)
            result = analyze(ctx)
            guard.verify()
    except (ExtractError, SafetyError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 2
    model["meta"] = {
        "analyzer_version": __version__,
        "file": str(target),
        "sha256": guard.sha256_before,
        "lines": len(ctx.lines),
        "functions": len(ctx.functions),
        "parse_errors": len(ctx.parse_errors),
        "read_only_check": "passed (target SHA-256 unchanged after analysis)",
    }
    from .report.architecture_md import render_all

    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "architecture.json").write_text(json.dumps(model, indent=1, default=lambda o: sorted(o) if isinstance(o, (set, frozenset)) else str(o)), encoding="utf-8")
    for name, text in render_all(model, ctx).items():
        (out_dir / name).write_text(text, encoding="utf-8")
    print(f"Architecture analysis of {target.name}: {len(ctx.functions)} functions -> {out_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
