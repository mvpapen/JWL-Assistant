"""Markdown rendering of the architecture model (Stage 4): full report, per-component plans and the dependency diagram."""

from __future__ import annotations

from collections import Counter
import re

LABELS = {"xr": "XR mixer", "zoom": "Zoom", "obs": "OBS", "main": "Main application"}
GENERIC_AREAS = ("core_util", "ui_helpers")


def md(headers: list[str], rows: list[list]) -> str:
    if not rows:
        return "_none_\n"
    esc = lambda v: str(v).replace("|", "\\|").replace("\n", " ")  # noqa: E731
    out = ["| " + " | ".join(headers) + " |", "| " + " | ".join("---" for _ in headers) + " |"]
    out += ["| " + " | ".join(esc(c) for c in r) + " |" for r in rows]
    return "\n".join(out) + "\n"


def code(items, n: int = 6) -> str:
    items = list(items)
    s = ", ".join(f"`{i}`" for i in items[:n])
    return s + (f" (+{len(items) - n})" if len(items) > n else "")


def edge(model: dict, a: str, b: str) -> dict:
    e = model["edges"].get(f"{a}->{b}")
    return e["counts"] if e else {"calls": 0, "variables": 0, "settings": 0, "mentions": 0}


# ----------------------------------------------------------------------------------------------------
# diagram
# ----------------------------------------------------------------------------------------------------
def diagram(model: dict) -> str:
    c = model["components"]
    ind = model["independence"]
    xr, zm, ob = c["xr"], c["zoom"], c["obs"]
    m2x, x2m = edge(model, "main", "xr"), edge(model, "xr", "main")
    m2z, z2m = edge(model, "main", "zoom"), edge(model, "zoom", "main")
    o2x = ind["obs->xr"]
    x2o = ind["xr->obs"]
    z2x = ind["zoom->xr"]
    bridges = ind["units_that_bridge_xr_and_zoom"]
    x_tr = model["mixer_boundary"]
    lines = ["# Dependency diagram (current code, v7.1.0)\n"]
    lines.append("Arrows point from the code that **uses** to the code that is **used**. Counts come from the analysis, not from names.\n")
    lines.append("```mermaid\nflowchart LR")
    lines.append('  subgraph EXT[External]\n    MIX[(Behringer XR mixer)]\n    OBSAPP[(OBS Studio)]\n    ZOOMAPP[(Zoom application)]\n  end')
    lines.append(f'  subgraph APP[JWL Assistant script]\n    MAIN["Main application<br/>JW Library, main UI, shared config, app management"]\n    OBS["OBS ({ob["member_functions"]} functions) - stays in main"]\n    XR["XR mixer ({xr["member_functions"]} functions)"]\n    ZOOM["Zoom ({zm["member_functions"]} functions)"]\n  end')
    lines.append(f'  XR -->|"UDP/OSC to MixerIP:OscPort ({len(x_tr["transport_units"])} functions touch the socket)"| MIX')
    lines.append('  OBS -->|"WebSocket requests"| OBSAPP')
    lines.append('  ZOOM -->|"UI Automation + process/window of Zoom"| ZOOMAPP')
    drive = model["obs_driving_xr"]
    exact = [d for d in drive if d["kind"] == "exact"]
    adj_snap = sum(1 for d in drive if d["kind"] == "adjacent" and d["calls"] == "Restore-XrSnapshot")
    pushed = ", ".join(sorted({d["calls"] for d in exact})) or "XR functions"
    read_state = ", ".join(sorted({e["variable"] for e in o2x["evidence"].get("variables", [])})) or "no XR state"
    lines.append(f'  OBS -->|"PUSH: {len(exact)} direct calls to {pushed} (+{adj_snap} next to OBS calls in main handlers); reads {read_state}"| XR')
    polled = ", ".join(sorted({e["variable"] for e in x2o["evidence"].get("variables", [])} | {e["key"] for e in x2o["evidence"].get("settings", [])})) or "nothing"
    lines.append(f'  XR -.->|"POLL: reads {polled} ({x2o["variables"]} variable, {x2o["settings"]} setting)"| OBS')
    z_from = ", ".join(sorted({e["from"].split("@")[0] for e in z2x["evidence"].get("variables", [])})) or "no function"
    z_vars = ", ".join(sorted({e["variable"] for e in z2x["evidence"].get("variables", [])})) or "no variable"
    lines.append(f'  ZOOM -.->|"DEPENDENCY: {z_from} reads {z_vars} ({z2x["variables"]} variable)"| XR')
    bridges = ind["units_that_bridge_xr_and_zoom"]
    plumbing = re.compile(r"(Save|Import)-Settings|Show-SettingsDialog|FormClosing|Add_Shown")
    if bridges:
        feature = [b for b in bridges if not plumbing.search(b["unit"])]
        plumb = [b for b in bridges if plumbing.search(b["unit"])]
        label = "Units in main that use BOTH XR and Zoom<br/>" + "<br/>".join(f'{b["unit"].split("@")[0]} (L{b["line"]})' for b in feature)
        if plumb:
            label += "<br/>plus plumbing: " + ", ".join(b["unit"].split("@")[0] for b in plumb)
        label = label.replace('"', "'")
        lines.append(f'  BRIDGE["{label}"]\n  BRIDGE -.->|uses| XR\n  BRIDGE -.->|uses| ZOOM')
    lines.append(f'  MAIN -->|"{m2x["calls"]} calls, {m2x["settings"]} setting reads"| XR')
    lines.append(f'  XR -->|"{x2m["calls"]} calls to shared utilities"| MAIN')
    lines.append(f'  MAIN -->|"{m2z["calls"]} calls, {m2z["settings"]} setting reads"| ZOOM')
    lines.append(f'  ZOOM -->|"{z2m["calls"]} calls to shared utilities"| MAIN')
    lines.append("```\n")
    lines.append("Solid = direct call or protocol. Dotted = shared state or polling (no call). `PUSH` means OBS code drives XR; `POLL` means XR code reads OBS state on a timer.\n")
    lines.append("## Same picture as text\n")
    lines.append("```")
    lines.append("  [XR mixer hardware] <==UDP/OSC== XR ----(reads OBS state on a timer: POLL)----> OBS ==WebSocket==> [OBS Studio]")
    lines.append("                                    ^  ^                                              |")
    lines.append("                                    |  +--(OBS-side code calls XR functions, reads XR state: PUSH)")
    lines.append("                                    |")
    lines.append("            Zoom reads XR state (DEPENDENCY)")
    lines.append("                                    |")
    lines.append("  [Zoom application] <==UIA/process== Zoom")
    lines.append("")
    lines.append("  Main application: calls into XR, OBS and Zoom; XR/Zoom/OBS call back only shared utilities (Log, Save-Settings, ...)")
    for b in bridges:
        lines.append(f"  Bridge in main: {b['unit']} (L{b['line']}) uses both XR and Zoom")
    lines.append("```\n")
    rows = []
    for k in ("main->xr", "xr->main", "main->zoom", "zoom->main", "obs->xr", "xr->obs", "zoom->xr", "xr->zoom", "zoom->obs", "obs->zoom", "main->obs", "obs->main"):
        a_, b_ = k.split("->")
        cn = edge(model, a_, b_)
        rows.append([f"{LABELS[a_]} → {LABELS[b_]}", cn["calls"], cn["variables"], cn["settings"], cn["mentions"]])
    lines.append("## Edge counts\n")
    lines.append("Variables exclude shared infrastructure (form, configuration, theme, status bar). Mentions are textual only (not dependencies).\n")
    lines.append(md(["Direction", "Calls", "Owned variables", "Settings keys", "Mentions (text)"], rows))
    return "\n".join(lines)


