"""Markdown report writers."""

from __future__ import annotations

import statistics
from collections import Counter, defaultdict

from ..analysis import AnalysisResult, findings_by_rule, reliability_summary
from ..embedded import summarize_embedded
from ..model import SEVERITY_ORDER
from ..rules import RULES, load_all

SEV_COLS = ["high", "medium", "low", "info"]


def md_table(headers: list[str], rows: list[list]) -> str:
    if not rows:
        return "_None._\n"
    out = ["| " + " | ".join(headers) + " |", "| " + " | ".join("---" for _ in headers) + " |"]
    for r in rows:
        out.append("| " + " | ".join(str(c).replace("|", "\\|").replace("\n", " ") for c in r) + " |")
    return "\n".join(out) + "\n"


def _top(findings, rule_id, n, min_sev="medium"):
    rows = [f for f in findings if f.rule_id == rule_id and SEVERITY_ORDER[f.severity] >= SEVERITY_ORDER[min_sev]]
    return rows[:n]


def render_report(res: AnalysisResult) -> str:
    load_all()
    ctx, g = res.ctx, res.graph
    res.reliability = reliability_summary(ctx, res.findings)
    L: list[str] = []
    add = L.append

    m = res.meta
    add("# JWL Assistant Code Analysis\n")
    add(
        md_table(
            ["Item", "Value"],
            [
                ["File", f"`{m.get('file', '')}`"],
                ["SHA-256", f"`{m.get('sha256', '')}`"],
                ["Lines / functions / event handlers", f"{ctx.data.get('lineCount')} / {len(ctx.functions)} / {len(ctx.ui_handlers)}"],
                ["Background runspace scriptblocks", f"{len(ctx.runspace_blocks)} (in {len({h['group'] for h in ctx.runspace_blocks})} runspaces; {sum(1 for f in ctx.functions if f.rs >= 0)} runspace-local functions)"],
                ["Primary parser", f"PowerShell {ctx.data.get('psVersion')} AST"],
                ["PS 5.1 compatibility pass", m.get("compat51_status", "not run (use --compat51)")],
                ["Parse errors (primary parser)", len(ctx.parse_errors)],
                ["Read-only check", m.get("read_only_check", "n/a")],
                ["Analyzer", m.get("analyzer_version", "")],
            ],
        )
    )
    add("> Findings are **investigation candidates**, not defects. Nothing in the target script was modified.\n")
    if ctx.parse_errors:
        add(f"> **Warning: {len(ctx.parse_errors)} parse error(s). The analysis is incomplete: code after a syntax error may be missing from every "
            f"table below.** First error: line {ctx.parse_errors[0]['line']}: {ctx.parse_errors[0]['message']}\n")

    # ---- Executive summary -------------------------------------------------------------
    add("## 1. Summary\n")
    by_rule = findings_by_rule(res.findings)
    rows = []
    for rid in sorted(by_rule):
        c = by_rule[rid]
        rows.append([rid, RULES[rid].title if rid in RULES else "", *[c.get(s, 0) for s in SEV_COLS], sum(c.values())])
    add(md_table(["Rule", "Title", *SEV_COLS, "Total"], rows))

    funcs = ctx.functions
    locs = [f.loc for f in funcs]
    high_catch = sum(1 for f in res.findings if f.rule_id in ("JWL001", "JWL002") and f.severity == "high")
    all_catch = sum(1 for f in res.findings if f.rule_id in ("JWL001", "JWL002"))
    redundant = sum(1 for f in res.findings if f.rule_id in ("JWL001", "JWL002") and f.details.get("redundant"))
    add("**Highlights**\n")
    if funcs:
        biggest = max(funcs, key=lambda f: f.loc)
        most_complex = max(funcs, key=lambda f: f.complexity)
        add(f"- {len(funcs)} functions, median {int(statistics.median(locs))} lines; largest is `{biggest.name}` ({biggest.loc} lines).")
        add(f"- Highest cyclomatic complexity: `{most_complex.name}` ({most_complex.complexity}).")
    else:
        add("- No functions found.")
    add(f"- {all_catch} silent catches (empty or default-value): {high_catch} high severity, {redundant} redundant because the callee already logs.")
    sv = res.var_summary["category_counts"]
    add(
        f"- {res.var_summary['total']} shared variables: {sv.get('shared', 0)} used by 2+ functions, "
        f"{sv.get('cross_area', 0)} cross functional areas, {sv.get('multi_assigner', 0)} assigned by 2+ functions."
    )
    p = res.perf
    add(
        f"- Static startup-path estimate: {p['startup_path_functions_definite']}–{p['startup_path_functions']} functions, "
        f"{p['startup_literal_sleep_ms']:g} ms of literal `Start-Sleep`, {len(p['startup_runtime_compiles'])} unconditional top-level "
        f"C# compilation(s), {len(p['startup_file_reads'])} file/registry read(s)."
    )
    hi_conf_dead = sum(1 for d in res.dead if d["confidence"] == "high")
    add(f"- {len(res.dead)} functions have no resolvable callers ({hi_conf_dead} with no textual mention at all).\n")

    # ---- Inventory ---------------------------------------------------------------------
    add("## 2. Inventory\n")
    add("### Largest functions (lines)\n")
    add(md_table(["Function", "Line", "LOC", "Complexity", "Nesting", "Handlers", "Area"],
                 [[f"`{f.name}`", f.start, f.loc, f.complexity, f.nesting, f.handlers, f.area] for f in sorted(funcs, key=lambda f: -f.loc)[:15]]))
    add("### Most complex functions\n")
    add(md_table(["Function", "Line", "Complexity", "LOC", "Nesting", "Area"],
                 [[f"`{f.name}`", f.start, f.complexity, f.loc, f.nesting, f.area] for f in sorted(funcs, key=lambda f: -f.complexity)[:15]]))
    add("_Complexity and size include event-handler scriptblocks defined inside the function._\n")
    add("### Event handlers by event\n")
    ev = Counter(h["event"] for h in ctx.ui_handlers)
    add(md_table(["Event", "Count"], [[e, n] for e, n in ev.most_common(15)]))
    emb = summarize_embedded(ctx)
    add("### Embedded code (here-strings)\n")
    add(md_table(["Kind", "Count", "Characters"], [[k, n, emb["chars_by_kind"].get(k, 0)] for k, n in sorted(emb["by_kind"].items(), key=lambda kv: -kv[1])]))
    add(md_table(["Kind", "Line", "Chars", "In function", "Preview"],
                 [[i["kind"], i["line"], i["chars"], f"`{i['function']}`", f"`{i['preview']}`"] for i in emb["largest"][:6]]))

    # ---- Areas & dependencies ----------------------------------------------------------
    add("## 3. Functional areas and module boundaries\n")
    add("Areas come from `areas.toml` (name patterns, plus inference from the variables a function touches). "
        "`Boundary` = distinct cross-boundary call pairs + shared variables; lower is easier to extract.\n")
    add(md_table(
        ["Area", "Functions", "LOC", "Handlers", "Calls in", "Calls out", "Private vars", "Shared vars", "Written both sides", "Dispose gap", "Difficulty"],
        [[a["area"], a["functions"], a["loc"], a["handlers"], a["inbound_pairs"], a["outbound_pairs"], a["private_vars"],
          a["shared_vars"], a["written_both_sides"], "yes" if a["dispose_gap"] else "", a["difficulty"]] for a in res.areas],
    ))
    add("### Strongest cross-area call dependencies\n")
    top = sorted(res.matrix.items(), key=lambda kv: -kv[1]["calls"])[:25]
    add(md_table(["From area", "To area", "Distinct caller→callee pairs", "Calls"], [[a, b, c["pairs"], c["calls"]] for (a, b), c in top]))
    unclassified = [f for f in funcs if f.area == "unclassified"]
    add(f"### Unclassified functions: {len(unclassified)}\n")
    add("Largest unclassified (extend `areas.toml` to classify): " + ", ".join(f"`{f.name}` ({f.loc})" for f in sorted(unclassified, key=lambda f: -f.loc)[:12]) + "\n")

    # ---- Shared variables --------------------------------------------------------------
    add("## 4. Shared variable analysis\n")
    add(md_table(["Category", "Variables"], [[k, v] for k, v in sorted(sv.items(), key=lambda kv: -kv[1])]))
    by_cat = res.var_summary["by_category"]

    def var_rows(stats, n):
        return [[f"`{s.key}`", s.accesses, len(s.owners), len(s.assigners), len(s.mutators),
                 ", ".join(sorted({ctx.area_of(o) for o in s.owners})[:5])] for s in stats[:n]]

    add("### Most widely shared (by number of functions)\n")
    add(md_table(["Variable", "Accesses", "Functions", "Assigners", "Mutators", "Areas"],
                 var_rows(sorted(by_cat.get("shared", []), key=lambda s: -len(s.owners)), 20)))
    add("### Cross-area variables (modularisation blockers)\n")
    add(md_table(["Variable", "Accesses", "Functions", "Assigners", "Mutators", "Areas"],
                 var_rows(sorted(by_cat.get("cross_area", []), key=lambda s: (-len({ctx.area_of(o) for o in s.owners}), -s.accesses)), 20)))
    add("### Assigned by multiple functions\n")
    add(md_table(["Variable", "Accesses", "Functions", "Assigners", "Mutators", "Areas"],
                 var_rows(sorted(by_cat.get("multi_assigner", []), key=lambda s: -len(s.assigners)), 15)))
    add("_Mutators change a value through a member/index (e.g. `$script:form.Text = ...`) without reassigning the variable._\n")
    add(f"Variables used by exactly one function ({sv.get('single_owner', 0)}) can usually become local or module-private. "
        "Full lists are in `analysis.json`.\n")

    # ---- Silent failures ---------------------------------------------------------------
    add("## 5. Silent failures: handled and logged, or lost? (JWL001, JWL002, JWL010)\n")
    add("A failure is **handled** when a catch logs it (or shows it to the operator) and **lost** when the catch is empty or only "
        "returns a default. Severity follows what the code in the `try` does (an OBS request, a mixer send, a file write, ...) "
        "and is only lowered when the evidence is listed in the finding (a callee that already logs, a probe whose missing reply "
        "is the normal answer, a documented or typed catch).\n")
    catches = [f for f in res.findings if f.rule_id in ("JWL001", "JWL002")]
    cat_sev: dict[str, Counter] = defaultdict(Counter)
    for f in catches:
        cat_sev[f.category][f.severity] += 1
    order = ["obs-action", "mixer-action", "network-action", "external-action", "file-write", "process-control", "uia-action",
             "unclassified", "obs-query", "query", "network-probe", "ui-automation-read", "internal-call", "cleanup", "lifecycle",
             "ui-property", "pure-expression"]
    add(md_table(["What the try does", "High", "Medium", "Low", "Info (callee already logs)", "Total", "Documented", "In loops"],
                 [[c, cat_sev[c].get("high", 0), cat_sev[c].get("medium", 0), cat_sev[c].get("low", 0), cat_sev[c].get("info", 0),
                   sum(cat_sev[c].values()),
                   sum(1 for f in catches if f.category == c and f.details["documented"]),
                   sum(1 for f in catches if f.category == c and f.details["in_loop"])] for c in order if c in cat_sev]))
    n_empty = sum(1 for f in catches if f.rule_id == "JWL001")
    n_def = len(catches) - n_empty
    add(f"{n_empty} empty catches (JWL001) and {n_def} catches that only return a default value (JWL002).\n")
    per_fn = Counter(f.function for f in catches if f.severity == "high")
    add("Functions with the most high-severity silent failures: " + ", ".join(f"`{n}` ({c})" for n, c in per_fn.most_common(12)) + "\n")

    rel = res.reliability
    add("### How functions behave when something inside them fails\n")
    add("`logs` = a whole-body try/catch logs the error; `swallows` = a whole-body catch that neither logs nor rethrows; "
        "`throws` = the exception reaches the caller (and this script never logs it). Propagated through the call graph.\n")
    add(md_table(["Mode", "Functions"], [[k, v] for k, v in sorted(rel["mode_counts"].items(), key=lambda kv: -kv[1])]))
    key = ["Invoke-ObsRequest", "Send-XrOsc", "Save-Settings", "Get-CurrentProgramSceneName", "Get-StudioModeEnabled", "Set-ObsScene", "Restore-XrSnapshot", "Switch-ProgramScene"]
    byname = {r["function"]: r for r in rel["functions"]}
    add(md_table(["Function", "Mode", "Evidence"], [[f"`{n}`", byname[n]["mode"], byname[n]["evidence"]] for n in key if n in byname]))

    from ..rules.obs_reliability import obs_call_sites

    sites = obs_call_sites(ctx)
    add("### OBS requests: what happens when OBS does not answer (JWL010)\n")
    add("`Invoke-ObsRequest` throws when a request fails and never logs. `logged` means a catch logs it; `lost` means a catch "
        "swallows it; `uncaught` means no catch before an event handler or caller.\n")
    disp = Counter((s["tier"], s["disposition"]) for s in sites)
    add(md_table(["Request type", "logged", "lost", "uncaught", "other"],
                 [[tier, disp[(tier, "logged")], disp[(tier, "lost")], disp[(tier, "uncaught")] + disp[(tier, "uncaught-at-startup")],
                   disp[(tier, "handled-other")]] for tier in ("live-output", "persistent", "other-action", "query")]))
    add(md_table(["Line", "Function", "Request", "Type", "Failure is", "Severity", "Notes"],
                 [[s["call"]["line"], f"`{s['owner']}`", s["request"], s["tier"], s["disposition"], s["severity"],
                   ("exit path; " if s["critical"] else "") + (f"{s['batch']} actions in one silent try" if s["batch"] >= 2 else "")]
                  for s in sorted(sites, key=lambda s: (-["info", "low", "medium", "high"].index(s["severity"]), s["call"]["line"])) if s["severity"] != "info"]))
    add(f"{sum(1 for s in sites if s['severity'] == 'info')} further OBS request sites are caught and logged (info).\n")

    review = rel.get("review")
    if review:
        add("### How much to trust these findings (confidence)\n")
        add("- **confirmed**: the category comes from a primitive visible in the code (an OBS request, a send, a file or process operation) "
            "or from an expression with no calls the analyzer cannot judge.\n"
            "- **inferred**: a heuristic (probe/reply exchange, UI Automation read), a helper-only `try` judged from callee bodies, or an OBS "
            "request whose type is dynamic or whose failure trace hit its depth limit.\n"
            "- **name-only**: the action was inferred from a function name; it is capped at medium until a primitive confirms it.\n"
            "- **uncertain**: unrecognised calls; the finding is kept visible and is never treated as harmless.\n")
        cb = review["confidence_by_severity"]
        add(md_table(["Confidence", "High", "Medium", "Low", "Info"],
                     [[k, cb[k].get("high", 0), cb[k].get("medium", 0), cb[k].get("low", 0), cb[k].get("info", 0)] for k in sorted(cb)]))
        add(f"High severity: {len(review['high_confirmed'])} confirmed, {len(review['high_not_confirmed'])} not confirmed"
            + (": " + ", ".join(f"`{r['function']}` L{r['line']} ({r['confidence']})" for r in review["high_not_confirmed"]) if review["high_not_confirmed"] else "")
            + "\n")
        add("> **Logged is not the same as visible.** A failure counted as *logged* is written through `Log` / `Write-ThrottledLog`. "
            "This analysis cannot tell whether an operator ever reads that log, so logged findings carry "
            "`operator_visibility: unverified`.\n")
        nm = review["needs_manual_investigation"]
        add(f"### Needs manual investigation: {len(nm)} findings ({review['unclassified_total']} unclassified)\n")
        add("Unclassified catches call something the analyzer does not recognise (a command, a .NET member, or a helper that hides one). "
            "They stay at medium and visible; adding a call to the vocabulary in `reliability.toml` is the way to classify it, "
            "not lowering the severity.\n")
        add(md_table(["Sev", "Rule", "Line", "Function", "Category", "Confidence", "Why"],
                     [[r["severity"], r["rule"], r["line"], f"`{r['function']}`", r["category"], r["confidence"], r["why"][:140]] for r in nm[:200]]))
        if len(nm) > 200:
            add(f"... and {len(nm) - 200} more in `analysis.json` (`reliability.review.needs_manual_investigation`).\n")

    # ---- UI blocking & perf ------------------------------------------------------------
    add("## 6. UI-thread blocking (JWL004)\n")
    sl = [f for f in res.findings if f.rule_id == "JWL004"]
    ctx_counts: dict[str, Counter] = defaultdict(Counter)
    for f in sl:
        ctx_counts[f.details["context"]][f.category] += 1
    add(md_table(["Context", "Start-Sleep", "DoEvents", "Thread.Sleep"],
                 [[c, v.get("start-sleep", 0), v.get("doevents", 0), v.get("sleep", 0)] for c, v in sorted(ctx_counts.items())]))
    add(md_table(["Severity", "Line", "Function", "Finding"],
                 [[f.severity, f.line, f"`{f.function}`", f.message] for f in sl if f.severity in ("high", "medium")][:25]))

    add("## 7. Performance suspects (JWL101-JWL105)\n")
    add("Static heuristics only; confirm with a profiler.\n")
    add(f"- Functions reachable from `Add_Tick` handlers (depth ≤ 3): {p['tick_reachable_functions']}")
    add(f"- Startup path (immediate calls only, before the main loop at line {p['main_loop_line']}): "
        f"{p['startup_path_functions_definite']} functions definitely, {p['startup_path_functions']} possibly (some calls are conditional); "
        f"literal sleeps {p['startup_literal_sleep_ms']:g} ms (+{p['startup_sleeps_in_loops']} in loops)\n")
    add("### Add-Type compiles by when they run\n")
    add("`startup` = top-level, unconditional (guards that only test whether the type exists are ignored). "
        "`background-runspace` compiles run on a worker thread.\n")
    tier_rows = []
    for tier, items in p["compiles_by_tier"].items():
        tier_rows.append([tier, len(items), ", ".join(str(i["line"]) for i in items[:14])])
    add(md_table(["When", "Compiles", "Lines"], tier_rows))
    add("### Heaviest UI builders (New-Object calls per function)\n")
    add(md_table(["Function", "Line", "New-Object calls", "LOC"], [[f"`{r['function']}`", r["line"], r["new_object_calls"], r["loc"]] for r in p["construction_heavy_functions"]]))
    perf_f = [f for f in res.findings if f.rule_id in ("JWL101", "JWL102", "JWL103", "JWL104", "JWL105") and f.severity in ("high", "medium")]
    add(md_table(["Rule", "Severity", "Line", "Function", "Finding"], [[f.rule_id, f.severity, f.line, f"`{f.function}`", f.message] for f in perf_f[:30]]))
    if len(perf_f) > 30:
        add(f"_{len(perf_f) - 30} more in `findings.json`._\n")

    # ---- Compat -------------------------------------------------------------------------
    add("## 8. Windows PowerShell 5.1 compatibility (JWL005)\n")
    c5 = [f for f in res.findings if f.rule_id == "JWL005"]
    add(f"Pass status: {m.get('compat51_status', 'not run')}. Findings: {len(c5)}.\n")
    add(md_table(["Severity", "Line", "Finding"], [[f.severity, f.line, f.message] for f in c5[:20]]))

    # ---- Call graph --------------------------------------------------------------------
    add("## 9. Call graph\n")
    add("### Most-called functions (distinct callers)\n")
    hubs = sorted(funcs, key=lambda f: -g.fan_in(f.idx))[:12]
    add(md_table(["Function", "Callers", "Calls out", "Area"], [[f"`{f.name}`", g.fan_in(f.idx), g.fan_out(f.idx), f.area] for f in hubs]))
    add("### Functions with highest fan-out\n")
    fo = sorted(funcs, key=lambda f: -g.fan_out(f.idx))[:12]
    add(md_table(["Function", "Distinct callees", "LOC", "Area"], [[f"`{f.name}`", g.fan_out(f.idx), f.loc, f.area] for f in fo]))
    add(f"### Call cycles: {len(res.cycles)}\n")
    for comp in res.cycles[:8]:
        add(f"- {len(comp)} functions: " + ", ".join(f"`{ctx.functions[i].name}`" for i in comp[:10]) + (" ..." if len(comp) > 10 else ""))
    add("")
    add(f"### Dead-code candidates: {len(res.dead)}\n")
    add("Confidence `high` = no calls and no textual mention. `low` = still mentioned somewhere (string, comment or dynamic invocation). "
        f"{g.dynamic_calls} dynamic calls (`& $x`) cannot be resolved.\n")
    add(md_table(["Function", "Line", "LOC", "Area", "Confidence", "Reason"],
                 [[f"`{d['function']}`", d["line"], d["loc"], d["area"], d["confidence"], d["reason"]] for d in res.dead[:30]]))

    if ctx.parse_errors:
        add("## Parse errors\n")
        add(md_table(["Line", "Message"], [[e["line"], e["message"]] for e in ctx.parse_errors[:20]]))

    add("## Notes and limitations\n")
    add("- Static analysis: dynamic invocation (`& $name`, `Invoke-Expression`, strings passed to `Add_Click`) can hide calls.")
    add("- Variable analysis covers `$script:`/`$global:` plus unscoped variables assigned at script top level; variables created with `Set-Variable` are not tracked.")
    add("- Area assignment is heuristic; refine `areas.toml` to improve boundary reports.")
    add("- Code inside here-strings (embedded C#/scripts) is not parsed.")
    add("- `?.` and `?[]` (PowerShell 7) parse without error under Windows PowerShell 5.1 and change meaning silently; the 5.1 parse pass cannot see them.")
    add("- A failure counted as *logged* is only known to be written to the app log; whether the operator sees it is not verified.\n")
    return "\n".join(L)


