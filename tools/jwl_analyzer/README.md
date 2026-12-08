# JWL Assistant Code Analyzer

A standalone, **read-only** Python development tool that analyzes the JWL Assistant PowerShell script and writes reports. It never modifies the script, and Python is not a runtime dependency of JWL Assistant.

## Requirements

- Python 3.11+ (standard library only; `pytest` for tests)
- PowerShell 7+ (`pwsh`) as the primary parser (uses the real PowerShell AST; the target is parsed, never executed)
- Windows PowerShell 5.1 (`powershell.exe`) only for the optional `--compat51` pass

## Usage

Run from `tools/jwl_analyzer`:

```powershell
python -m jwl_analyzer "..\..\JWL+OBS Assistant v7.1.0.ps1"
python -m jwl_analyzer "..\..\JWL+OBS Assistant v7.1.0.ps1" --compat51 --module xr_mixer
python -m jwl_analyzer <file> --module "Show-Zoom*,Start-Zoom*" --rules JWL001,JWL004 --min-severity medium
```

Reports go to `tools/jwl_analyzer/reports/<file name>/` by default (`--out` to change):

| File | Content |
| --- | --- |
| `report.md` | Human-readable report |
| `analysis.json` | Everything: functions, areas, dependencies, variables, dead code, performance, findings |
| `findings.json` | Findings only |
| `refactor-<module>.md/.json` | Refactoring-safety report per `--module` |

Run tests with `python -m pytest`.

Options worth knowing: `--overwrite` (a report directory that already holds an `analysis.json` is refused otherwise, so earlier reports are preserved), `--strict` (exit 3 when the script has parse errors, because the analysis is then partial), `--fail-on <severity>` (exit 1), `--no-cache`. Exit codes: 0 ok, 1 `--fail-on` hit, 2 usage/safety error (unknown rule id, bad `--pwsh`, refused output directory), 3 parse errors with `--strict`.

## Read-only guarantees

- The target is opened with read-only file access; there is no write/fix option.
- The target's SHA-256 is recorded before and re-verified after analysis (shown in the report).
- Output may not be written into the target's own directory.
- The extractor only calls `[Parser]::ParseFile`; no dot-sourcing or `Invoke-Expression`.

## What it analyzes

- **Functional areas** (`jwl_analyzer/areas.toml`): functions and variables are grouped by feature (OBS, Zoom, XR mixer, camera/AF, OCR, ...). Edit the patterns to refine boundaries.
- **Function dependencies**: call graph, cross-area call matrix, cycles, dead-code candidates with confidence.
- **Shared variables**: single-owner vs shared, cross-area, multiple assigners, initialized-then-modified-elsewhere.
- **Refactoring safety** (`--module`): functions that move together, external callers, external dependencies, shared variables/UI controls, event handlers, disposable objects created vs disposed.

## Rules

| ID | Description |
| --- | --- |
| JWL001 | Empty catch. Judged by what the `try` does (OBS action, mixer send, file write, probe, UI refresh, cleanup, ...) and by whether callees already log; see "Reliability model" |
| JWL002 | Catch that only returns a default value (`return $false`, `$null`, `@()`, `continue`); same evidence as JWL001 |
| JWL003 | Function defined more than once in the same scope. Judged by body hash, guards and execution order: identical = low, guarded fallback = info, differing = medium, used by an earlier top-level call = high. Copies inside a runspace are not duplicates |
| JWL004 | `Start-Sleep` / `DoEvents` / `Thread.Sleep` by thread context. Sleeps inside runspace scriptblocks are `background` (info) |
| JWL005 | Windows PowerShell 5.1 compatibility (parse errors with `--compat51`, plus runtime-only constructs) |
| JWL008 | TODO / FIXME / HACK comments |
| JWL009 | Function shadows a built-in cmdlet |
| JWL010 | How a failure of an OBS request is handled: `logged`, `lost` (swallowed) or `uncaught`, traced outward through callers, with severity from what the request changes |
| JWL101 | Expensive operation in a UI handler or timer-tick path |
| JWL102 | Repeated file/registry reads in one function |
| JWL103 | GDI object created in a hot path without Dispose |
| JWL104 | `Add-Type` compiles C# at runtime |
| JWL105 | Synchronous waits, web calls without timeouts |

Findings are **investigation candidates**, not defects. Add a rule by creating a function decorated with `@rule("JWLxxx", "title")` in `jwl_analyzer/rules/`; it is discovered automatically.