# ----------------------------------------------------------------------------------------------------
# component sections
# ----------------------------------------------------------------------------------------------------
def functions_table(c: dict) -> str:
    rows = []
    for r in c["functions"]:
        rows.append(
            [
                f"`{r['name']}`",
                r["line"],
                r["loc"],
                r["verdict"],
                r["area_by_name"] + ("" if r["name_matches"] else " *"),
                code([x["unit"] for x in r["callers_outside"]], 3) or "-",
                code([x["unit"] for x in r["callees_outside"]], 3) or "-",
            ]
        )
    return md(["Function", "Line", "Lines", "Verdict", "Area by name", "Called from outside", "Calls outside"], rows) + "\n`*` = the name does not suggest this component; the evidence does.\n"


def variables_section(c: dict) -> str:
    v = c["variables"]
    out = []
    titles = {
        "private": "Private to the component (move with it; initialised at top level where noted)",
        "state_used_outside": "Component state that other code also uses (needs a stable interface)",
        "shared_with_components": "Written by this component and another component (a coupling)",
        "foreign_state": "Another component's state used here",
        "named_but_written_by_main_app": "Named for the component but written by main-application code",
        "infrastructure": "Main-application state the component consumes (stays in main)",
        "named_but_outside": "Named for the component but none of its code uses them (settings UI, top-level code)",
    }
    for key, title in titles.items():
        rows = v[key]
        out.append(f"### {title}: {len(rows)}\n")
        if not rows:
            out.append("_none_\n")
            continue
        if key == "private":
            out.append(", ".join(f"`{r['variable']}`" + (" (UI)" if r["ui_control"] else "") + (f" init L{r['initialised_at_top_level'][0]}" if r.get("initialised_at_top_level") else "") for r in rows[:80]) + (f" ... (+{len(rows) - 80})" if len(rows) > 80 else "") + "\n")
        elif key == "infrastructure":
            by_area: dict[str, list] = {}
            for r in rows:
                by_area.setdefault(r["area_by_name"], []).append(r["variable"])
            out.append(md(["Area by variable name", "Variables"], [[a_, code(vs, 12)] for a_, vs in sorted(by_area.items())]))
        else:
            out.append(
                md(
                    ["Variable", "Direction", "Other users"],
                    [[f"`{r['variable']}`" + (" (UI)" if r["ui_control"] else ""), r.get("direction", ""), code([f"{o['unit']} [{o['component']}]" for o in r.get("outside", [])], 4) or "-"] for r in rows[:60]],
                )
            )
    return "\n".join(out)


def handlers_section(c: dict) -> str:
    h = c["handlers"]
    inside, elsewhere = h["registered_inside_component"], h["registered_elsewhere_touching_component"]
    out = [f"### Handlers registered inside the component's functions: {len(inside)}\n"]
    ev = Counter(x["event"] for x in inside)
    out.append(", ".join(f"{k} x{n}" for k, n in ev.most_common()) + "\n")
    out.append(f"### Handlers registered elsewhere that act on the component: {len(elsewhere)}\n")
    out.append(md(["Control", "Event", "Line", "Registered in", "Touches", "Only this component"], [[f"`{x['control']}`", x["event"], x["line"], f"`{x['host']}`", ", ".join(x["components_touched"]), "yes" if x["exclusive"] else "no"] for x in elsewhere]))
    return "\n".join(out)


def timers_section(c: dict, comp: str | None = None) -> str:
    def row(t: dict) -> list:
        ops = ", ".join(sorted({f"{o['op']}@{o['unit']}" for o in t["start_stop_dispose"]}))[:110]
        return [f"`{t['variable']}`", t["scope"], t["line"], f"`{t['created_in']}`", t["interval"] or "?", ", ".join(t["components"]), ops or "-"]

    head = ["Timer", "Scope", "Created L", "Created in", "Interval", "Components acted on", "Start/Stop/Dispose"]
    if comp is None:
        return md(head, [row(t) for t in c["timers"]])
    owned = [t for t in c["timers"] if comp in t["created_by_component"] or t["components"] == [comp]]
    other = [t for t in c["timers"] if t not in owned]
    out = [f"Timers that belong to the component ({len(owned)}):\n", md(head, [row(t) for t in owned])]
    out.append(f"\nTimers owned elsewhere whose handler also acts on the component ({len(other)}): they stay in main and keep calling its interface.\n")
    out.append(md(head, [row(t) for t in other]))
    return "\n".join(out)


