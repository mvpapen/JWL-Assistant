"""Stage 3 mutants: the 20 first-run survivors, ported to the current code, plus one or more mutants for every
behaviour added in Stage 3. Same tuple format as mutation_check.MUTANTS: (group, description, file, old, new).

Groups: `orig20` (the 20 mutants that survived the very first check) and `stage3` (new behaviour).
"""

from __future__ import annotations

X = "jwl_analyzer/extract_ast.ps1"
CTX = "jwl_analyzer/context.py"
GR = "jwl_analyzer/graph.py"
REL = "jwl_analyzer/reliability.py"
CFG = "jwl_analyzer/reliability.toml"
OBS = "jwl_analyzer/rules/obs_reliability.py"
EC = "jwl_analyzer/rules/empty_catch.py"
PERF = "jwl_analyzer/rules/perf.py"
COMPAT = "jwl_analyzer/rules/compat.py"
CLI = "jwl_analyzer/cli.py"
EXT = "jwl_analyzer/extract.py"
CMP = "jwl_analyzer/compare.py"
ANA = "jwl_analyzer/analysis.py"
MD = "jwl_analyzer/report/markdown.py"
REF = "jwl_analyzer/refactor.py"
VAR = "jwl_analyzer/variables.py"
AREAS = "jwl_analyzer/areas.py"
AREAS_TOML = "jwl_analyzer/areas.toml"
SAFE = "jwl_analyzer/safety.py"

