"""JWL010: how failures of OBS requests are handled.

Every call to an OBS request primitive (Invoke-ObsRequest throws when a request fails and logs nothing)
is followed outward until something handles the failure. The finding says which of these happens:

* logged       - a catch logs or shows it (properly handled)
* lost         - a catch swallows it (empty, or only returns a default): the failure disappears
* uncaught     - nothing catches it before an event handler / startup code (not logged by this script)

Severity comes from what the request changes (config: reliability.toml [obs]) and whether the code
is an exit path. Nothing is downgraded without the evidence being listed in the finding.
"""

from __future__ import annotations

from collections import defaultdict
from typing import Iterable

from ..context import AnalysisContext
from ..model import Finding
from ..reliability import ACTION_KINDS, LOGGED, SILENT, Reliability, _any, _raise
from . import rule

LOST = {"silent", "uncaught-handler", "uncaught-runspace", "no-callers"}


def summarize_terminals(terminals) -> tuple[str, list[dict]]:
    kinds = {t.kind for t in terminals}
    detail = [{"kind": t.kind, "line": t.line, "function": t.function} for t in terminals[:6]]
    if kinds & {"silent"}:
        return "lost", detail
    if kinds & {"uncaught-handler", "uncaught-runspace", "no-callers"}:
        return "uncaught", detail
    if "uncaught-top" in kinds:
        return "uncaught-at-startup", detail
    if "propagates" in kinds:
        return "uncaught", detail
    if kinds <= {"logged"}:
        return "logged", detail
    return "handled-other", detail


def obs_call_sites(ctx: AnalysisContext) -> list[dict]:
    """Every OBS request call with its tier and what happens when it fails."""
    rel: Reliability = ctx.reliability
    rows = []
    prims = rel.cfg.obs_primitives
    for c in ctx.calls:
        if c["name"].lower() not in prims:
            continue
        if ctx.runspace_group(c["h"]) is not None:
            continue  # worker runspaces have their own connection and error handling
        if ctx.owner(c["fn"]).lower() in prims:
            continue
        req, tier = rel.obs_request(c)
        disposition, terminals = summarize_terminals(rel.trace_call(c))
        owner = ctx.owner(c["fn"])
        critical = c["fn"] >= 0 and _any(rel.cfg.critical, owner)
        batch = 0
        if c["tr"] >= 0 and disposition == "lost":
            batch = sum(
                1
                for x in rel.calls_by_try.get(c["tr"], ())
                if x["name"].lower() in prims and rel.obs_request(x)[1] != "query"
            )
        sev = _severity(tier, disposition, critical, batch)
        rows.append(
            {
                "call": c,
                "request": req,
                "tier": tier,
                "disposition": disposition,
                "terminals": terminals,
                "critical": critical,
                "batch": batch,
                "severity": sev,
                "owner": owner,
            }
        )
    return rows


def _severity(tier: str, disposition: str, critical: bool, batch: int) -> str:
    base = {"live-output": "high", "persistent": "high", "other-action": "medium", "query": "low"}.get(tier, "medium")
    if disposition == "logged":
        return "info"
    if disposition == "handled-other":
        return "low"
    if disposition == "uncaught-at-startup":
        return "medium" if base == "high" else "low"
    sev = base
    if critical and tier != "query":
        sev = _raise(sev)
    elif critical and tier == "query":
        sev = "medium"
    if batch >= 2 and tier != "query":
        sev = _raise(sev)
    return sev


@rule("JWL010", "OBS request failure handling")
def obs_request_failures(ctx: AnalysisContext) -> Iterable[Finding]:
    for r in obs_call_sites(ctx):
        c = r["call"]
        d, tier, req = r["disposition"], r["tier"], r["request"]
        first = r["terminals"][0] if r["terminals"] else None
        where = f"catch at L{first['line']}" if first and first["kind"] in ("silent", "logged", "handled-other") else None
        reasons = [f"request {req} is a {tier} operation", f"failure is {d}" + (f" ({where})" if where else "")]
        if r["critical"]:
            reasons.append(f"{r['owner']} is an exit/shutdown path")
        if r["batch"] >= 2:
            reasons.append(f"{r['batch']} OBS state-changing requests share one silent try: an earlier failure skips the rest")
        if d == "lost":
            msg = f"OBS {req} ({tier}): a failure is silently lost"
        elif d == "uncaught":
            msg = f"OBS {req} ({tier}): a failure is not caught before an event handler or its caller; this script never logs it"
        elif d == "uncaught-at-startup":
            msg = f"OBS {req} ({tier}): a failure is not caught in startup code"
        elif d == "logged":
            msg = f"OBS {req} ({tier}): failure is caught and logged"
        else:
            msg = f"OBS {req} ({tier}): failure is handled in an unrecognised way"
        confidence = _obs_confidence(req, d, r["terminals"])
        yield Finding(
            rule_id="JWL010",
            severity=r["severity"],
            message=msg,
            line=c["line"],
            function=r["owner"],
            area=ctx.area_of(c["fn"]),
            category=d,
            confidence=confidence,
            details={
                "request": req,
                "tier": tier,
                "disposition": d,
                "terminals": r["terminals"],
                "critical": r["critical"],
                "batch_actions_in_try": r["batch"],
                "reasons": reasons,
                **({"operator_visibility": "unverified: written to the app log; this analysis cannot tell whether the operator sees it"} if d == "logged" else {}),
            },
        )


def _obs_confidence(request: str, disposition: str, terminals: list[dict]) -> str:
    """confirmed: literal request type and a fully traced path. inferred: dynamic request type or the trace hit its depth limit."""
    if disposition == "handled-other":
        return "uncertain"
    if request.startswith("<dynamic") or any(t["kind"] == "propagates" for t in terminals):
        return "inferred"
    return "confirmed"