def runspaces_section(c: dict) -> str:
    rows = [[f"`{r['host']}`", f"L{r['block_lines'][0]}-{r['block_lines'][1]}", r["kind"], "yes" if r["host_is_member"] else "no", ", ".join(r["components_touched"]) or "-", code(r["injected_variables"], 5) or "-", code(r["local_functions"], 3) or "-"] for r in c["runspaces"]]
    return md(["Host", "Script block", "Kind", "Host in component", "Components", "Injected variables", "Functions defined inside"], rows)


def settings_section(c: dict, comp: str) -> str:
    s = c["settings"]
    rows = [[f"`{k['key']}`", code(k["readers"], 3) or "-", code(k["writers"], 2) or "-", code(k["used_outside_component"], 3) or "-"] for k in s["keys"]]
    out = [f"Section `$script:Cfg.{s['section']}`: {len(s['keys'])} keys. Whole-section references (persistence): {s['whole_section_references']['count']}.\n"]
    out.append(md(["Key", "Read by", "Written by", "Also used by (outside the component)"], rows))
    ui = [u for u in c["ui_controls"] if u["scope"] == "named_but_outside"]
    out.append(f"\nSettings-dialog controls and layout state named for the component but used only outside it: {len(ui)}\n")
    out.append(", ".join(f"`{u['variable']}`" for u in ui[:40]) + "\n")
    return "\n".join(out)


def consumers_section(c: dict) -> str:
    rows = [
        [f"`{r['unit']}`", r["kind"], r["line"], r["loc"], r["area_by_name"], code(r["calls"], 3) or "-", len(r["settings_keys"]), "yes" if r["serves_only_this_component"] else ", ".join(r["other_components_touched"])]
        for r in c["consumers_outside"]
    ]
    return md(["Unit", "Kind", "Line", "Lines", "Area by name", "Calls into component", "Setting keys", "Serves only this component / also touches"], rows)


def component_section(model: dict, comp: str) -> str:
    c = model["components"][comp]
    out = [f"## {LABELS[comp]}: inventory\n"]
    out.append(f"**{c['member_functions']} functions, {c['member_lines']} lines** belong to the component by evidence. Verdicts: {c['function_verdicts']}.\n")
    out.append("### Functions\n")
    out.append(functions_table(c))
    if c["members_not_named_for_component"]:
        out.append("### Members the name would not have found\n")
        out.append(md(["Function", "Line", "Area by name", "Verdict", "Evidence"], [[f"`{r['name']}`", r["line"], r["area_by_name"], r["verdict"], r["why"]] for r in c["members_not_named_for_component"]]))
    if c["name_only"]:
        out.append("### Named for the component but no evidence (NOT assumed to belong)\n")
        out.append(md(["Function", "Line", "Lines", "Area by name", "Static callers"], [[f"`{r['name']}`", r["line"], r["loc"], r["area_by_name"], code(r["callers"], 3) or "none (dead code, or called dynamically)"] for r in c["name_only"]]))
    if c["incidental"]:
        out.append("### Mention the boundary once but are not about it\n")
        out.append(md(["Function", "Line", "Evidence"], [[f"`{r['name']}`", r["line"], r["why"]] for r in c["incidental"]]))
    out.append("### Top-level handlers (registered in the main script) that belong to the component\n")
    out.append(md(["Handler", "Line", "Why"], [[f"`{h['handler']}`", f"{h['line']}-{h['end']}", h["why"]] for h in c["top_level_handlers_in_main"]]))
    out.append(handlers_section(c))
    out.append("### Timers\n")
    out.append(timers_section(c, comp))
    out.append("### Runspaces\n")
    out.append(runspaces_section(c))
    out.append("## " + LABELS[comp] + ": variables\n")
    out.append(variables_section(c))
    out.append("### UI elements\n")
    out.append("Controls (WinForms/WPF variables) the component's code uses, and where each is created. `named_but_outside` controls live in the settings dialog or top-level code.\n")
    out.append(md(["Control variable", "Group", "Created in", "Line", "Also used by"], [[f"`{u['variable']}`", u["scope"], f"`{u['created_in']}`" if u["created_in"] else "-", u["line"] or "-", code(u["outside"], 3) or "-"] for u in c["ui_controls"]]))
    out.append("## " + LABELS[comp] + ": settings\n")
    out.append(settings_section(c, comp))
    out.append("### Where the component's settings and UI sit inside large mixed units\n")
    out.append("These units are not part of the component, but contain code that is about it alone. Regions merge evidence lines within 25 lines; they are where a split of the settings dialog would cut.\n")
    for u in c["code_inside_large_units"]:
        out.append(f"- `{u['unit']}` (L{u['line']}, {u['loc']} lines): {u['evidence_lines']} evidence lines in {len(u['regions'])} regions: " + ", ".join(f"L{r['start']}-{r['end']}" for r in u["regions"][:14]) + (" ..." if len(u["regions"]) > 14 else ""))
    out.append("")
    out.append("## " + LABELS[comp] + ": consumers outside the component\n")
    out.append("Units that call it, own its state or read its settings. 'Serves only this component' means it touches no other component, so it is a candidate to move with it (each needs verification); the rest stay in the main application.\n")
    out.append(consumers_section(c))
    return "\n".join(out)