## Reliability model (v0.3)

The question is **handled and logged, or silently lost?** Configuration is in `jwl_analyzer/reliability.toml`.

- **Catch kinds:** `logs` (calls a logger such as `Log`), `surfaces` (shows the operator), `rethrows`, `empty`, `default` (only returns a value), `other`. `Write-Host`/`Write-Warning` are not loggers: the app has no console.
- **Function failure modes**, propagated through the call graph: `throws` (an exception reaches the caller; e.g. `Invoke-ObsRequest`), `logs` (a whole-body try/catch logs), `swallows` (a whole-body catch neither logs nor rethrows), `partial`, `unguarded`.
- **What would be lost** is read from the `try` body: OBS requests (typed by request name: live-output / persistent / other-action / query), mixer sends, network sends, file writes, process control, UI Automation actions, probes, UI refreshes, cleanup. Evidence comes from code first; a function name alone is weaker evidence and is marked as such.
- **Severity is lowered only with evidence that is printed in the finding:** every state-changing callee already logs (`info`), a request/reply probe, a documented or typed catch, or a name-only action. It is raised for several silent actions sharing one `try` and for exit/shutdown functions.
- Calls inside `catch` blocks, and logger calls, are not counted as effects of their callers.

### Confidence, unknown calls and visibility (v0.4)

