"""JWL001 / JWL002: failures that silently disappear.

JWL001 is an empty catch; JWL002 is a catch that only returns a default value (`return $false`,
`$null`, `continue`). Both are judged by what the try body does and by whether the callees already
log their own failures; see reliability.py. Findings are investigation candidates, not defects.
"""

from __future__ import annotations

from typing import Callable, Iterable

from ..context import AnalysisContext
from ..model import Finding
from . import rule


def _silent_catches(ctx: AnalysisContext, rule_id: str, select: Callable[[dict], bool], kind: str) -> Iterable[Finding]:
    rel = ctx.reliability
    for t in ctx.tries:
        for catch in t["catches"]:
            if not select(catch):
                continue
            r = rel.classify(t, catch)
            notes = list(r["reasons"])
            if t["loop"]:
                notes.append("inside a loop: repeated failures are invisible")
            if t["h"] >= 0:
                notes.append(
                    "inside a background runspace script"
                    if ctx.handler_kind(t["h"]) == "runspace"
                    else f"inside {ctx.handler_event(t['h'])} handler"
                )
            owner = ctx.owner(t["fn"])
            if r["redundant"]:
                message = f"{kind} catch is redundant: {r['effects'][0]['source'] if r['effects'] else 'callee'} already logs its own failures"
            else:
                label = r["category"] + (f"/{r['tier']}" if r["tier"] else "")
                message = f"{kind} catch hides a failure ({label}); log it or let it surface"
            yield Finding(
                rule_id=rule_id,
                severity=r["severity"],
                message=message,
                line=t["line"],
                function=owner,
                area=ctx.area_of(t["fn"]),
                category=r["category"],
                confidence=r["confidence"],
                details={
                    "end_line": t["end"],
                    "kind": kind,
                    "tier": r["tier"],
                    "redundant": r["redundant"],
                    # "logged" means written to the app log; whether an operator ever sees it is not verifiable here
                    **({"operator_visibility": "unverified: callee logs the failure; not shown to the operator by this evidence"} if r["redundant"] else {}),
                    "documented": catch["hasComment"],
                    "typed": bool(catch["types"]),
                    "in_loop": bool(t["loop"]),
                    "effects": r["effects"],
                    "reasons": notes,
                },
            )


@rule("JWL001", "Empty catch block (silent failure)")
def empty_catch(ctx: AnalysisContext) -> Iterable[Finding]:
    yield from _silent_catches(ctx, "JWL001", lambda c: c["empty"], "Empty")


@rule("JWL002", "Catch that only returns a default value (silent failure)")
def default_catch(ctx: AnalysisContext) -> Iterable[Finding]:
    yield from _silent_catches(ctx, "JWL002", lambda c: c["trivial"], "Default-value")