def mixer_section(model: dict) -> str:
    m = model["mixer_boundary"]
    out = ["## XR → mixer: every direct communication\n"]
    out.append(f"Endpoint settings: {code(['Cfg.XR.' + k for k in m['endpoint_settings']])}. `Send-XrOsc` rejects `127.0.0.1` (line {m['send_xrosc_rejects_127_0_0_1_at'][0] if m['send_xrosc_rejects_127_0_0_1_at'] else '?'}); a loopback test needs another 127.x address.\n")
    out.append("### Functions that touch the socket or OSC protocol\n")
    out.append(md(["Function", "Line", "Direction", "Boundary evidence", "UdpClient created at", "Socket operations", "OSC addresses"], [[f"`{u['unit']}`", u["line"], u["direction"] or "-", ", ".join(f"{k} x{v}" for k, v in u["labels"].items()), code(u["udp_clients_created"], 3) or "-", ", ".join(f"{o['op']}@{o['line']}" for o in u["socket_operations"][:5]) or "-", code(u["osc_addresses"], 4) or "-"] for u in m["transport_units"]]))
    out.append(f"### Callers of `Send-XrOsc` ({m['send_xrosc_call_sites']} call sites)\n")
    out.append(md(["Caller", "Component", "Sends", "OSC addresses"], [[f"`{d['unit']}`", d["component"], d["sends"], code(d["addresses"], 5)] for d in m["send_xrosc_callers"]]))
    out.append("### OSC addresses sent through `Send-XrOsc`\n")
    out.append(", ".join(f"`{a}` x{n}" for a, n in m["osc_addresses_sent_via_send_xrosc"].items()) + "\n")
    return "\n".join(out)


def obs_section(model: dict) -> str:
    ind = model["independence"]
    out = ["## XR ↔ OBS: how XR learns about OBS and how OBS reaches XR\n"]
    o2x, x2o = ind["obs->xr"], ind["xr->obs"]
    drive = model["obs_driving_xr"]
    out.append("**Current direction is OBS-side code → XR for actions, and XR polls an OBS variable for ducking.** XR has no OBS connection or request of its own, and nothing in XR subscribes to OBS events.\n")
    out.append("### OBS-side code that calls into XR (push)\n")
    out.append("`exact` = the caller is OBS code. `adjacent` = an actual OBS call sits within 12 lines in the same unit: a sequence worth checking (for example, switch scene, then restore the mixer snapshot), not proof that one drives the other.\n")
    out.append(md(["Kind", "Unit", "Calls XR function", "Line", "Context"], [[d["kind"], f"`{d['unit']}`", f"`{d['calls']}`", d["line"], f"`{lines_text_at(model, d['line'])}`"] for d in drive]))
    out.append("### OBS code that reads XR state\n")
    out.append(md(["OBS-side unit", "Reads XR variable", "Line"], [[f"`{e['from']}`", f"`${e['variable']}`", e["line"]] for e in o2x["evidence"].get("variables", [])]))
    out.append("### XR code that reads OBS state (polling)\n")
    out.append(md(["XR-side unit", "Uses of OBS", "Line"], [[f"`{e['from']}`", f"reads `${e['variable']}`", e["line"]] for e in x2o["evidence"].get("variables", [])] + [[f"`{e['from']}`", f"reads `Cfg.{e['key']}`", e["line"]] for e in x2o["evidence"].get("settings", [])]))
    return "\n".join(out)


def lines_text_at(model: dict, line: int) -> str:
    return model.get("_source_lines", {}).get(str(line), "")


def independence_section(model: dict) -> str:
    ind = model["independence"]
    out = ["## Is Zoom independent of OBS and XR? Is XR independent of Zoom?\n"]
    rows = []
    for k in ("zoom->obs", "obs->zoom", "zoom->xr", "xr->zoom"):
        d = ind[k]
        verdict = "NOT independent" if d["direct_dependency"] else "independent (no call, owned variable or setting)"
        rows.append([k.replace("->", " → "), verdict, d["calls"], d["variables"], d["settings"], d["mentions"]])
    out.append(md(["Direction", "Verdict", "Calls", "Owned variables", "Settings", "Mentions (text only)"], rows))
    for k in ("zoom->xr", "xr->zoom", "zoom->obs", "obs->zoom"):
        ev = ind[k]["evidence"]
        for cat in ("calls", "variables", "settings"):
            for e in ev.get(cat, []):
                out.append(f"- **{k}** {cat[:-1]}: `{e.get('from')}` → " + (f"`{e['to']}`" if "to" in e else f"`{e.get('variable') or e.get('key')}`") + f" (L{e.get('line')})\n")
    out.append("\n### Units that bridge XR and Zoom\n")
    b = ind["units_that_bridge_xr_and_zoom"]
    out.append(md(["Unit", "Line"], [[f"`{x['unit']}`", x["line"]] for x in b]))
    out.append("These live in the main script and use both components, so they are not a direct XR↔Zoom dependency, but they cannot move into either module without creating one.\n")
    return "\n".join(out)


def hubs_section(model: dict) -> str:
    out = ["## Coupling points: units that touch more than one component\n"]
    rows = [[f"`{h['unit']}`", h["kind"], f"{h['line']}-{h['end']}", ", ".join(h["components"])] for h in model["coupling_hubs"]]
    out.append(md(["Unit", "Kind", "Lines", "Touches"], rows))
    return "\n".join(out)


