"""JWL004: Start-Sleep / DoEvents / Thread.Sleep that can freeze or stall the UI thread."""

from __future__ import annotations

import re
from typing import Iterable

from ..context import AnalysisContext
from ..model import Finding
from . import rule

_MS_RE = re.compile(r"\s-m\w*\s+(\d+(?:\.\d+)?)", re.I)
_SEC_RE = re.compile(r"\s-s\w*\s+(\d+(?:\.\d+)?)", re.I)
_POSITIONAL_RE = re.compile(r"Start-Sleep\s+(\d+(?:\.\d+)?)\b", re.I)


def sleep_ms(text: str) -> float | None:
    """Literal sleep duration in ms, or None when it is computed at runtime."""
    if m := _MS_RE.search(text):
        return float(m.group(1))
    if m := _SEC_RE.search(text):
        return float(m.group(1)) * 1000
    if m := _POSITIONAL_RE.search(text):
        return float(m.group(1)) * 1000
    return None


def thread_context(ctx: AnalysisContext, h: int, in_loop: bool) -> str:
    kind = ctx.handler_kind(h)
    if kind == "runspace":
        return "background"  # separate runspace/job: sleeping there does not block the UI thread
    event = ctx.handler_event(h)
    if event and event.startswith("Add_"):
        return "ui-handler"
    if event:
        return "event-action"
    return "loop" if in_loop else "function"


def _severity(context: str, ms: float | None, in_loop: bool) -> str:
    if context == "background":
        return "info"
    if context in ("ui-handler", "event-action"):
        if ms is None:
            return "medium"
        return "high" if ms >= 500 else "medium" if ms >= 100 else "low"
    if in_loop:
        return "medium" if (ms is None or ms >= 100) else "low"
    return "low" if (ms is not None and ms >= 1000) else "info"


@rule("JWL004", "UI-thread blocking (Start-Sleep, DoEvents, Thread.Sleep)")
def ui_blocking(ctx: AnalysisContext) -> Iterable[Finding]:
    for c in ctx.calls:
        if c["name"].lower() != "start-sleep":
            continue
        ms = sleep_ms(c["text"])
        context = thread_context(ctx, c["h"], bool(c["loop"]))
        label = "unknown duration" if ms is None else f"{ms:g} ms"
        yield Finding(
            rule_id="JWL004",
            severity=_severity(context, ms, bool(c["loop"])),
            message=f"Start-Sleep ({label}) in {context} context",
            line=c["line"],
            function=ctx.owner(c["fn"]),
            area=ctx.area_of(c["fn"]),
            category="start-sleep",
            details={"ms": ms, "context": context, "in_loop": bool(c["loop"]), "event": ctx.handler_event(c["h"])},
        )
    for m in ctx.members:
        if m["member"] not in ("DoEvents", "Sleep"):
            continue
        if m["member"] == "Sleep" and "Thread" not in m["target"]:
            continue
        context = thread_context(ctx, m["h"], bool(m["loop"]))
        sev = "info" if context == "background" else ("medium" if m["member"] == "DoEvents" else "high" if context == "ui-handler" else "low")
        yield Finding(
            rule_id="JWL004",
            severity=sev,
            message=(
                "DoEvents pumps messages and allows re-entrancy"
                if m["member"] == "DoEvents"
                else "Thread.Sleep blocks the calling thread"
            )
            + f" ({context} context)",
            line=m["line"],
            function=ctx.owner(m["fn"]),
            area=ctx.area_of(m["fn"]),
            category=m["member"].lower(),
            details={"context": context, "in_loop": bool(m["loop"]), "event": ctx.handler_event(m["h"])},
        )
