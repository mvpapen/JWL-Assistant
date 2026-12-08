"""Stage 4 mutants: deliberate bugs in the component / architecture analysis. Same tuple format as mutation_check.MUTANTS:
(group, description, file, old text, new text). Every mutant must be caught by one of the tests listed for it in
mutation_expect.json (the intended reason), not merely by any failing test."""

from __future__ import annotations

COMP = "jwl_analyzer/components.py"
ARCH = "jwl_analyzer/architecture.py"
CLI = "jwl_analyzer/arch_cli.py"
MDR = "jwl_analyzer/report/architecture_md.py"
TOML = "jwl_analyzer/components.toml"

MUTANTS4: list[tuple[str, str, str, str, str]] = [
    # ---- membership is evidence ------------------------------------------------------------------------------
    ("stage4", "membership: one boundary mention makes a function core", COMP, "if len(transport) >= 2 or spec.name_match(u.name):", "if True:"),
    ("stage4", "membership: endpoint-setting (config) counted as transport", COMP, 'kinds: tuple[str, ...] = ("transport",)', 'kinds: tuple[str, ...] = ("transport", "config")'),
    ("stage4", "membership: name-only functions promoted to support", COMP, 'self.rel[comp][u.key] = "name-only"', 'self.rel[comp][u.key] = "support"'),
    ("stage4", "membership: functions only called by the component not pulled in", COMP, "if cs and cs <= members:", "if False:"),
    ("stage4", "membership: second by-callers pass after handler assignment removed", COMP, "self._assign_main_handlers()\n        self._support_by_callers()", "self._assign_main_handlers()"),
    ("stage4", "membership: component settings not counted as evidence", COMP, "cfg = bool(self.cfg_in(spec.cfg_section, u.line, u.end)) or bool(self.hits_in(comp, u.line, u.end, (\"config\",)))", "cfg = False"),
    ("stage4", "membership: hubs count as 'inside' the component", COMP, "return sum(1 for c in self.keys if self.rel[c].get(ukey) in MEMBER_VERDICTS) > 1", "return False"),
    ("stage4", "settings: other sections' keys attributed to this component", COMP, "return [h for h in self.cfg_hits[i:j] if h[1] == section]", "return [h for h in self.cfg_hits[i:j]]"),
    # ---- variables ----------------------------------------------------------------------------------------------
    ("stage4", "variables: top-level initialisation makes main an owner", COMP, 'writers = [k for k, x in by.items() if k != "main" and (x["write"] or x["mutate"])]', 'writers = [k for k, x in by.items() if (x["write"] or x["mutate"])]'),
    ("stage4", "variables: infrastructure treated as component-owned", COMP, 'return [p for p in parts if p in self.keys] if "main" not in parts else []', "return [p for p in parts if p in self.keys]"),
    ("stage4", "variables: component state used outside not separated from private", ARCH, "                    if ext:\n                        out[\"state_used_outside\"]", "                    if False:\n                        out[\"state_used_outside\"]"),
    ("stage4", "variables: top-level initialisation lines not recorded", ARCH, 'init = [ln for ln in by.get("main", {}).get("write", [])]', "init = []"),
    # ---- top-level handlers ----------------------------------------------------------------------------------------
    ("stage4", "handlers: every handler assigned to its top component", COMP, "if (second == 0 and n >= 2) or (n >= 8 and n >= 4 * second):", "if True:"),
    ("stage4", "handlers: orchestrating handlers assigned to a component", COMP, "if len(foreign) > 3:", "if False:"),
    ("stage4", "handlers: touches-only-one rule changed to any share", COMP, "(second == 0 and n >= 2)", "(n >= 2)"),
    # ---- edges and independence ----------------------------------------------------------------------------------------
    ("stage4", "edges: infrastructure variables create dependencies", ARCH, 'if "main" in homes:\n                continue', "if False:\n                continue"),
    ("stage4", "independence: dependencies never reported", CLI, 'hard = counts["calls"] + counts["variables"] + counts["settings"]', "hard = 0"),
    ("stage4", "independence: bridge needs only XR", CLI, 'if {"xr", "zoom"} <= set(h["components"])]', 'if {"xr"} <= set(h["components"])]'),
    ("stage4", "OBS-to-XR: adjacent calls not detected", ARCH, 'elif any(abs(ln - c["line"]) <= window for ln in other_calls.get(u.key, ())):', "elif False:"),
    ("stage4", "consumers: every consumer reported as serving only the component", ARCH, '"serves_only_this_component": touched == {comp},', '"serves_only_this_component": True,'),
    # ---- timers, mixer, lifecycle, scope ---------------------------------------------------------------------------------
    ("stage4", "timers: a reused local name is shared between functions", ARCH, 'and (scoped or creator.line <= h["sbLine"] <= creator.end)  # a local name', "and True  # a local name"),
    ("stage4", "timers: operations of a reused local name not scoped", ARCH, 'and (scoped or creator.line <= mm["line"] <= creator.end)', "and True"),
    ("stage4", "mixer: OSC addresses not extracted", ARCH, 'm = OSC_ADDR_RE.search(c["text"]) or OSC_FMT_RE.search(c["text"])', "m = None"),
    ("stage4", "shutdown: timers named for the component not recognised", ARCH, 'spec.var_match(v) and re.search(r"timer|udp|socket", v)}', "False}"),
    ("stage4", "load: separate definition blocks merged", ARCH, "if not between_fns and not code:", "if True:"),
    ("stage4", "scope: duplicate definition listed once per definition", ARCH, 'if u.kind != "function" or u.name.lower() in seen_dups:', 'if u.kind != "function":'),
    ("stage4", "order: every function placed at level 0", ARCH, "level[k] = 1 + max((lv(d) for d in deps[k]), default=-1)", "level[k] = 0"),
    ("stage4", "movability: shared infrastructure not graded B", ARCH, 'elif infra or r["callees_outside"]:', "elif False:"),
    ("stage4", "interface: callers outside not listed", ARCH, 'if r["callers_outside"]:', "if False:"),
    # ---- specification -----------------------------------------------------------------------------------------------------
    ("stage4", "spec: OSC address evidence removed", TOML, "pattern = '''[\"'](?:/(?:lr|ch|bus|auxin|rtn|dca|-snap|-prefs|xinfo|xremote|meters|info|snap|config)\\b[^\"']*)[\"']'''", "pattern = 'NEVER_MATCHES_OSC'"),
    ("stage4", "spec: Zoom window evidence removed", TOML, "pattern = '''(?:PropertyCondition\\([^)]*|FindWindow\\([^)]*)[\"']Zoom Meeting[\"']|[\"']Zoom Meeting[\"']'''", "pattern = 'NEVER_MATCHES_ZOOM'"),
    ("stage4", "spec: XR mention pattern becomes case-insensitive", TOML, "mention = '(?:\\b|_)(?:Xr[A-Z]", "mention = '(?i)(?:\\b|_)(?:Xr[A-Z]"),
    # ---- CLI and report -----------------------------------------------------------------------------------------------------------
    ("stage4", "cli: existing architecture analysis overwritten", CLI, 'if (out_dir / "architecture.json").exists() and not args.overwrite:', "if False:"),
    ("stage4", "report: regression-test section renamed", MDR, 'out.append("## 8. Regression tests needed\\n")', 'out.append("## 8. Tests\\n")'),
    ("stage4", "report: Zoom-to-XR dependency missing from the diagram", MDR, "    lines.append(f'  ZOOM -.->|\"DEPENDENCY: {z_from} reads {z_vars} ({z2x[\"variables\"]} variable)\"| XR')\n", "    pass\n"),
    ("stage4", "regions: other components' lines counted in a large unit", ARCH, "per_line = a.line_evidence(u.line, u.end, (comp,))\n            if not per_line:", "per_line = a.line_evidence(u.line, u.end)\n            if not per_line:"),
    ("stage4", "report: bridging units drawn as one repeated node id", MDR, "lines.append(f'  BRIDGE[\"{label}\"]\\n  BRIDGE -.->|uses| XR\\n  BRIDGE -.->|uses| ZOOM')", "lines.append(f'  BRIDGE[\"{label}\"]\\n  BRIDGE -.->|uses| XR\\n  BRIDGE -.->|uses| ZOOM' * 2)"),
    ("stage4", "variables: original spelling not recovered", COMP, 'return self.var_names.get(key, key)', "return key"),
    ("stage4", "ui: controls found only by name, not by creation", COMP, r'(?!Timer\b)\w+|System\.Drawing\.\w+)|\[System\.Windows\.(?:Forms|Controls)\.(?!Timer\b)\w+\]::new", re.I', r'(?!Timer\b)NEVER_MATCHES|System\.Drawing\.NEVER_MATCHES)|\[System\.Windows\.(?:Forms|Controls)\.(?!Timer\b)NEVER_MATCHES\]::new", re.I'),
    ("stage4", "ui: timers counted as controls", COMP, r"System\.Windows\.(?:Forms|Controls)\.(?!Timer\b)\w+|System\.Drawing", r"System\.Windows\.(?:Forms|Controls)\.\w+|System\.Drawing"),
]