def lifecycle_section(model: dict, comp: str) -> str:
    c = model["components"][comp]
    out = [f"## {LABELS[comp]}: initialisation, load order and shutdown\n"]
    out.append("### Top-level statements that set the component up (outside every function)\n")
    out.append(md(["Lines", "What", "Examples", "First line"], [[f"{t['start']}-{t['end']}", ", ".join(f"{k} x{v}" for k, v in t["kinds"].items()), code(t["examples"], 3), f"`{t['first_line'][:60]}`"] for t in c["top_level_touchpoints"]]))
    ld = c["load"]
    out.append("### Definition blocks (a dot-source would replace each block in place)\n")
    out.append(md(["Block", "Functions", "Names", "Other functions inside"], [[f"{b['start']}-{b['end']}", b["functions"], code(b["names"], 3), b["other_functions_inside"]["count"]] for b in ld["blocks"]]))
    out.append(f"Earliest definition: L{ld['earliest_definition']}. Earliest call from top-level code: {('L' + str(ld['earliest_top_level_use'])) if ld['earliest_top_level_use'] else 'none (every use is inside a function or an event handler)'}.\n")
    sd = c["shutdown"]
    out.append("### Shutdown\n")
    out.append("Teardown functions: " + (code([f"{t['name']} (L{t['line']})" for t in sd["teardown_functions"]], 8) or "none") + "\n")
    out.append(md(["Where it happens", "Calls", "Stops"], [[f"`{r['where']}` ({r['why']})", code([f"{x['call']}@{x['line']}" for x in r["calls"]], 4) or "-", code([f"{x['op']}@{x['line']}" for x in r["stops"]], 4) or "-"] for r in sd["called_during_exit"]]))
    return "\n".join(out)


def scope_section(model: dict, comp: str) -> str:
    s = model["components"][comp]["scope_risks"]
    out = [f"## {LABELS[comp]}: PowerShell scope risks\n"]
    rows = [
        ["`$global:` variables in the component", s["global_scope_variables"]["count"]],
        ["`$PSScriptRoot` / `$PSCommandPath` / `$MyInvocation` (change meaning inside a dot-sourced file)", s["script_path_dependent_code"]["count"]],
        ["Dynamic calls (`& $x`, `. $x`) that static analysis cannot follow", s["dynamic_invocations"]["count"]],
        ["`.GetNewClosure()` (captures variables by value when created)", s["closures"]["count"]],
        ["`Add-Type` inside component functions", s["add_type_in_members"]["count"]],
        ["Functions defined more than once", len(s["duplicate_definitions"])],
        ["Nested functions", len(s["nested_functions"])],
        ["Conditionally defined functions", len(s["conditionally_defined"])],
    ]
    out.append(md(["Check", "Count"], rows))
    for d in s["duplicate_definitions"]:
        out.append(f"- Duplicate: `{d['name']}` at " + ", ".join(f"L{x['line']}" + (" (runspace-local)" if x["runspace_local"] else "") for x in d["definitions"]))
    for t in ("global_scope_variables", "script_path_dependent_code", "dynamic_invocations", "add_type_in_members"):
        for e in s[t]["items"][:6]:
            out.append(f"- {t.replace('_', ' ')}: L{e['line']} in `{e['unit']}`" + (f": `{e.get('text', '')}`" if e.get("text") else ""))
    return "\n".join(out) + "\n"


