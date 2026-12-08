"""Compare two analyzer runs (analysis.json from each) and list every changed finding.

    python -m jwl_analyzer.compare reports/baseline_v0.1.0 reports/stage1_v0.2.0 [--out file.md]
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

SEV_ORDER = {"info": 0, "low": 1, "medium": 2, "high": 3}


def load(dir_: Path) -> dict:
    return json.loads((dir_ / "analysis.json").read_text(encoding="utf-8"))


def _key(f: dict) -> tuple:
    return (f["rule"], f["line"], f["function"])


def _keyed(findings: list[dict]) -> dict[tuple, dict]:
    """Findings keyed by (rule, line, function, n): several findings can share a line (one-line try/catch chains)."""
    seen: dict[tuple, int] = defaultdict(int)
    out: dict[tuple, dict] = {}
    for f in findings:
        k = _key(f)
        out[(*k, seen[k])] = f
        seen[k] += 1
    return out


def compare(old: dict, new: dict) -> str:
    out: list[str] = []
    add = out.append
    add("# Analyzer comparison\n")
    add(f"Old analyzer {old['meta'].get('analyzer_version')} -> new {new['meta'].get('analyzer_version')}\n")

    # ---- findings by rule / severity ----------------------------------------------------
    def table(d: dict) -> dict[str, Counter]:
        t: dict[str, Counter] = defaultdict(Counter)
        for f in d["findings"]:
            t[f["rule"]][f["severity"]] += 1
        return t

    ot, nt = table(old), table(new)
    add("## Findings by rule and severity (old -> new)\n")
    add("| Rule | high | medium | low | info | total |")
    add("| --- | --- | --- | --- | --- | --- |")
    for rule in sorted(set(ot) | set(nt)):
        cells = [f"{ot[rule].get(s, 0)} -> {nt[rule].get(s, 0)}" for s in ("high", "medium", "low", "info")]
        add(f"| {rule} | " + " | ".join(cells) + f" | {sum(ot[rule].values())} -> {sum(nt[rule].values())} |")
    add(f"\nTotal findings: {len(old['findings'])} -> {len(new['findings'])}\n")

    # ---- silent-failure categories (JWL001 + JWL002) ---------------------------------------
    def cats(d: dict) -> dict[str, Counter]:
        t: dict[str, Counter] = defaultdict(Counter)
        for f in d["findings"]:
            if f["rule"] in ("JWL001", "JWL002"):
                t[f["category"] or "-"][f["severity"]] += 1
        return t

    oc, nc = cats(old), cats(new)
    add("## Silent-failure findings by category (JWL001 + JWL002)\n")
    add("| Category | old (high/med/low/info) | new (high/med/low/info) |")
    add("| --- | --- | --- |")
    for cat in sorted(set(oc) | set(nc), key=lambda c: -(sum(nc[c].values()) + sum(oc[c].values()))):
        fmt = lambda c: "/".join(str(c.get(s, 0)) for s in ("high", "medium", "low", "info")) if c else "-"  # noqa: E731
        add(f"| {cat} | {fmt(oc.get(cat))} | {fmt(nc.get(cat))} |")
    add("")

    # ---- per-finding diff ---------------------------------------------------------------
    om = _keyed(old["findings"])
    nm = _keyed(new["findings"])
    removed = [om[k] for k in om if k not in nm]
    added = [nm[k] for k in nm if k not in om]
    changed = [(om[k], nm[k]) for k in om if k in nm and om[k]["severity"] != nm[k]["severity"]]
    add("## Per-finding changes\n")
    add(f"- Unchanged: {len(om) - len(removed) - len(changed)}")
    add(f"- Severity changed: {len(changed)}")
    add(f"- Removed (no longer reported): {len(removed)}")
    add(f"- Added: {len(added)}\n")

    def group(rows: list, label_fn) -> dict:
        g: dict[str, list] = defaultdict(list)
        for r in rows:
            g[label_fn(r)].append(r)
        return g

    if changed:
        add("### Severity changed (by rule and direction)\n")
        by = Counter((o["rule"], f"{o['severity']} -> {n['severity']}") for o, n in changed)
        for (rule, move), n in sorted(by.items()):
            add(f"- {rule}: {move} x{n}")
        add("")
        add("Detail for rules with few changes:\n")
        per_rule = Counter(o["rule"] for o, _ in changed)
        for o, n in changed:
            if per_rule[o["rule"]] <= 12:
                add(f"- {o['rule']} L{o['line']} `{o['function']}`: {o['severity']} -> {n['severity']} | {n['message']}")
        add("")
    if removed:
        add("### Removed\n")
        by = Counter(r["rule"] for r in removed)
        add(", ".join(f"{k} x{v}" for k, v in sorted(by.items())) + "\n")
        for r in removed:
            if by[r["rule"]] <= 12:
                add(f"- {r['rule']} L{r['line']} `{r['function']}` ({r['severity']}): {r['message']}")
        add("")
    if added:
        add("### Added\n")
        by = Counter(r["rule"] for r in added)
        add(", ".join(f"{k} x{v}" for k, v in sorted(by.items())) + "\n")
        for r in added:
            if by[r["rule"]] <= 12:
                add(f"- {r['rule']} L{r['line']} `{r['function']}` ({r['severity']}): {r['message']}")
        add("")

    # ---- areas --------------------------------------------------------------------------
    oa = {(f["name"], f["line"]): f["area"] for f in old["functions"]}
    na = {(f["name"], f["line"]): f["area"] for f in new["functions"]}
    moved = [(k, oa[k], na[k]) for k in oa if k in na and oa[k] != na[k]]
    add(f"## Functions whose area changed: {len(moved)}\n")
    for (name, line), a, b in moved:
        add(f"- `{name}` (L{line}): {a} -> {b}")
    add("")

    # ---- performance / startup ----------------------------------------------------------
    op, np_ = old["performance"], new["performance"]
    add("## Startup / performance summary\n")
    add(f"- Startup-path functions: {op['startup_path_functions']} -> {np_.get('startup_path_functions_definite')} definite / {np_['startup_path_functions']} possible")
    add(f"- Startup literal sleep ms: {op['startup_literal_sleep_ms']:g} -> {np_['startup_literal_sleep_ms']:g}")
    add(f"- Reported startup compiles: {len(op['startup_runtime_compiles'])} (old) -> {len(np_['startup_runtime_compiles'])} unconditional top-level (new)")
    old_lines = sorted(c["line"] for c in op["startup_runtime_compiles"])
    new_tiers = np_.get("compiles_by_tier", {})
    add(f"- Old reported lines: {old_lines}")
    for tier, items in new_tiers.items():
        add(f"- New tier `{tier}` ({len(items)}): {sorted(i['line'] for i in items)}")
    add("")

    # ---- shared model facts -------------------------------------------------------------
    os_, ns = old["summary"], new["summary"]
    add("## Model\n")
    for k in ("functions", "handlers", "runspace_blocks", "runspace_local_functions", "runspace_variable_refs_excluded"):
        add(f"- {k}: {os_.get(k, 'n/a')} -> {ns.get(k, 'n/a')}")
    add(f"- Dead-function candidates: {len(old['dead_function_candidates'])} -> {len(new['dead_function_candidates'])}")
    add(f"- Variable categories: {old['variable_category_counts']} -> {new['variable_category_counts']}")
    add(f"- Call cycles: {len(old['call_cycles'])} -> {len(new['call_cycles'])}")
    if new.get("runspace_unresolved_calls"):
        add("\n### Calls inside runspace scriptblocks to session functions that are not defined there\n")
        add("Not dependencies of the host function. They may be real runtime errors or functions injected by string scripts; review.\n")
        for r in new["runspace_unresolved_calls"][:20]:
            add(f"- `{r['host_function']}` -> `{r['callee']}` x{r['calls']}")
    if new.get("unresolved_runspace_scripts"):
        add("\n### AddScript arguments that could not be traced to a scriptblock (not analyzed)\n")
        for r in new["unresolved_runspace_scripts"]:
            add(f"- L{r['line']} in `{r['host_function']}`: `{r['argument']}`")
    add("")
    return "\n".join(out)


def module_compare(old_dir: Path, new_dir: Path, name: str) -> str:
    o = old_dir / f"refactor-{name}.json"
    n = new_dir / f"refactor-{name}.json"
    if not (o.exists() and n.exists()):
        return ""
    a = json.loads(o.read_text(encoding="utf-8"))
    b = json.loads(n.read_text(encoding="utf-8"))
    rows = [f"## Module `{name}`\n", "| Metric | old | new |", "| --- | --- | --- |"]
    for label, key in (
        ("functions", "function_count"),
        ("lines", "loc"),
        ("boundary items", "boundary_items"),
        ("difficulty", "difficulty"),
    ):
        rows.append(f"| {label} | {a[key]} | {b[key]} |")
    for label, key in (
        ("inbound callers", "inbound_calls"),
        ("outbound deps", "outbound_calls"),
        ("shared variables", "shared_variables"),
        ("private variables", "private_variables"),
        ("event handlers", "event_handlers"),
    ):
        rows.append(f"| {label} | {len(a[key])} | {len(b[key])} |")
    fa = {(f["name"], f["line"]) for f in a["functions"]}
    fb = {(f["name"], f["line"]) for f in b["functions"]}
    rows.append("")
    rows.append("Members removed: " + (", ".join(sorted(n for n, _ in fa - fb)) or "none"))
    rows.append("Members added: " + (", ".join(sorted(n for n, _ in fb - fa)) or "none"))
    va = {v["variable"] for v in a["shared_variables"]}
    vb = {v["variable"] for v in b["shared_variables"]}
    rows.append("Shared variables dropped: " + (", ".join(sorted(va - vb)) or "none"))
    rows.append("Shared variables added: " + (", ".join(sorted(vb - va)) or "none"))
    ia = {(c["caller"], c["callee"]) for c in a["inbound_calls"]}
    ib = {(c["caller"], c["callee"]) for c in b["inbound_calls"]}
    rows.append("Inbound callers dropped: " + (", ".join(f"{x}->{y}" for x, y in sorted(ia - ib)) or "none"))
    rows.append("")
    return "\n".join(rows)


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="jwl_analyzer.compare")
    p.add_argument("old", type=Path)
    p.add_argument("new", type=Path)
    p.add_argument("--out", type=Path)
    p.add_argument("--modules", nargs="*", default=["xr_mixer", "camera_af", "obs"])
    args = p.parse_args(argv)
    text = compare(load(args.old), load(args.new))
    for m in args.modules:
        text += "\n" + module_compare(args.old, args.new, m)
    if args.out:
        args.out.write_text(text, encoding="utf-8")
    else:
        sys.stdout.reconfigure(encoding="utf-8")
        print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
