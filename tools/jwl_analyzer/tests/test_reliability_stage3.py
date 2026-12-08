"""Stage 3 reliability classification: confidence, unknown-call propagation, file vocabulary, review lists."""

from __future__ import annotations

import json

import pytest

from jwl_analyzer.analysis import reliability_review, to_json
from jwl_analyzer.model import Finding
from jwl_analyzer.report.markdown import render_report


@pytest.fixture(scope="module")
def conf(pwsh_available):
    from conftest import analyze_path, FIXTURES

    return analyze_path(FIXTURES / "confidence.ps1")


def one(result, rule, fn, request=None):
    rows = [f for f in result.findings if f.rule_id == rule and f.function == fn and (request is None or f.details.get("request") == request)]
    assert len(rows) == 1, f"{rule} {fn}: {len(rows)} findings"
    return rows[0]


# (function, category, severity, confidence)
JWL001_CASES = [
    # unfamiliar calls are never harmless
    ("Case-DirectUnknown", "unclassified", "medium", "uncertain"),
    ("Case-HelperUnknownCommand", "unclassified", "medium", "uncertain"),
    ("Case-HelperUnknownMember", "unclassified", "medium", "uncertain"),  # member the extractor used to drop
    ("Case-HelperUnknownTwoHops", "unclassified", "medium", "uncertain"),
    ("Case-HelperUnknownTooDeep", "internal-call", "low", "inferred"),  # documented limit: 2 hops
    ("Case-HelperPlain", "internal-call", "low", "inferred"),
    ("Case-HelperPureLookup", "internal-call", "low", "inferred"),  # NewGuid / CheckAccess are documented pure lookups
    ("Case-HelperIoUnknown", "unclassified", "medium", "uncertain"),  # Flush is I/O: not assumed harmless
    ("Case-HelperCatchOnlyUnknown", "internal-call", "low", "inferred"),  # the helper's unknown call is only in its catch block
    ("Case-UnknownDocumented", "unclassified", "low", "uncertain"),  # a comment lowers it, but it stays unclassified and listed
    # .NET file-system vocabulary
    ("Case-FileWrite", "file-write", "medium", "confirmed"),
    ("Case-FileMove", "file-write", "medium", "confirmed"),
    ("Case-FileRead", "query", "low", "confirmed"),
    ("Case-PathHelper", "pure-expression", "low", "confirmed"),
    ("Case-FileWriteViaHelper", "file-write", "medium", "confirmed"),
    # confidence levels
    ("Send-Thing", "network-action", "high", "confirmed"),
    ("Find-Thing", "network-probe", "low", "inferred"),
    ("Case-NameOnly", "obs-action", "medium", "name-only"),
    ("Case-CalleeLogs", "network-action", "info", "confirmed"),
    ("Case-ObsLiteral", "obs-action", "high", "confirmed"),
    ("Case-ObsDynamic", "obs-action", "high", "inferred"),
]


@pytest.mark.parametrize("fn,category,severity,confidence", JWL001_CASES)
def test_jwl001_classification_and_confidence(conf, fn, category, severity, confidence):
    f = one(conf, "JWL001", fn)
    assert (f.category, f.severity, f.confidence) == (category, severity, confidence), f.details["reasons"]


def test_unclassified_findings_name_what_was_not_recognised(conf):
    why = " ".join(one(conf, "JWL001", fn).details["reasons"][-1] for fn in ("Case-HelperUnknownCommand", "Case-HelperUnknownMember", "Case-DirectUnknown"))
    assert "Odd-Command: Invoke-OddVendorThing" in why and "Odd-Member: .Frobnicate()" in why and "Invoke-OddVendorThing" in why


def test_unknown_in_a_helper_is_not_downgraded_by_a_comment_or_type(conf):
    # An unclassified finding stays at medium: lowering it needs evidence the analyzer does not have.
    assert one(conf, "JWL001", "Case-HelperUnknownCommand").severity == "medium"