# ----------------------------------------------------------------------------------------------------
# plans
# ----------------------------------------------------------------------------------------------------
def plan(model: dict, comp: str, filename: str, ctx_lines: list[str]) -> str:
    c = model["components"][comp]
    label = LABELS[comp]
    out = [f"# Proposed modularization plan: {filename}\n"]
    out.append("**Proposal only. Nothing has been moved, renamed or deleted.** Every list below comes from the analysis of JWL+OBS Assistant v7.1.0; items marked *verify* are not proven by static analysis.\n")
    out.append("## Approach\n")
    out.append("Move the code into one file that is dot-sourced from the main script **at the position of its first definition block**, so function definition order and `$script:` scope stay what they are today. OBS stays in the main application.\n")
    generic = [r for r in c["functions"] if not r["name_matches"] and r["area_by_name"] in GENERIC_AREAS + ("wpf_shell", "settings_config")]
    move = [r for r in c["functions"] if r not in generic]
    out.append(f"## 1. Functions to move ({len(move)} of {c['member_functions']}; {sum(r['loc'] for r in move)} lines)\n")
    grade = {m["name"]: m for m in c["movability"]}
    rows = []
    for r in move:
        g = grade[r["name"]]
        rows.append([f"`{r['name']}`", r["line"], r["loc"], r["verdict"], g["grade"], g["note"]])
    out.append(md(["Function", "Line", "Lines", "Evidence", "Grade", "Note"], rows))
    out.append("Grade **A** self-contained; **B** uses main-application state or helpers (keeps working when dot-sourced into the same scope); **C** depends on or is shared with another component (needs a decision before it moves).\n")
    if generic:
        out.append("### Members that are generic helpers used only by this component (recommend: retain in main)\n")
        out.append(md(["Function", "Line", "Area by name", "Why it is a member"], [[f"`{r['name']}`", r["line"], r["area_by_name"], "; ".join(r["why"])] for r in generic]))
    out.append(f"### Top-level handlers in the main script that belong with it ({len(c['top_level_handlers_in_main'])})\n")
    out.append(md(["Handler", "Lines", "Why"], [[f"`{h['handler']}`", f"{h['line']}-{h['end']}", h["why"]] for h in c["top_level_handlers_in_main"]]))
    cons = [r for r in c["consumers_outside"] if r["serves_only_this_component"] and r["area_by_name"] in ("unclassified", "-") and r["loc"] <= 150 and r["unit"] not in ("Log", "Write-ThrottledLog")]
    out.append(f"### Unclassified helpers and handlers that serve only this component (candidates to move too; verify each): {len(cons)}\n")
    out.append(md(["Unit", "Kind", "Line", "Lines", "Calls into component"], [[f"`{r['unit']}`", r["kind"], r["line"], r["loc"], code(r["calls"], 3) or "-"] for r in cons]))
    featured: dict[str, list] = {}
    for r in c["consumers_outside"]:
        if r["serves_only_this_component"] and r not in cons and r["unit"] not in ("Log", "Write-ThrottledLog"):
            featured.setdefault(r["area_by_name"], []).append(r["unit"])
    out.append("### Other feature areas whose code uses only this component (decision needed: they are not part of it by evidence of the boundary)\n")
    out.append(md(["Area by name", "Count", "Units"], [[a_, len(us), code(us, 8)] for a_, us in sorted(featured.items())]))
    stay = [r for r in c["consumers_outside"] if r not in cons and not r["serves_only_this_component"]]
    out.append(f"## 2. Functions that stay in the main script\n")
    out.append("### Consumers that also touch other components (orchestration; they stay and keep calling the interface)\n")
    out.append(md(["Unit", "Line", "Lines", "Also touches"], [[f"`{r['unit']}`", r["line"], r["loc"], ", ".join(r["other_components_touched"]) or "-"] for r in stay]))
    out.append("### Shared utilities the component calls (genuinely shared, retain)\n")
    su = c["shared_utilities"]["outbound"]
    out.append(md(["Function", "Area by name", "Calls from component", "Other units calling", "Verdict"], [[f"`{r['name']}`", r["area_by_name"], r["calls_from_component"], r["other_units_calling"], r["verdict"]] for r in su]))
    out.append("### Interface: component functions the rest of the script calls (must keep working)\n")
    out.append(md(["Function", "Called by"], [[f"`{r['name']}`", code([f"{x['unit']} [{x['component']}]" for x in r["callers"]], 5)] for r in c["interface"]]))
    v = c["variables"]
    out.append("## 3. Shared variables required\n")
    out.append(f"- **Move with the component** ({len(v['private'])} private variables): initialise them in the moved file or in the block that dot-sources it. Initialisations currently at top level are listed in section 4.\n")
    out.append(f"- **Component state read or written by other code** ({len(v['state_used_outside'])}): they must remain `$script:` variables with the same names.\n")
    out.append(md(["Variable", "Direction", "Other users"], [[f"`{r['variable']}`", r.get("direction", ""), code([f"{o['unit']} [{o['component']}]" for o in r.get("outside", [])], 4)] for r in v["state_used_outside"]]))
    out.append(f"- **Component-named variables written by main-application code** ({len(v['named_but_written_by_main_app'])}):\n")
    out.append(md(["Variable", "Written by"], [[f"`{r['variable']}`", code([f"{o['unit']}" for o in r.get("outside", []) if o["writes"]], 4)] for r in v["named_but_written_by_main_app"]]))
    out.append(f"- **Main-application state it consumes** ({len(v['infrastructure'])}), by the area its name suggests (stays in main; the moved code reads it through `$script:` exactly as today):\n")
    by_area: dict[str, list] = {}
    for r in v["infrastructure"]:
        by_area.setdefault(r["area_by_name"], []).append(r["variable"])
    out.append(md(["Area by variable name", "Variables"], [[a_, code(vs, 14)] for a_, vs in sorted(by_area.items())]))
    other_areas = {a_ for a_ in by_area if a_ not in ("-", "settings_config", "wpf_shell", "core_util", "ui_helpers")}
    if other_areas:
        out.append(f"**Dependencies on other feature areas (not XR/Zoom/OBS): {', '.join(sorted(other_areas))}.** Check these before moving; see also the functions in the next table.\n")
    out.append(f"- **State shared with another component** ({len(v['shared_with_components']) + len(v['foreign_state'])}): " + (code([r["variable"] for r in v["shared_with_components"] + v["foreign_state"]], 10) or "none") + "\n")
    out.append("## 4. Initialisation and shutdown sequence\n")
    out.append("### Initialisation: current order in the script\n")
    out.append(md(["Lines", "What", "Examples"], [[f"{t['start']}-{t['end']}", ", ".join(f"{k} x{n}" for k, n in t["kinds"].items()), code(t["examples"], 3)] for t in c["top_level_touchpoints"]]))
    ld = c["load"]
    out.append("### Proposed load points (one dot-source per block, in place)\n")
    out.append(md(["Block", "Lines", "Functions"], [[i + 1, f"{b['start']}-{b['end']}", b["functions"]] for i, b in enumerate(ld["blocks"])]))
    out.append("Because one file replaces several blocks, the dot-source belongs at the **earliest** block; functions defined later today become available earlier, which is safe unless an earlier top-level statement relies on a function *not* existing (verify with the regression tests).\n")
    sd = c["shutdown"]
    out.append("### Shutdown: where the component is stopped today\n")
    out.append(md(["Where", "Calls", "Stops"], [[f"`{r['where']}`", code([f"{x['call']}@{x['line']}" for x in r["calls"]], 4) or "-", code([f"{x['op']}@{x['line']}" for x in r["stops"]], 4) or "-"] for r in sd["called_during_exit"]]))
    out.append("Teardown functions in the component: " + (code([t["name"] for t in sd["teardown_functions"]], 10) or "none") + ". Their callers in the main script's `FormClosing` handler must keep calling them in the same order.\n")
    out.append("### Timers and runspaces that must be started and stopped by the component\n")
    out.append(timers_section(c, comp))
    out.append(runspaces_section(c))
    out.append("## 5. Dependencies on other components\n")
    out.append(dependency_rows(model, comp))
    out.append("## 6. Potential risks\n")
    out.append(risks(model, comp))
    out.append("## 7. Recommended extraction order\n")
    out.append("Leaves first: each level calls only lower levels. Levels are computed from the component's own call graph.\n")
    out.append(md(["Level", "Functions"], [[e["level"], code(e["functions"], 12)] for e in c["extraction_order"]]))
    out.append("## 8. Regression tests needed\n")
    out.append(tests(model, comp))
    return "\n".join(out)


