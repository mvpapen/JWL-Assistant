"""Mutation check for the analyzer's own test suite.

For each mutant, a deliberate bug is applied to a TEMP COPY of the analyzer (never to this tree and never
to the JWL Assistant script) and the whole suite (minus the slow real-script tests) is run WITHOUT stopping
at the first failure, so every failing test is recorded. A mutant is only "caught" when:

  * the unmutated copy passes and is the copy under test,
  * the mutant is not broken (no collection/import errors, and it does not fail most of the suite), and
  * at least one failing test is one of those recorded in mutation_expect.json for that mutant, i.e. the test
    that is meant to detect that behaviour is the one that fails (the intended reason).

Statuses: caught, caught-unverified (a test fails but no expectation is recorded), WRONG-REASON (tests fail,
but none of the intended ones), INVALID (broken mutant), SURVIVED (suite passes), NOT-APPLIED (the text to
mutate is no longer in the file).

    python mutation_check.py                      # all mutants, 4 in parallel
    python mutation_check.py orig20 stage3        # only these groups
    python mutation_check.py --json out.json      # also write the failing tests per mutant
    python mutation_check.py --list

Exit status is 1 unless every mutant is `caught`.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TMP = Path(tempfile.gettempdir()) / "jwl_mutants"

X = "jwl_analyzer/extract_ast.ps1"
CTX = "jwl_analyzer/context.py"
GR = "jwl_analyzer/graph.py"
REL = "jwl_analyzer/reliability.py"
OBS = "jwl_analyzer/rules/obs_reliability.py"
EC = "jwl_analyzer/rules/empty_catch.py"
CFG = "jwl_analyzer/reliability.toml"

# (group, description, file, old text, new text)
MUTANTS: list[tuple[str, str, str, str, str]] = [
    # ---- Stage 1: runspace scope, immediate vs deferred calls, duplicates, Add-Type, areas ----------------
    ("stage1", "extractor: `AddScript($var)` no longer traced", X, "if ($x -is [VariableExpressionAst]) {\n        $name = $x.VariablePath.UserPath.ToLowerInvariant()", "if ($false) {\n        $name = $x.VariablePath.UserPath.ToLowerInvariant()"),
    ("stage1", "extractor: every AddScript gets its own runspace group", X, "$gkey = if ($receiver -is [VariableExpressionAst])", "$gkey = if ($false)"),
    ("stage1", "extractor: wrapper functions not detected", X, "if ($r.Param) { $wrapperFns[$r.Param.ToLowerInvariant()] = $true; continue }", "if ($r.Param) { continue }"),
    ("stage1", "extractor: positional Add-Type treated as unknown", X, "$kind = if ($isBareName) { 'assembly' } else { 'positional' }", "$kind = 'unknown'"),
    ("stage1", "extractor: call conditionality flag always 0", X, "cd   = Get-CondFlag $c", "cd   = 0"),
    ("stage1", "extractor: function body hash constant", X, "bodyHash    = Get-BodyHash $f", "bodyHash    = 'x'"),
    ("stage1", "context: runspace-local functions visible everywhere", CTX, "            if f.rs != want_rs:\n                continue", "            pass"),
    ("stage1", "context: guarded fallback never recognised", CTX, "        if not any(pat.search(c) for c in f.conds):\n            return False", "        return False"),
    ("stage1", "context: runspace variable refs counted as shared state", CTX, "                if not include_runspace:", "                if False:"),
    ("stage1", "context: area inference accepts any share", CTX, "INFER_MIN_SHARE = 0.4", "INFER_MIN_SHARE = 0.0"),
    ("stage1", "context: area inference needs only one reference", CTX, "INFER_MIN_REFS = 3", "INFER_MIN_REFS = 1"),
    ("stage1", "graph: deferred calls counted as immediate", GR, '        if c["h"] < 0:\n            g.imm_edges[caller][callee] += 1', '        if True:\n            g.imm_edges[caller][callee] += 1'),
    ("stage1", "graph: runspace calls become host dependencies", GR, "        if in_runspace:\n            g.runspace_local_calls += 1", "        if False:\n            g.runspace_local_calls += 1"),
    ("stage1", "graph: shadowed definitions reported as dead", GR, "        if len(siblings) > 1 and f.idx != siblings[-1]:\n            continue", "        pass"),
    ("stage1", "JWL003: used-between check disabled", "jwl_analyzer/rules/markers.py", "if f.parent is None and f.rs < 0:", "if False:"),
    ("stage1", "JWL003: identical bodies reported as different", "jwl_analyzer/rules/markers.py", "identical = f.body_hash == active.body_hash\n            used_between", "identical = False\n            used_between"),
    ("stage1", "JWL004: runspace sleeps treated as UI-thread", "jwl_analyzer/rules/ui_blocking.py", '    if kind == "runspace":\n        return "background"', '    if False:\n        return "background"'),
    ("stage1", "perf: type-exists guards count as real conditions", "jwl_analyzer/rules/perf.py", 'real_conds = [x for x in cx.get("conds", []) if not TYPE_GUARD_RE.search(x)]', 'real_conds = list(cx.get("conds", []))'),
    ("stage1", "perf: catch fallback not recognised", "jwl_analyzer/rules/perf.py", 'if cx.get("inCatch"):', "if False:"),
    ("stage1", "perf: code after the main loop counted as startup", "jwl_analyzer/rules/perf.py", 'if ctx.main_loop_line is not None and c["line"] >= ctx.main_loop_line:\n            return "after-main-loop"', "pass"),
    ("stage1", "perf: positional compiles ignored", "jwl_analyzer/rules/perf.py", 'COMPILE_KINDS = {"typedef", "member", "positional"}', 'COMPILE_KINDS = {"typedef", "member"}'),
    # ---- Stage 2: extractor facts (PowerShell) --------------------------------------------------------------
    ("stage2", "extractor: no call is ever attributed to a try", X, "            return [int]$tryIdByOffset[$p.Extent.StartOffset]", "            return -1"),
    ("stage2", "extractor: try/finally with no catch counted as protection", X, "$p.CatchClauses.Count -gt 0 -and [object]::ReferenceEquals", "[object]::ReferenceEquals"),
    ("stage2", "extractor: handler scriptblock does not stop the try search", X, "if ($tn -eq 'FunctionDefinitionAst' -or $tn -eq 'ScriptBlockExpressionAst') { return -1 }", "if ($tn -eq 'FunctionDefinitionAst') { return -1 }"),
    ("stage2", "extractor: a typed catch is treated as catching everything", X, "if ($types.Count -eq 0 -or ($types | Where-Object", "if ($true -or ($types | Where-Object"),
    ("stage2", "extractor: calls in catch blocks not flagged", X, "ic   = [int](Test-InCatch $c)", "ic   = 0"),
    ("stage2", "extractor: rethrow not recognised as in-catch", X, "inCatch = Test-InCatch $th", "inCatch = $false"),
    ("stage2", "extractor: empty @() return not seen as a default value", X, "if ($x -is [ArrayExpressionAst]) { return ($x.SubExpression.Statements.Count -eq 0) }", ""),
    ("stage2", "extractor: catch rethrow not recorded", X, "$cthrow = ($cc.Body.FindAll({ param($x) $x -is [ThrowStatementAst] }, $false).Count -gt 0)", "$cthrow = $false"),
    ("stage2", "extractor: whole-body try never recognised", X, "$fnTop = $true; $fnStmts = $nb.Statements.Count", "$fnTop = $false; $fnStmts = 0"),
    ("stage2", "extractor: property assignments not counted", X, "if ($atr -ge 0) { $tryPropSets[$atr] = 1 + [int]$tryPropSets[$atr] }", ""),
    # ---- Stage 2: catch kinds, try dispositions, function failure modes ----------------------------------------
    ("stage2", "catch_kind: logger calls not recognised", REL, "        if any(_any(self.cfg.loggers, c) for c in cmds):\n            return LOGS", "        if False:\n            return LOGS"),
    ("stage2", "try_disposition: typed-only catch counted as handling everything", REL, '        if not t["catchAll"]:\n            return PARTIAL', "        if False:\n            return PARTIAL"),
    ("stage2", "try_disposition: a catch that logs is not 'logged'", REL, "        if any(k in (LOGS, SURFACES) for k in kinds):\n            return LOGGED", "        if False:\n            return LOGGED"),
    ("stage2", "try_disposition: rethrow not recognised", REL, "        if RETHROWS in kinds:\n            return RETHROWN", "        if False:\n            return RETHROWN"),
    ("stage2", "failure modes: exceptions do not propagate through callers", REL, 'if c["fn"] not in throws and callee in throws and self._escapes(c["tr"]):', 'if False:'),
    ("stage2", "failure modes: whole-body test ignores the single-statement rule", REL, 't.get("fnStmts") == 1 or span >= 0.6 * body', "span >= 0.6 * body"),
    ("stage2", "failure modes: a logging whole-body catch reported as swallowing", REL, '            if d == LOGGED:\n                modes[f.idx] = FnMode("logs"', '            if False:\n                modes[f.idx] = FnMode("logs"'),
    ("stage2", "failure modes: origin mode ignores the enclosing try", REL, '        if tr < 0:\n            return "throws"\n        return {LOGGED', '        if True:\n            return "throws"\n        return {LOGGED'),
    # ---- Stage 2: effects and categories ------------------------------------------------------------------------
    ("stage2", "effects: logger calls count as effects (Log writes a file)", REL, "        if _any(self.cfg.loggers, name) or _any(self.cfg.surfaces, name):\n            return None  # logging is the handler", "        if False:\n            return None  # logging is the handler"),
    ("stage2", "effects: calls inside catch blocks count as the callee's effect", REL, 'if c.get("ic") or _any(self.cfg.loggers, c["name"]) or _any(self.cfg.surfaces, c["name"]):', 'if _any(self.cfg.loggers, c["name"]) or _any(self.cfg.surfaces, c["name"]):'),
    ("stage2", "effects: SendKeys counted as a network send", REL, 'if "sendkeys" in target.lower() or "sendkeys" in src.lower():', "if False:"),
    ("stage2", "effects: read-style callees counted as actions", REL, 'verb in ("get", "test", "find", "read", "resolve", "scan", "discover", "check") or READ_NAME_RE.search(f.name)', "False"),
    ("stage2", "category: request/response probe not recognised", REL, "        if probe and not (kinds & strong_actions):", "        if False:"),
    ("stage2", "category: send inside a find-style function not a probe", REL, 'elif category == "network-action" and owner_verb in ("find", "test", "get", "scan", "discover", "check", "probe"):', "elif False:"),
    ("stage2", "category: UI Automation reads not recognised", REL, "        if uia_read and category in", "        if False and category in"),
    ("stage2", "category: helper-only try reported as pure-expression", REL, "            elif helpers:", "            elif False:"),
    ("stage2", "category: unrecognised member calls reported as pure-expression", REL, "            elif unrecognised:", "            elif False:"),
    ("stage2", "severity: mixer action downgraded", REL, '            "mixer-action": "high",', '            "mixer-action": "medium",'),
    ("stage2", "severity: obs live-output downgraded", REL, 'return "medium" if tier in ("other-action", None) else "high"', 'return "medium"'),
    # ---- Stage 2: evidence-based downgrades and escalations ---------------------------------------------------------
    ("stage2", "downgrade: callee that logs no longer makes the catch redundant", REL, '        if logged_actions and not unlogged_actions and "unknown" not in kinds:', "        if False:"),
    ("stage2", "downgrade: documented catch not lowered", REL, '            if catch["hasComment"]:', "            if False:"),
    ("stage2", "downgrade: typed catch not lowered", REL, '            if catch["types"]:', "            if False:"),
    ("stage2", "downgrade: name-only action not marked", REL, 'if category in ACTION_KINDS and severity == "high" and not any(', 'if False and not any('),
    ("stage2", "escalation: batch of silent actions not escalated", REL, '            if len(unlogged_actions) >= 2 and category not in ("network-probe",):', "            if False:"),
    ("stage2", "escalation: exit-path function not escalated", REL, 'if t["fn"] >= 0 and _any(self.cfg.critical, owner) and category in', 'if False and category in'),
    ("stage2", "config: request tier for persistent OBS settings removed", CFG, "  '^(SetCurrentSceneTransition|SetCurrentSceneTransitionDuration|SetCurrentSceneTransitionSettings)$',", "  '^NEVERMATCHES$',"),
    ("stage2", "config: dynamic Stop member not treated as an action", CFG, "dynamic_action_members = ['Stop', 'Start', 'Toggle', 'Set']", "dynamic_action_members = []"),
    # ---- Stage 2: rules --------------------------------------------------------------------------------------------------
    ("stage2", "JWL002: default-value catches not reported", EC, 'lambda c: c["trivial"], "Default-value"', 'lambda c: False, "Default-value"'),
    ("stage2", "JWL010: failure not traced through callers", REL, "        return self._escape(c[\"fn\"], depth, path, c[\"line\"])\n\n    def _escape", "        return [Terminal('propagates', c['line'], owner)]\n\n    def _escape"),
    ("stage2", "JWL010: handler escape not recognised", REL, '"uncaught-runspace" if ctx.handler_kind(c["h"]) == "runspace" else "uncaught-handler"', '"logged"'),
    ("stage2", "JWL010: logged requests not downgraded to info", OBS, '    if disposition == "logged":\n        return "info"', "    if False:\n        return 'info'"),
    ("stage2", "JWL010: exit path not escalated", OBS, "    if critical and tier != \"query\":\n        sev = _raise(sev)", "    if False:\n        sev = _raise(sev)"),
    ("stage2", "JWL010: batch of OBS actions not escalated", OBS, '    if batch >= 2 and tier != "query":', "    if False:"),
]

from mutation_stage3 import MUTANTS3  # noqa: E402
from mutation_stage4 import MUTANTS4  # noqa: E402

MUTANTS += MUTANTS3 + MUTANTS4


def _force(func, path, _exc):
    os.chmod(path, stat.S_IWRITE)
    func(path)


def _rm(path: Path) -> None:
    if path.exists():
        shutil.rmtree(path, onexc=_force)


EXPECT_FILE = ROOT / "mutation_expect.json"
SUMMARY_RE = re.compile(r"(?:(\d+) failed)?[, ]*(?:(\d+) passed)?")
PYTEST_ARGS = ["-q", "-p", "no:cacheprovider", "-m", "not real_script", "--tb=no", "-rfE"]
INVALID_FRACTION = 0.6  # a mutant that breaks this share of the suite is a broken mutant, not a caught one


def load_expect() -> dict[str, list[str]]:
    """description -> substrings; at least one failing test id must contain one of them (the intended reason)."""
    if EXPECT_FILE.exists():
        return {k: v["tests"] for k, v in json.loads(EXPECT_FILE.read_text(encoding="utf-8")).items()}
    return {}


def _pytest(cwd: Path) -> tuple[int, list[str], int, int, str]:
    """(exit code, failing test ids, failed count, total count, output tail)."""
    proc = subprocess.run([sys.executable, "-m", "pytest", *PYTEST_ARGS], cwd=cwd, capture_output=True, text=True, encoding="utf-8")
    failing, errors = [], 0
    for line in proc.stdout.splitlines():
        if line.startswith("FAILED "):
            failing.append(line[7:].split(" - ")[0].strip())
        elif line.startswith("ERROR "):
            errors += 1
            failing.append("ERROR:" + line[6:].split(" - ")[0].strip())
    last = next((ln for ln in reversed(proc.stdout.splitlines()) if " passed" in ln or " failed" in ln or " error" in ln), "")
    nums = {k: int(v) for v, k in re.findall(r"(\d+) (failed|passed|error|errors|skipped|deselected)", last)}
    failed = nums.get("failed", 0) + nums.get("error", 0) + nums.get("errors", 0)
    total = failed + nums.get("passed", 0)
    return proc.returncode, failing, failed, total, (proc.stdout + proc.stderr)[-600:]


def _copy_tree(dest: Path) -> None:
    _rm(dest)
    shutil.copytree(
        ROOT,
        dest,
        copy_function=shutil.copyfile,
        ignore=shutil.ignore_patterns("reports", ".cache", "__pycache__", ".pytest_cache", ".coverage", "mutation_*.json"),
    )


def judge(rc: int, failing: list[str], failed: int, total: int, expect: list[str] | None) -> str:
    if rc == 0:
        return "SURVIVED"
    if any(f.startswith("ERROR:") for f in failing) or (total and failed / total > INVALID_FRACTION) or not failing:
        return "INVALID"  # collection/import error or most of the suite failing: the mutant is broken, not detected
    if expect is None:
        return "caught-unverified"
    return "caught" if any(e in f for f in failing for e in expect) else "WRONG-REASON"


def run_one(idx: int, mutant: tuple[str, str, str, str, str], expect: dict[str, list[str]]) -> dict:
    group, desc, rel, old, new = mutant
    work = TMP / f"m{idx}"
    _copy_tree(work)
    path = work / rel
    text = path.read_text(encoding="utf-8")
    row = {"group": group, "description": desc, "file": rel, "expect": expect.get(desc)}
    if old not in text:
        _rm(work)
        return {**row, "status": "NOT-APPLIED", "failing": [], "failed": 0, "total": 0}
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    rc, failing, failed, total, tail = _pytest(work)
    _rm(work)
    status = judge(rc, failing, failed, total, expect.get(desc))
    return {**row, "status": status, "failing": failing[:40], "failed": failed, "total": total, **({"tail": tail} if status == "INVALID" else {})}


def baseline() -> None:
    """The unmutated copy must pass, and must be the copy under test (not the original tree)."""
    work = TMP / "baseline"
    _copy_tree(work)
    where = subprocess.run([sys.executable, "-c", "import jwl_analyzer; print(jwl_analyzer.__file__)"], cwd=work, capture_output=True, text=True).stdout.strip()
    if not Path(where).resolve().is_relative_to(work.resolve()):
        raise SystemExit(f"mutants would not be tested: jwl_analyzer imports from {where}, not the mutated copy")
    rc, failing, _, _, tail = _pytest(work)
    _rm(work)
    if rc != 0:
        raise SystemExit(f"the unmutated suite does not pass:\n{failing[:10]}\n{tail}")


def run(selected: list[tuple[str, str, str, str, str]], jobs: int) -> list[dict]:
    expect = load_expect()
    TMP.mkdir(parents=True, exist_ok=True)
    baseline()
    results: list[dict | None] = [None] * len(selected)
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        futures = {pool.submit(run_one, i, m, expect): i for i, m in enumerate(selected)}
        for fut in as_completed(futures):
            i = futures[fut]
            results[i] = fut.result()
            r = results[i]
            print(f"{r['status']:<18} [{r['group']}] {r['description']} ({r['failed']}/{r['total']} failed)", flush=True)
    _rm(TMP)
    return [r for r in results if r]


def main(argv: list[str]) -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(prog="mutation_check.py", description=__doc__.split("\n\n")[0])
    ap.add_argument("groups", nargs="*", help="only mutants of these groups (stage1, stage2, orig20, stage3)")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--json", type=Path, help="write the full result (failing tests per mutant) to this file")
    ap.add_argument("--allow-unverified", action="store_true", help="do not fail on mutants without a recorded expectation")
    ap.add_argument("--match", help="only mutants whose description contains this text (repeat by using | between alternatives)")
    args = ap.parse_args(argv)
    selected = [m for m in MUTANTS if (not args.groups or m[0] in args.groups) and (not args.match or any(t in m[1] for t in args.match.split("|")))]
    if args.list:
        for g, d, *_ in selected:
            print(f"[{g}] {d}")
        return 0
    res = run(selected, args.jobs)
    if args.json:
        args.json.write_text(json.dumps(res, indent=1), encoding="utf-8")
    by = Counter(r["status"] for r in res)
    print("\n" + ", ".join(f"{k}: {v}" for k, v in sorted(by.items())) + f"  (total {len(res)})")
    bad = [r for r in res if r["status"] not in ("caught",) and not (args.allow_unverified and r["status"] == "caught-unverified")]
    for r in bad:
        print(f"  {r['status']}: [{r['group']}] {r['description']}")
        if r["status"] == "WRONG-REASON":
            print(f"      expected a failure in {r['expect']}; failing: {r['failing'][:3]}")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