def test_name_only_action_is_never_high(conf):
    f = one(conf, "JWL001", "Case-NameOnly")
    assert f.severity == "medium" and any("name only" in r for r in f.details["reasons"])


@pytest.mark.parametrize(
    "fn,request_type,disposition,confidence,severity",
    [
        ("Case-ObsLiteral", "SetCurrentProgramScene", "lost", "confirmed", "high"),
        ("Case-ObsDynamic", "<dynamic .Stop>", "lost", "inferred", "high"),
        ("Case-ObsLogged", "StartRecord", "logged", "confirmed", "info"),
        ("Case-ObsHandledOther", "GetVersion", "handled-other", "uncertain", "low"),  # handled in a way the analyzer cannot judge
        ("Chain-6", "SetCurrentProgramScene", "uncaught", "inferred", "high"),  # the trace hit its depth limit
    ],
)
def test_jwl010_confidence(conf, fn, request_type, disposition, confidence, severity):
    f = one(conf, "JWL010", fn, request_type)
    assert (f.details["disposition"], f.confidence, f.severity) == (disposition, confidence, severity)


def test_logged_failures_say_visibility_is_unverified(conf):
    for f in (one(conf, "JWL010", "Case-ObsLogged"), one(conf, "JWL001", "Case-CalleeLogs")):
        assert f.details["operator_visibility"].startswith("unverified")
    for f in (one(conf, "JWL010", "Case-ObsLiteral"), one(conf, "JWL001", "Send-Thing")):
        assert "operator_visibility" not in f.details


def test_review_separates_confirmed_from_unconfirmed_highs(conf):
    review = reliability_review(conf.findings)
    confirmed = {r["function"] for r in review["high_confirmed"]}
    unconfirmed = {(r["function"], r["confidence"]) for r in review["high_not_confirmed"]}
    assert {"Send-Thing", "Case-ObsLiteral"} <= confirmed
    assert {("Case-ObsDynamic", "inferred"), ("Chain-6", "inferred")} <= unconfirmed
    assert not confirmed & {fn for fn, _ in unconfirmed if fn in ("Case-ObsDynamic", "Chain-6")}


def test_review_keeps_every_unclassified_catch_visible(conf):
    review = reliability_review(conf.findings)
    listed = {r["function"] for r in review["needs_manual_investigation"]}
    unclassified = {f.function for f in conf.findings if f.category == "unclassified"}
    assert unclassified and unclassified <= listed
    assert review["unclassified_total"] == len([f for f in conf.findings if f.category == "unclassified" and f.rule_id in ("JWL001", "JWL002", "JWL010")])
    assert "Case-NameOnly" in listed  # a medium finding resting on a function name
    assert "Case-FileWrite" not in listed  # confirmed: nothing to investigate
    assert [r["severity"] for r in review["needs_manual_investigation"]] == sorted((r["severity"] for r in review["needs_manual_investigation"]), key=lambda s: -["info", "low", "medium", "high"].index(s))


def test_review_ignores_other_rules():
    other = Finding("JWL004", "high", "m", 1, category="unclassified", confidence=None)
    assert reliability_review([other])["needs_manual_investigation"] == []


def test_json_and_report_expose_the_review(conf):
    review = to_json(conf)["reliability"]["review"]
    assert set(review) >= {"confidence_by_severity", "high_confirmed", "high_not_confirmed", "unclassified_total", "needs_manual_investigation"}
    assert all("confidence" in f for f in to_json(conf)["findings"])
    conf.meta.setdefault("file", "confidence.ps1")
    text = render_report(conf)
    assert "How much to trust these findings" in text
    assert "Logged is not the same as visible" in text
    assert "Needs manual investigation" in text and "Case-HelperUnknownMember" in text
    json.dumps(review)  # serialisable


def test_member_calls_are_extracted_for_every_member(conf):
    names = {m["member"] for m in conf.ctx.member_calls}
    assert {"Frobnicate", "WriteAllText", "Send"} <= names  # Frobnicate is not in the filtered `members` list
    assert "Frobnicate" not in {m["member"] for m in conf.ctx.members}