def dependency_rows(model: dict, comp: str) -> str:
    ind = model["independence"]
    out = []
    for other in ("xr", "zoom", "obs"):
        if other == comp:
            continue
        for a_, b_ in ((comp, other), (other, comp)):
            e = model["edges"].get(f"{a_}->{b_}")
            if not e:
                out.append(f"- {LABELS[a_]} → {LABELS[b_]}: **none** (no call, owned variable or setting)")
                continue
            ct = e["counts"]
            detail = []
            for cat in ("calls", "variables", "settings"):
                for it in e[cat]["items"][:4]:
                    detail.append(f"`{it.get('from')}` → `{it.get('to') or it.get('variable') or it.get('key')}`")
            out.append(f"- {LABELS[a_]} → {LABELS[b_]}: calls {ct['calls']}, owned variables {ct['variables']}, settings {ct['settings']}" + (f" ({'; '.join(detail[:4])})" if detail else ""))
    b = ind["units_that_bridge_xr_and_zoom"]
    if comp in ("xr", "zoom") and b:
        out.append("- Units in main that use both XR and Zoom: " + code([f"{x['unit']} (L{x['line']})" for x in b]))
    return "\n".join(out) + "\n"


def risks(model: dict, comp: str) -> str:
    c = model["components"][comp]
    s = c["scope_risks"]
    r = []
    r.append(f"**Packaging.** The script is compiled with ps2exe and re-launches itself when not STA (lines 3-23 locate it from `$PSCommandPath` or the EXE path). A dot-sourced file must be found next to the EXE or embedded in it; `$PSScriptRoot` is not reliable there. *Verify with a compiled test build before any move.*")
    r.append("**Scope.** `$script:` inside a dot-sourced file is the caller's script scope only when the dot-source is executed at the top level of the script (not inside a function or scriptblock). Keep the dot-source at top level.")
    if s["script_path_dependent_code"]["count"]:
        r.append(f"**Path-dependent code.** {s['script_path_dependent_code']['count']} lines use `$PSScriptRoot`/`$PSCommandPath`/`$MyInvocation`; they would refer to the new file.")
    if s["duplicate_definitions"]:
        r.append("**Duplicate definitions.** " + code([d["name"] for d in s["duplicate_definitions"]]) + " are defined more than once (some inside runspace scripts); the last definition wins today, so the load position must not change which one wins.")
    if c["runspaces"]:
        r.append(f"**Runspaces ({len(c['runspaces'])}).** Their script blocks are self-contained text; they travel with the function that creates them, but they do not see session functions or `$script:` variables except what is injected. Do not split a runspace script from its host function.")
    if s["dynamic_invocations"]["count"]:
        r.append(f"**Dynamic calls.** {s['dynamic_invocations']['count']} `& $x` style calls cannot be followed statically; check them by hand.")
    if s["closures"]["count"]:
        r.append(f"**Closures.** {s['closures']['count']} `.GetNewClosure()` uses capture local values at creation; moving code does not change that, but tests should cover them.")
    timers_main = [t for t in c["timers"] if t["created_in"] == "<main>" or t["created_in"].startswith("$script:")]
    if timers_main:
        r.append(f"**Timers created at top level ({len(timers_main)}).** " + code([t["variable"] for t in timers_main], 8) + ": the creation statement, `Add_Tick` handler and every Start/Stop/Dispose must move or stay together.")
    if c["name_only"]:
        r.append("**Name-only functions.** " + code([x["name"] for x in c["name_only"]], 8) + " have no evidence of belonging; do not move them until checked (some may be dead code).")
    n_hub = [h for h in model["coupling_hubs"] if comp in h["components"]]
    if n_hub:
        r.append("**Orchestration units** that touch this component and others and must keep calling it: " + code([h["unit"] for h in n_hub], 10))
    return "\n".join(f"- {x}" for x in r) + "\n"


def tests(model: dict, comp: str) -> str:
    c = model["components"][comp]
    g = [m for m in c["movability"] if m["grade"] == "A"]
    t = []
    t.append(f"**Before moving anything (baseline, Pester):** a snapshot test that dot-sources the current script's function definitions only (parse, do not run) and records for each of the {c['member_functions']} component functions: name, parameters, defining line, and the set of functions and `$script:` variables it references. After the move, the same test must produce the same sets (location excluded).")
    t.append(f"**Interface contract tests:** one test per interface function ({len(c['interface'])}) asserting it exists after dot-sourcing, accepts the same parameters and returns the same type. Interface functions: " + code([i["name"] for i in c["interface"]], 12))
    t.append(f"**Pure-function unit tests:** {len(g)} functions are self-contained (grade A) and can be tested without a UI: " + code([m["name"] for m in g], 10))
    if comp == "xr":
        t.append("**Mixer protocol (Pester, loopback):** start a `UdpClient` listener on `127.0.0.2:10024` (not `127.0.0.1`, which `Send-XrOsc` rejects), set `$script:Cfg.XR.MixerIP='127.0.0.2'`, and assert the exact OSC bytes for `/ch/NN/mix/fader`, `/ch/NN/mix/on`, `/lr/mix/fader`, `/-snap/load`, `/xremote` and `/meters`; reply with a recorded meter blob to test `Receive-XrMeterPackets`.")
        t.append("**OBS interaction:** with `Invoke-ObsRequest` mocked, trigger `Invoke-ObsSceneChange` and the `btnCut` fade path and assert `Restore-XrSnapshot` is called with the configured snapshot only when `_autoModeActive` is false; assert `DuckingTimer` ducks only while `_lastProgramScene` equals `Cfg.OBS.SceneMed`.")
        t.append("**Lifecycle:** start the meter receiver and keep-alive timer, run `FormClosing`, and assert the socket is closed, `XrKeepaliveTimer`, `XrMeterTimer`, `xrTimer` and the mixer panel timers are stopped, and no OSC is sent afterwards.")
    else:
        t.append("**Zoom automation (Pester, mocked UI Automation):** feed a fake automation tree with the `Zoom Meeting` window and assert join, mute-all, focus-mode, waiting-room admit and attendance read take the same branches; Zoom itself cannot be required in CI.")
        t.append("**Independence guard:** a static test that fails if any function in the Zoom file references `XrMeterLevels`, `Cfg.XR`, `Invoke-ObsRequest` or any `$script:Obs*` variable (today `Test-ZoomAudioActive` reads `XrMeterLevels`).")
        t.append("**Lifecycle:** start status monitoring, waiting-room monitoring, attendance refresh and focus-mode runspaces, run `FormClosing`/`FormClosed`, and assert every runspace and timer is stopped and disposed.")
    t.append("**Settings:** round-trip every key in `Cfg." + c["settings"]["section"] + "` through `Save-Settings` and `Import-Settings` and assert unchanged values, including array keys.")
    t.append("**Analyzer guard:** re-run this analysis on the modified script and assert no new edge appears in `independence` and the member lists are unchanged apart from location.")
    return "\n".join(f"- {x}" for x in t) + "\n"