def render_module_report(r: dict) -> str:
    L: list[str] = []
    add = L.append
    add(f"# Refactoring safety: `{r['module']}`\n")
    add(f"{r['function_count']} functions, {r['loc']} lines. Boundary items: **{r['boundary_items']}** → difficulty **{r['difficulty']}**.\n")
    add("## Functions that move together\n")
    add(md_table(["Function", "Line", "LOC", "Area inferred from variables"], [[f"`{f['name']}`", f["line"], f["loc"], "yes" if f["inferred_area"] else ""] for f in r["functions"]]))
    add("## External callers (must keep working after the move)\n")
    add(md_table(["Caller", "Caller area", "Calls function", "Calls"], [[f"`{c['caller']}`", c["caller_area"], f"`{c['callee']}`", c["calls"]] for c in r["inbound_calls"][:60]]))
    add("## External functions this module depends on\n")
    add(md_table(["Depends on", "Its area", "Used by", "Calls"], [[f"`{c['callee']}`", c["callee_area"], f"`{c['caller']}`", c["calls"]] for c in r["outbound_calls"][:60]]))
    util = r["shared_utilities_used"]
    add("Shared utilities (not counted as boundary items): " + (", ".join(f"`{k}` ×{v}" for k, v in util.items()) or "none") + "\n")
    add("## Shared variables (need a bridge, parameter or shared-state module)\n")
    add(md_table(["Variable", "Direction", "UI control", "Inside", "Outside (count)"],
                 [[f"`{v['variable']}`", v["direction"], "yes" if v["ui_control"] else "", ", ".join(v["inside_functions"][:4]),
                   f"{', '.join(v['outside_functions'][:4])} ({v['outside_count']})"] for v in r["shared_variables"][:80]]))
    add(f"Private to the module (move with it): {len(r['private_variables'])} variables.\n")
    add("## Event handlers registered by the module\n")
    add(md_table(["Control", "Event", "Line", "Function"], [[f"`{h['control']}`", h["event"], h["line"], f"`{h['function']}`"] for h in r["event_handlers"][:60]]))
    add("## Background runspaces created by the module\n")
    add("Scriptblocks that run in a separate runspace. Session variables and functions are not visible there, "
        "so they are not shared-state dependencies of the module.\n")
    add(md_table(["How", "Line", "Function"], [[h["event"], h["line"], f"`{h['function']}`"] for h in r["background_runspaces"]]))
    if r["runspace_local_functions"]:
        add("Runspace-local functions (private copies, not module members): " + ", ".join(f"`{n}`" for n in r["runspace_local_functions"]) + "\n")
    add("## Objects created and disposed\n")
    add(md_table(["Disposable type created", "Count"], [[f"`{t}`", n] for t, n in r["disposable_objects_created"].items()]))
    add(f"Dispose/Close/Stop calls inside the module: **{r['dispose_close_stop_calls']}**."
        + (" **Created disposable objects but never disposes any: review lifetime handling before moving.**" if r["dispose_gap"] else "") + "\n")
    return "\n".join(L)