MUTANTS3: list[tuple[str, str, str, str, str]] = [
    # ======================= the 20 original survivors, ported =======================================================
    ("orig20", "01 variables: `mutate` access counted as an assignment", VAR, 'elif kind == "mutate":\n            st.mutators[owner] += 1', 'elif kind == "mutate":\n            st.assigners[owner] += 1'),
    ("orig20", "02 extractor: Register-ObjectEvent handlers not recorded", X, "if ($cn -eq 'Register-ObjectEvent' -or $isRunspaceCmd) {", "if ($isRunspaceCmd) {"),
    ("orig20", "03a complexity: if/switch clauses count as one decision", X, "    $fnRows[$fi].complexity += $inc", "    $fnRows[$fi].complexity += 1"),
    ("orig20", "03b complexity: -and/-or not counted", X, "if ($op -eq 'And' -or $op -eq 'Or' -or $op -eq 'Xor') { $decisionNodes.Add($n) }", "if ($false) { $decisionNodes.Add($n) }"),
    ("orig20", "04 loop detection: nothing is marked as inside a loop", X, "[Array]::Fill($loopMap, [byte]1,", "[Array]::Fill($loopMap, [byte]0,"),
    ("orig20", "05a cycles: only components larger than 5 reported", GR, "                if len(comp) > 1:", "                if len(comp) > 5:"),
    ("orig20", "05b cycles: back-edges ignored", GR, "                    low[node] = min(low[node], index_of[nxt])", "                    pass"),
    ("orig20", "06a area matrix: same-area calls counted as dependencies", GR, "            if a_from == a_to:\n                continue", "            if False:\n                continue"),
    ("orig20", "06b area matrix: call counts always 1", GR, 'cell["calls"] += n', 'cell["calls"] += 1'),
    ("orig20", "07 refactor: outbound dependencies dropped", REF, "            elif caller in members and callee not in members:", "            elif False:"),
    ("orig20", "08a refactor: 'written on both sides' never reported", REF, "        if inside_writes and outside_writes:", "        if False:"),
    ("orig20", "08b refactor: written-outside and written-inside swapped", REF, "        elif outside_writes:\n            direction = \"written outside, read inside\"", "        elif inside_writes:\n            direction = \"written outside, read inside\""),
    ("orig20", "09 refactor: every handler listed as the module's", REF, '        for h in ctx.ui_handlers\n        if h["fn"] in members', '        for h in ctx.ui_handlers\n        if True'),
    ("orig20", "10a compat: -AsHashtable not detected", COMPAT, r'(re.compile(r"\s-AsHashtable\b", re.I)', r'(re.compile(r"\s-NeverMatches\b", re.I)'),
    ("orig20", "10b compat: -AsByteStream not detected", COMPAT, r'(re.compile(r"\s-AsByteStream\b", re.I)', r'(re.compile(r"\s-NeverMatches\b", re.I)'),
    ("orig20", "10c compat: Test-Json not detected", COMPAT, '"test-json": "Test-Json requires PowerShell 6.1+",', '"never": "Test-Json requires PowerShell 6.1+",'),
    ("orig20", "10d compat: utf8NoBOM encoding not detected", COMPAT, r'(re.compile(r"\s-Encoding\s+utf8(NoBOM|BOM)\b", re.I)', r'(re.compile(r"\s-Encoding\s+NeverMatches\b", re.I)'),
    ("orig20", "11a reliability: a comment in the catch no longer lowers severity", REL, 'if catch["hasComment"]:\n                severity = _lower(severity)', "if False:\n                severity = _lower(severity)"),
    ("orig20", "11b reliability: a typed catch no longer lowers severity", REL, 'if catch["types"]:\n                severity = _lower(severity)', "if False:\n                severity = _lower(severity)"),
    ("orig20", "12 JWL102: repeated reads always low", PERF, 'severity="medium" if same >= 2 or len(rows) >= 5 else "low",', 'severity="low",'),
    ("orig20", "13 JWL103: leaking Paint brushes not high", PERF, 'sev = "low" if disposed else ("high" if event == "Add_Paint" else "medium")', 'sev = "low" if disposed else "medium"'),
    ("orig20", "14 JWL104: unguarded compile not medium", PERF, 'severity="low" if guarded else "medium",', 'severity="low",'),
    ("orig20", "15a JWL105: waits in loops not medium", PERF, '        return "medium" if loop else "low"', '        return "low"'),
    ("orig20", "15b JWL105: web calls in UI handlers not medium", PERF, '"medium" if _is_ui_handler(ctx, c["h"]) else "low"', '"low"'),
    ("orig20", "16 tick reachability: depth limit removed", PERF, "        if depth >= max_depth:\n", "        if depth >= 99:\n"),
    ("orig20", "17 dead code: textual mentions ignored", GR, "        if mentions > 0:", "        if False:"),
    ("orig20", "18 areas: function patterns must match at the start of the name", AREAS, "if any(r.search(name) for r in a.fn_res):", "if any(r.match(name) for r in a.fn_res):"),
    ("orig20", "19 report: empty-function guard removed", MD, "    if funcs:\n        biggest = max(funcs, key=lambda f: f.loc)", "    if True:\n        biggest = max(funcs, key=lambda f: f.loc)"),
    ("orig20", "20a extractor cache: key ignores the script content", EXT, "    h.update(sha256_file(target).encode())\n", ""),
    ("orig20", "20b extractor cache: key ignores the extractor version", EXT, "    h.update(sha256_file(EXTRACTOR).encode())\n", ""),
    ("orig20", "20c extractor cache: key ignores parse-only vs full", EXT, '    h.update(f"{mode}:{host}".encode())', '    h.update(f"{host}".encode())'),
    ("orig20", "20d extractor cache: key ignores the host", EXT, '    h.update(f"{mode}:{host}".encode())', '    h.update(f"{mode}".encode())'),
    # ======================= Stage 3: robustness and CLI =============================================================
    ("stage3", "cli: existing analysis is overwritten without --overwrite", CLI, 'if (out_dir / "analysis.json").exists() and not args.overwrite:', "if False:"),
    ("stage3", "cli: --strict does not exit 3", CLI, "        if args.strict:\n            return 3", "        if False:\n            return 3"),
    ("stage3", "cli: unknown rule ids accepted", CLI, "                if unknown:", "                if False:"),
    ("stage3", "cli: parse-error warning not printed", CLI, '    if s["parse_errors"]:\n        print(', '    if False:\n        print('),
    ("stage3", "cli: --fail-on ignored", CLI, "    if args.fail_on and any(", "    if False and any("),
    ("stage3", "safety: output next to the script allowed", SAFE, "    if out_dir == target.parent:", "    if False:"),
    ("stage3", "extract: missing host not reported clearly", EXT, "        except FileNotFoundError as e:", "        except KeyError as e:"),
    ("stage3", "extract: timeout not reported clearly", EXT, "        except subprocess.TimeoutExpired as e:", "        except KeyError as e:"),
    ("stage3", "extract: corrupt cache entry crashes", EXT, "            except (OSError, ValueError):", "            except KeyError:"),
    ("stage3", "extract: explicit --pwsh path not validated", EXT, "        return shutil.which(explicit)", "        return explicit"),
    ("stage3", "compare: findings on one line collide", CMP, "        out[(*k, seen[k])] = f", "        out[k] = f"),
    ("stage3", "compare: severity changes not detected", CMP, 'if k in nm and om[k]["severity"] != nm[k]["severity"]]', 'if k in nm and False]'),
    ("stage3", "compare: member names truncated at trailing digits", CMP, 'sorted(n for n, _ in fb - fa)', 'sorted(n.rstrip("0123456789") for n, _ in fb - fa)'),
    ("stage3", "compare: area moves not reported", CMP, 'if k in na and oa[k] != na[k]]', 'if k in na and False]'),
    ("stage3", "report: parse-error banner removed", MD, "    if ctx.parse_errors:\n        add(f\"> **Warning:", "    if False:\n        add(f\"> **Warning:"),
    ("stage3", "graph: Invoke-Expression not counted as dynamic", GR, '        if c.get("dynamic") or c["name"].lower() in ("invoke-expression", "iex"):', '        if c.get("dynamic"):'),
    ("stage3", "areas.toml: Hand matches Handle/Handler again", AREAS_TOML, "fn_patterns = ['Hand(?!le)', 'Alert']", "fn_patterns = ['Hand', 'Alert']"),
    # ======================= Stage 3: extractor facts ===============================================================
    ("stage3", "extractor: memberCalls omitted", X, "        if ($memberCallSeen.Add((", "        if ($false -and $memberCallSeen.Add(("),
    ("stage3", "extractor: memberCalls not de-duplicated", X, "if ($memberCallSeen.Add((", "if ($true -or $memberCallSeen.Add(("),
    ("stage3", "extractor: memberCalls include Add_ registrations", X, "    if ($mn -notmatch '^[Aa]dd_') {\n        $moff", "    if ($true) {\n        $moff"),
    ("stage3", "extractor: memberCalls never marked as inside a catch", X, "                    ic     = [int](Test-InCatch $m)", "                    ic     = 0"),
    ("stage3", "extractor: schema number not bumped", X, "        schema            = 4", "        schema            = 3"),
    # ======================= Stage 3: reliability classification ====================================================
    ("stage3", "reliability: helper unknown calls not propagated", REL, "            if hidden:\n                category, tier, top", "            if False:\n                category, tier, top"),
    ("stage3", "reliability: unknown propagation limited to 0 hops", REL, "                if depth < 2:\n                    out += self.hidden_unknowns", "                if depth < 0:\n                    out += self.hidden_unknowns"),
    ("stage3", "reliability: unknown propagation unlimited", REL, "                if depth < 2:\n                    out += self.hidden_unknowns", "                if depth < 99:\n                    out += self.hidden_unknowns"),
    ("stage3", "reliability: unknown members in helpers ignored", REL, "        for m in self.ctx.member_calls:\n            if m[\"fn\"] == idx", "        for m in []:\n            if m[\"fn\"] == idx"),
    ("stage3", "reliability: unknown calls in catch blocks counted", REL, '            if c.get("ic") or _any(self.cfg.loggers, c["name"]) or _any(self.cfg.surfaces, c["name"]):\n                continue\n            callee = self._callee.get(', '            if False:\n                continue\n            callee = self._callee.get('),
    ("stage3", "reliability: unknown commands in helpers ignored", REL, '            if e and e.kind == "unknown":\n                out.append(f"{name}: {c[\'name\']}")', '            if False:\n                out.append(f"{name}: {c[\'name\']}")'),
    ("stage3", "reliability: confirmed action reported as name-only never", REL, '        if top is not None and top.strength == "name":\n            return "name-only"', "        if False:\n            return \"name-only\""),
    ("stage3", "reliability: dynamic OBS request reported as confirmed", REL, '        if top is not None and "<dynamic" in top.source:', "        if False:"),
    ("stage3", "reliability: heuristics reported as confirmed", REL, '        if category in ("network-probe", "ui-automation-read", "internal-call"):\n            return "inferred"', '        if False:\n            return "inferred"'),
    ("stage3", "reliability: unclassified not reported as uncertain", REL, '        if category == "unclassified":\n            return "uncertain"', '        if False:\n            return "uncertain"'),
    ("stage3", "vocabulary: file writes not recognised", CFG, "file_write = ['WriteAllText', 'WriteAllBytes', 'WriteAllLines', 'AppendAllText', 'AppendAllLines', 'Move', 'Delete', 'ExtractToFile', 'ExtractToDirectory', 'CreateDirectory']", "file_write = ['NeverMatches']"),
    ("stage3", "vocabulary: file reads not recognised", CFG, "file_read = ['ReadAllText', 'ReadAllBytes', 'ReadAllLines', 'OpenRead']", "file_read = ['NeverMatches']"),
    ("stage3", "vocabulary: path helpers not benign", CFG, "'GetFileNameWithoutExtension', 'GetFileName', 'GetExtension', 'GetDirectoryName', 'GetFullPath', 'Combine']", "'NeverMatches']"),
    ("stage3", "vocabulary: pure lookups not benign", CFG, "pure_lookup = [\n    'NewGuid', 'GetTimestamp',", "pure_lookup = [\n    'NeverMatches', 'GetTimestamp',"),
    ("stage3", "vocabulary: pure_lookup list ignored by the loader", REL, '        self.m["benign"] |= self.m.pop("pure_lookup", set())', '        self.m.pop("pure_lookup", None)'),
    ("stage3", "vocabulary: I/O member (Flush) treated as harmless", CFG, "'AddArgument', 'AddScript',", "'AddArgument', 'Flush', 'AddScript',"),
    ("stage3", "JWL001: operator-visibility caveat dropped", EC, 'if r["redundant"] else {}', "if False else {}"),
    ("stage3", "JWL001: confidence not recorded", EC, 'confidence=r["confidence"],', "confidence=None,"),
    ("stage3", "JWL010: operator-visibility caveat dropped", OBS, 'if d == "logged" else {}', "if False else {}"),
    ("stage3", "JWL010: dynamic request reported as confirmed", OBS, '    if request.startswith("<dynamic") or any(', "    if any("),
    ("stage3", "JWL010: depth-limited trace reported as confirmed", OBS, 'or any(t["kind"] == "propagates" for t in terminals):', "or False:"),
    ("stage3", "JWL010: unrecognised handling reported as confirmed", OBS, '    if disposition == "handled-other":\n        return "uncertain"', '    if False:\n        return "uncertain"'),
    # ======================= Stage 3: review lists ==================================================================
    ("stage3", "review: unclassified catches not listed for investigation", ANA, '        if f.category == "unclassified"\n        or (', '        if False\n        or ('),
    ("stage3", "review: name-only / inferred findings not listed", ANA, 'or (f.severity in ("high", "medium") and f.confidence in ("name-only", "inferred", "uncertain"))', "or False"),
    ("stage3", "review: unconfirmed highs counted as confirmed", ANA, '"high_confirmed": [row(f) for f in high if f.confidence == "confirmed"],', '"high_confirmed": [row(f) for f in high],'),
    ("stage3", "review: other rules mixed into the reliability review", ANA, '    rel_rules = ("JWL001", "JWL002", "JWL010")', '    rel_rules = ("JWL001", "JWL002", "JWL010", "JWL004")'),
    ("stage3", "report: confidence section removed", MD, '    if review:\n        add("### How much to trust', '    if False:\n        add("### How much to trust'),
]