# ----------------------------------------------------------------------------------------------------
# full report
# ----------------------------------------------------------------------------------------------------
def summary(model: dict) -> str:
    c = model["components"]
    ind = model["independence"]
    xr, zm = c["xr"], c["zoom"]
    out = ["## Summary of findings\n"]
    out.append(f"- **XR:** {xr['member_functions']} functions ({xr['member_lines']} lines) belong by evidence; {len(xr['name_only'])} named-for-XR functions have no evidence; {len(xr['top_level_handlers_in_main'])} top-level handlers, {len(xr['timers'])} timers (script and local), {len(xr['runspaces'])} runspace; {len(xr['settings']['keys'])} settings keys.")
    out.append(f"- **Zoom:** {zm['member_functions']} functions ({zm['member_lines']} lines) belong by evidence; {len(zm['name_only'])} named-for-Zoom functions have no evidence (web-page zoom, projector placement); {len(zm['top_level_handlers_in_main'])} top-level handlers, {len(zm['runspaces'])} runspaces; {len(zm['settings']['keys'])} settings keys.")
    drive = model["obs_driving_xr"]
    exact_n = sum(1 for d in drive if d["kind"] == "exact")
    adj_snap = [d for d in drive if d["kind"] == "adjacent" and d["calls"] == "Restore-XrSnapshot"]
    out.append(f"- **OBS → XR (push):** {exact_n} direct calls to `Restore-XrSnapshot` from OBS code, plus {len(adj_snap)} more next to OBS calls in main-script handlers ({', '.join(sorted({d['unit'].split('@')[0] for d in adj_snap}))}), and OBS code reading XR's `_autoModeActive`. XR has no OBS connection of its own.")
    out.append(f"- **XR → OBS (poll):** XR's ducking handler reads OBS state (`{', '.join(e['variable'] for e in ind['xr->obs']['evidence'].get('variables', []))}`) and `Cfg.OBS` settings. This is the only way XR 'monitors' OBS today.")
    out.append(f"- **Zoom → XR:** {'**dependency found**' if ind['zoom->xr']['direct_dependency'] else 'none'}: " + ", ".join(f"`{e['from']}` reads `${e['variable']}`" for e in ind["zoom->xr"]["evidence"].get("variables", [])))
    out.append(f"- **Zoom → OBS:** {'**dependency found**' if ind['zoom->obs']['direct_dependency'] else 'none (no call, owned variable or setting)'}. **XR → Zoom:** {'**dependency found**' if ind['xr->zoom']['direct_dependency'] else 'none'}.")
    out.append("- **Bridge units in main that use both XR and Zoom:** " + (code([f"{b['unit']} (L{b['line']})" for b in ind["units_that_bridge_xr_and_zoom"]]) or "none"))
    out.append(f"- **Coupling points:** {len(model['coupling_hubs'])} units touch more than one of XR, Zoom and OBS (listed below).\n")
    return "\n".join(out)


def report(model: dict, ctx) -> str:
    meta = model["meta"]
    out = ["# JWL Assistant: XR and Zoom architecture and dependency map (Stage 4)\n"]
    out.append(f"Analyzed `{meta['file']}` (SHA-256 `{meta['sha256'][:16]}...`, {meta['lines']} lines, {meta['functions']} functions, {meta['parse_errors']} parse errors). Analyzer {meta['analyzer_version']}. Read-only check: {meta['read_only_check']}.\n")
    out.append("> Read-only analysis. No function was moved, renamed or deleted and OBS was not touched. Membership is decided by **evidence**: a function is *core* when its own code touches the component's real boundary (OSC/UDP for XR; the Zoom window, process or URL scheme for Zoom), *support* when it is tied to such code by calls, state or settings, and *name-only* when only its name matches. Names are never enough.\n")
    out.append(summary(model))
    out.append(diagram(model).split("\n", 1)[1])
    out.append(component_section(model, "xr"))
    out.append(mixer_section(model))
    out.append(obs_section(model))
    out.append(lifecycle_section(model, "xr"))
    out.append(scope_section(model, "xr"))
    out.append(component_section(model, "zoom"))
    out.append(independence_section(model))
    out.append(lifecycle_section(model, "zoom"))
    out.append(scope_section(model, "zoom"))
    out.append(hubs_section(model))
    out.append("## Limitations\n")
    out.append("\n".join(f"- {x}" for x in (
        "Static analysis: dynamic calls (`& $x`, `Invoke-Expression`) and strings passed to `AddScript` are not followed.",
        "Variables inside runspace scripts are separate from session variables and are not part of the variable analysis; runspace text is checked for boundary evidence and mentions only.",
        "A function with no static callers may still be called by name from a string or runspace; 'name-only' functions are reported, not judged.",
        "Evidence lines are matched with regular expressions on source text; a boundary pattern inside a string or here-string counts (this is how embedded C# window helpers are found).",
        "Whether a moved file loads correctly in the ps2exe-compiled application cannot be shown statically.",
    )))
    return "\n".join(out) + "\n"


def render_all(model: dict, ctx) -> dict[str, str]:
    return {
        "architecture_report.md": report(model, ctx),
        "plan_XR_Mixer.md": plan(model, "xr", "XR_Mixer.ps1", ctx.lines),
        "plan_Zoom.md": plan(model, "zoom", "Zoom.ps1", ctx.lines),
        "dependency_diagram.md": diagram(model),
    }