- **Every JWL001/JWL002/JWL010 finding carries a `confidence`:** `confirmed` (a primitive is visible in the code), `inferred` (a heuristic such as a probe, a helper-only `try`, a dynamic OBS request type such as `<dynamic .Stop>`, or a failure trace that hit its depth limit), `name-only` (action inferred from a function name; never above medium) or `uncertain` (calls the analyzer does not recognise). The report and `analysis.json` (`reliability.review`) separate confirmed highs from unconfirmed ones.
- **Unfamiliar calls are never treated as harmless.** A `try` that only calls helper functions is `internal-call` only if no helper (checked two calls deep, ignoring the helpers' own catch blocks) makes a command or .NET member call the vocabulary does not know; otherwise it is `unclassified` (medium, kept visible and listed under *Needs manual investigation*). To classify a call, add it to `reliability.toml`: `[members] file_write` / `file_read` / `pure_lookup`, `[builtins]`. `pure_lookup` is for members that only compute or look something up in memory; anything with I/O or a side effect (`Flush`, `WriteLine`, `LoadFrom`, `BeginInvoke`, ...) stays unclassified.
- **Logged is not visible.** A failure counted as logged is only known to reach `Log`/`Write-ThrottledLog`. Whether an operator ever reads that log is not verified, so such findings carry `operator_visibility: unverified`.

## Architecture analysis (v0.5)

```powershell
python -m jwl_analyzer.arch_cli "..\..\JWL+OBS Assistant v7.1.0.ps1" --out reports\stage4_v0.5.0
```

Read-only (the target's SHA-256 is verified after the run; the output directory must be new unless `--overwrite`). It answers: *what really belongs to XR and to Zoom, how do they touch OBS and the main application, and what would moving them involve?* It writes `architecture.json`, `architecture_report.md`, `plan_XR_Mixer.md`, `plan_Zoom.md` and `dependency_diagram.md`. Nothing is moved or changed.

- **Evidence, not names** (`components.toml`, `components.py`). Name patterns only nominate candidates. A function is **core** when its own code touches the component's real boundary (OSC messages and the UDP socket for XR; the `Zoom Meeting` window, the Zoom process or the `zoommtg://` scheme for Zoom), **support** when it is tied to such code by calls, state or the component's settings section, and **name-only** when only its name matches (listed, never assumed). A reference to the endpoint setting (`Cfg.XR.MixerIP`) is *config*, not transport, so a settings dialog does not become XR code. One mention of the boundary in an unrelated function is **incidental**.
- **Variable ownership** follows who *writes* a variable from functions and handlers. Top-level initialisation never makes the main application an owner. Variables written by ordinary application code as well (form, configuration, theme, status bar) are infrastructure and create no component-to-component edge.
- **Top-level handlers** join a component only when the evidence is one-sided (touches only that component, or at least 8 evidence lines and 4x any other) and the handler does not orchestrate several unrelated features. Others stay in the main application.
- **Dependencies** between XR, Zoom and OBS count calls, owned variables and settings sections. Textual mentions are listed but are not dependencies. OBS-to-XR calls are reported as `exact` (the caller is OBS code) or `adjacent` (an OBS call within 12 lines, a sequence to verify).
- **Plans** list functions to move (with a movability grade), those to retain, interface functions, variables, initialisation and shutdown order, timers, runspaces, risks, extraction order (leaves first) and regression tests.

Limits: dynamic calls and `AddScript` strings are not followed; variables inside runspace scripts are separate from session variables; whether a dot-sourced file loads inside the ps2exe-compiled application cannot be shown statically.

## Testing

```powershell
python -m pytest                       # Python tests, plus the Pester suite through tests/test_pester.py, plus the real-script validation (about a minute)
python -m pytest -m "not real_script"  # without the real-script validation
python -m pytest --cov=jwl_analyzer --cov-report=term-missing   # line coverage
pwsh -Command "Import-Module Pester -RequiredVersion 6.2.0; Invoke-Pester -Path tests\Extractor.Tests.ps1"
python mutation_check.py               # applies deliberate bugs to a temp copy (4 in parallel); every mutant must be caught for the intended reason
python mutation_check.py orig20 stage3 # only these groups (stage1, stage2, orig20, stage3); --match TEXT selects by description
python integrity.py verify             # preserved report folders and the app script still match reports/integrity_manifest.json
```

`tests/test_real_script.py` and `tests/test_real_architecture.py` run the complete JWL Assistant script (twice, with different hash seeds) and check that the outputs are byte-identical, that the script's SHA-256, size, mtime and directory are unchanged, that there are no parse errors under PowerShell 7 and 5.1, and (while the script's SHA-256 matches the pinned one) exact counts and key findings. They are skipped when the script is absent.

### Mutation checks

`mutation_check.py` never touches this tree or the JWL Assistant script. It runs the suite **without stopping at the first failure** and records every failing test. A mutant counts as `caught` only if

1. the unmutated copy passes and is the copy under test,
2. the mutant is not broken (no import/collection errors, and fewer than 60% of tests fail), and
3. at least one of the tests listed for it in `mutation_expect.json` fails, so the test meant to detect that behaviour is the one that failed.

Other statuses: `caught-unverified` (a test fails but no expectation is recorded), `WRONG-REASON`, `INVALID`, `SURVIVED` (no test covers the behaviour), `NOT-APPLIED`. Exit status is 1 unless every mutant is `caught`. `--json FILE` writes the failing tests per mutant. Mutants live in `mutation_check.py` (Stages 1-2), `mutation_stage3.py` (the 20 first-run survivors, ported, and Stage 3) and `mutation_stage4.py` (the architecture analysis).

- **Runspace scriptblocks** (`AddScript({...})`, `AddScript($var)`, `AddScript($var.ToString())`, `Start-Job`, and wrapper functions such as `Invoke-Bounded` that forward a scriptblock parameter to `AddScript`) run in a separate runspace. Blocks added to the same `$ps` share one runspace. Session variables and functions are not visible there, so calls and `$script:` references inside them are not dependencies of the host function.
- **Event handlers** (`Add_*`, `Register-ObjectEvent -Action`) run later in this session. The call graph keeps their calls as dependencies, but startup and timer-tick reachability follow only *immediate* calls.
- **Add-Type** calls are classified (`typedef`, `member`, positional compile, or assembly load) and tiered by when they run: `startup`, `startup-conditional`, `fallback-on-error`, `background-runspace`, `after-main-loop`, and so on.

## Comparing runs

```powershell
python -m jwl_analyzer.compare reports\baseline_v0.1.0 reports\stage1_v0.2.0 --out reports\stage1_v0.2.0\comparison.md
```

Lists every finding whose severity changed, was removed or was added (findings sharing a line are matched individually), plus area, startup and module-boundary differences.

## Limitations

- Dynamic invocation (`& $name`, strings passed to handlers) can hide calls; dead-code results carry a confidence level.
- Variable tracking covers `$script:`/`$global:` and unscoped variables assigned at script top level; `Set-Variable` is not tracked.
- Performance rules are static heuristics; confirm with a profiler.
- Code inside here-strings (embedded C#/scripts) is classified but not parsed.
- `?.` / `?[]` are valid Windows PowerShell 5.1 syntax with a different meaning (`$a?` is a variable name), so the 5.1 parse pass cannot flag them.
- Unknown-call propagation looks two calls deep; an unfamiliar call three or more calls below a `try` is not seen.
- A send to the mixer cannot be told apart from a write, and `-ErrorAction SilentlyContinue` / non-terminating errors are not modelled.
