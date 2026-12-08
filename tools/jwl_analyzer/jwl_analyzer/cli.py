"""Command-line interface. The analyzer never modifies the target script."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

from . import __version__
from .analysis import analyze, to_json
from .areas import load_areas
from .context import AnalysisContext
from .extract import DEFAULT_CACHE, ExtractError, find_pwsh, find_windows_powershell, run_extractor
from .model import SEVERITY_ORDER, severity_at_least
from .refactor import members_from_spec, module_report
from .report.markdown import render_module_report, render_report
from .rules import load_all
from .safety import ReadOnlyGuard, SafetyError, read_source_text, validate_output_dir

PACKAGE_ROOT = Path(__file__).resolve().parent.parent


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="jwl-analyzer",
        description="Read-only static analyzer for the JWL Assistant PowerShell script. Never modifies the target.",
    )
    p.add_argument("target", type=Path, help="Path to the .ps1 file to analyze")
    p.add_argument("--out", type=Path, help="Report directory (default: tools/jwl_analyzer/reports/<file name>)")
    p.add_argument("--rules", help="Comma-separated rule ids to run (default: all), e.g. JWL001,JWL004")
    p.add_argument("--min-severity", choices=list(SEVERITY_ORDER), default="info", help="Hide findings below this severity")
    p.add_argument("--compat51", action="store_true", help="Also parse the file with Windows PowerShell 5.1 and report parse errors")
    p.add_argument(
        "--module",
        action="append",
        default=[],
        metavar="AREA_OR_GLOBS",
        help="Write a refactoring-safety report for an area name or comma-separated function globs (repeatable)",
    )
    p.add_argument("--areas", type=Path, help="Alternative areas.toml")
    p.add_argument("--pwsh", help="Path to pwsh (PowerShell 7+) used as the primary parser")
    p.add_argument("--no-cache", action="store_true", help="Ignore and do not write the extractor cache")
    p.add_argument("--fail-on", choices=list(SEVERITY_ORDER), help="Exit with status 1 if any finding is at or above this severity")
    p.add_argument("--overwrite", action="store_true", help="Allow writing into a report directory that already contains an analysis (refused by default so earlier reports are preserved)")
    p.add_argument("--strict", action="store_true", help="Exit with status 3 when the script has parse errors (the analysis is then partial)")
    p.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    return p


def _slug(text: str) -> str:
    return re.sub(r"[^\w.-]+", "_", text).strip("_") or "module"


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    target: Path = args.target.resolve()
    if not target.is_file():
        print(f"error: target not found: {target}", file=sys.stderr)
        return 2

    try:
        out_dir = validate_output_dir(target, args.out or PACKAGE_ROOT / "reports" / _slug(target.stem))
    except SafetyError as e:
        print(f"error: {e}", file=sys.stderr)
        return 2
    if (out_dir / "analysis.json").exists() and not args.overwrite:
        print(
            f"error: {out_dir} already contains an analysis. Choose another --out, or pass --overwrite to replace it "
            "(earlier reports are preserved by default).",
            file=sys.stderr,
        )
        return 2

    pwsh = find_pwsh(args.pwsh)
    if not pwsh:
        print("error: PowerShell 7+ (pwsh) is required as the primary parser; install it or pass --pwsh.", file=sys.stderr)
        return 2

    cache = None if args.no_cache else DEFAULT_CACHE
    try:
        with ReadOnlyGuard(target) as guard:
            data = run_extractor(target, pwsh, cache_dir=cache)
            if int(str(data.get("psVersion", "0")).split(".")[0]) < 7:
                print("error: the primary parser must be PowerShell 7 or newer.", file=sys.stderr)
                return 2

            compat = None
            compat_status = "not run (use --compat51)"
            if args.compat51:
                ps51 = find_windows_powershell()
                if ps51 is None:
                    compat_status = "skipped: powershell.exe not found"
                else:
                    compat = run_extractor(target, ps51, parse_only=True, cache_dir=cache)
                    compat_status = f"{len(compat['parseErrors'])} parse error(s) under Windows PowerShell {compat['psVersion']}"

            ctx = AnalysisContext(
                data,
                read_source_text(target),
                load_areas(args.areas),
                compat51=compat,
                source_sha256=guard.sha256_before,
            )
            selected = {r.strip().upper() for r in args.rules.split(",")} if args.rules else None
            if selected:
                unknown = selected - set(load_all())
                if unknown:
                    print(f"error: unknown rule id(s): {', '.join(sorted(unknown))}. Known: {', '.join(sorted(load_all()))}", file=sys.stderr)
                    return 2
            result = analyze(
                ctx,
                selected_rules=selected,
                min_severity=args.min_severity,
                meta={
                    "file": str(target),
                    "sha256": guard.sha256_before,
                    "compat51_status": compat_status,
                },
            )
            module_reports = []
            for spec in args.module:
                name, members = members_from_spec(ctx, spec)
                if not members:
                    print(f"warning: --module {spec!r} matched no functions", file=sys.stderr)
                    continue
                label = name if name != "custom" else _slug(spec)
                module_reports.append((label, module_report(ctx, result.var_stats, result.graph, label, members)))

            guard.verify()
            result.meta["read_only_check"] = "passed (target SHA-256 unchanged after analysis)"
    except (ExtractError, SafetyError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 2

    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "report.md").write_text(render_report(result), encoding="utf-8")
    payload = to_json(result)
    (out_dir / "analysis.json").write_text(json.dumps(payload, indent=1), encoding="utf-8")
    (out_dir / "findings.json").write_text(json.dumps(payload["findings"], indent=1), encoding="utf-8")
    for label, rep in module_reports:
        (out_dir / f"refactor-{_slug(label)}.md").write_text(render_module_report(rep), encoding="utf-8")
        (out_dir / f"refactor-{_slug(label)}.json").write_text(json.dumps(rep, indent=1), encoding="utf-8")

    s = payload["summary"]
    print(f"Analyzed {target.name}: {s['functions']} functions, {s['findings']} findings, {s['parse_errors']} parse errors")
    print(f"Reports written to {out_dir}")
    if s["parse_errors"]:
        print(
            f"warning: {s['parse_errors']} parse error(s); the analysis is incomplete (first at line {ctx.parse_errors[0]['line']}).",
            file=sys.stderr,
        )
        if args.strict:
            return 3
    if args.fail_on and any(severity_at_least(f.severity, args.fail_on) for f in result.findings):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
