"""Stage 4 derived analyses on top of components.Architecture: inventories, boundaries, cross-component
dependencies, load order, shutdown and scope risks. Read-only; every item carries the lines it came from."""

from __future__ import annotations

import re
from bisect import bisect_left, bisect_right
from collections import Counter, defaultdict

from .components import (
    CLOSE_EVENTS,
    EXIT_FN_RE,
    GLOBAL_RE,
    MEMBER_VERDICTS,
    RUNSPACE_INJECT_RE,
    SCOPE_SENSITIVE_RE,
    TIMER_RE,
    UI_CREATE_RE,
    Architecture,
    Unit,
)

SHARED_UTILITY_AREAS = ("core_util",)
CAP = 60  # list length cap in the JSON; the full count is always reported next to it
OSC_ADDR_RE = re.compile(r"""["'](/[A-Za-z\-][^"'\s]*)["']""")
OSC_FMT_RE = re.compile(r"""["'](/(?:ch|bus|auxin|rtn|dca)/\{0[^"']*)["']""")


def cap(items: list, n: int = CAP) -> dict:
    return {"count": len(items), "items": items[:n]}


class Analyses:
    def __init__(self, arch: Architecture) -> None:
        self.a = arch
        self.ctx = arch.ctx

    # ---- helpers ---------------------------------------------------------------------------------------
    def comp_of(self, u: Unit) -> str:
        return self.a.component_of(u)

    def label(self, u: Unit) -> str:
        return u.name if u.kind != "main-handler" else f"{u.name}"

    def var_home(self, v: str) -> str:
        return self.a.var_home.get(v, "main")

    def fn_comp(self, idx: int) -> str:
        return self.comp_of(self.a.fn_unit[idx])

    def lines_text(self, ln: int, width: int = 110) -> str:
        return self.ctx.line_text(ln).strip()[:width]

    # ---- 1. function inventory -----------------------------------------------------------------------
    def functions(self, comp: str) -> list[dict]:
        a, ctx = self.a, self.ctx
        spec = a.specs[comp]
        members = [u for u in a.members(comp) if u.kind == "function" and not u.nested]
        member_keys = {u.key for u in a.members(comp)}
        rows = []
        for u in sorted(members, key=lambda u: u.line):
            f = ctx.functions[u.fn]
            callers_out = defaultdict(int)
            for ck in sorted(a.callers.get(u.fn, ()), key=lambda k: (a.units[k].line, k)):
                if ck in member_keys:
                    continue
                callers_out[ck] += len(a.call_sites[(ck, u.fn)])
            callees_out = defaultdict(int)
            for ce in sorted(a.callees.get(u.key, ())):
                ck = a.fn_unit[ce].key
                if ck in member_keys:
                    continue
                callees_out[ck] += len(a.call_sites[(u.key, ce)])
            vars_used = [v for v, by in a.var_access.items() if u.key in by]
            homes: Counter = Counter()
            foreign_set: set[str] = set()
            for v in vars_used:
                ex = a.exclusive_comps(v)
                if not ex:
                    homes["infrastructure"] += 1
                elif ex == [comp]:
                    homes["own"] += 1
                else:
                    homes["shared with other components"] += 1
                    foreign_set |= {x for x in ex if x != comp}
            foreign = sorted(foreign_set)
            rows.append(
                {
                    "name": f.name,
                    "line": f.start,
                    "end": f.end,
                    "loc": f.loc,
                    "verdict": a.rel[comp][u.key],
                    "why": a.why[comp][u.key][:2],
                    "area_by_name": f.area,
                    "name_matches": spec.name_match(f.name),
                    "handlers": f.handlers,
                    "other_components": [c for c in a.assigned(u) if c != comp],
                    "callers_outside": [{"unit": a.units[k].name, "component": self.comp_of(a.units[k]), "calls": n} for k, n in sorted(callers_out.items(), key=lambda x: (-x[1], a.units[x[0]].line, x[0]))],
                    "callees_outside": [{"unit": a.units[k].name, "component": self.comp_of(a.units[k]), "calls": n} for k, n in sorted(callees_out.items(), key=lambda x: (-x[1], a.units[x[0]].line, x[0]))],
                    "variables": {"total": len(vars_used), "homes": dict(homes), "foreign_components": foreign},
                    "duplicate_definitions": len(ctx.fn_index[f.name.lower()]),
                    "conditional": f.conditional,
                }
            )
        return rows

    def name_only(self, comp: str) -> list[dict]:
        a = self.a
        out = []
        for k, v in a.rel[comp].items():
            u = a.units[k]
            if v == "name-only" and u.kind == "function":
                f = self.ctx.functions[u.fn]
                callers = sorted(a.units[c].name for c in a.callers.get(u.fn, ()))
                out.append({"name": f.name, "line": f.start, "loc": f.loc, "area_by_name": f.area, "callers": callers, "static_callers": len(callers)})
        return sorted(out, key=lambda r: r["line"])

    def incidental(self, comp: str) -> list[dict]:
        a = self.a
        return sorted(
            (
                {"name": a.units[k].name, "line": a.units[k].line, "why": a.why[comp][k][0], "loc": a.units[k].end - a.units[k].line + 1}
                for k, v in a.rel[comp].items()
                if v == "incidental"
            ),
            key=lambda r: r["line"],
        )

    def foreign_core(self, comp: str) -> list[dict]:
        """Members by evidence whose name suggests a different area."""
        a = self.a
        out = []
        for u in a.members(comp):
            if u.kind != "function" or u.nested:
                continue
            f = self.ctx.functions[u.fn]
            if not a.specs[comp].name_match(f.name):
                out.append({"name": f.name, "line": f.start, "area_by_name": f.area, "verdict": a.rel[comp][u.key], "why": a.why[comp][u.key][0]})
        return sorted(out, key=lambda r: r["line"])

    # ---- 2. variables ---------------------------------------------------------------------------------------
    def variables(self, comp: str) -> dict:
        """Script variables the component touches, by what they mean for moving it.

        private                 only the component's code uses it (plus top-level initialisation)
        state_used_outside      the component owns it (writes it) and other code reads it
        shared_with_components  written by this component AND another component or ordinary application code
        foreign_state           another component owns it and this one uses it
        infrastructure          main-application state (form, configuration, theme...) the component consumes
        named_but_outside       named for the component, but none of its code uses it
        """
        a = self.a
        member_keys = {u.key for u in a.members(comp)}
        out: dict[str, list] = {k: [] for k in ("private", "state_used_outside", "shared_with_components", "foreign_state", "named_but_written_by_main_app", "infrastructure", "named_but_outside")}
        for var, by in a.var_access.items():
            home = a.var_home.get(var, "main")
            users = set(by)
            inside = users & member_keys
            ext = users - member_keys - {"main"}
            row = self.var_row(var, by, member_keys)
            if inside:
                row["home"] = home
                if home == comp:
                    if ext:
                        out["state_used_outside"].append(row | {"outside": self.outside_users(ext, by), "direction": self.direction(by, member_keys)})
                    else:
                        out["private"].append(row)
                elif home.startswith("shared:") and comp in home[7:].split("+") and "main" not in home[7:].split("+"):
                    out["shared_with_components"].append(row | {"outside": self.outside_users(ext, by), "direction": self.direction(by, member_keys)})
                elif home in a.keys or (home.startswith("shared:") and "main" not in home[7:].split("+")):
                    out["foreign_state"].append(row | {"outside": self.outside_users(ext, by)})
                elif a.specs[comp].var_match(var):
                    out["named_but_written_by_main_app"].append(row | {"outside": self.outside_users(ext, by)})
                else:
                    out["infrastructure"].append(row | {"outside_users": len(ext)})
            elif a.specs[comp].var_match(var) and home in (f"by-name:{comp}", "main"):
                out["named_but_outside"].append(row | {"outside": self.outside_users(users, by)})
        for k in out:
            out[k].sort(key=lambda r: r["variable"])
        return out

    def var_row(self, var: str, by: dict, member_keys: set) -> dict:
        w = sum(len(x["write"]) + len(x["mutate"]) for k, x in by.items() if k in member_keys)
        r = sum(len(x["read"]) for k, x in by.items() if k in member_keys)
        first = min((ln for x in by.values() for ln in x["write"] + x["mutate"]), default=0)
        init = [ln for ln in by.get("main", {}).get("write", [])]
        return {
            "variable": self.a.disp(var),
            "ui_control": self.is_ui_var(var),
            "area_by_name": self.ctx.areas.classify_variable(var.split(":")[-1]) or "-",
            "writes_inside": w,
            "reads_inside": r,
            "accesses": sum(len(x["read"]) + len(x["write"]) + len(x["mutate"]) for x in by.values()),
            "first_write_line": first,
            "first_write_unit": self.a.unit_at_line(first).name if first else None,
            "initialised_at_top_level": init[:3],
        }

    def outside_users(self, outside: set, by: dict) -> list[dict]:
        rows = []
        for k in sorted(outside, key=lambda k: self.a.units[k].line):
            u = self.a.units[k]
            x = by[k]
            rows.append(
                {
                    "unit": u.name,
                    "component": self.comp_of(u),
                    "reads": len(x["read"]),
                    "writes": len(x["write"]) + len(x["mutate"]),
                    "lines": sorted(x["read"] + x["write"] + x["mutate"])[:3],
                }
            )
        return rows

    def direction(self, by: dict, member_keys: set) -> str:
        iw = any((x["write"] or x["mutate"]) for k, x in by.items() if k in member_keys)
        ow = any((x["write"] or x["mutate"]) for k, x in by.items() if k not in member_keys)
        return "written on both sides" if iw and ow else "written outside, read inside" if ow else "written inside, read outside" if iw else "read on both sides"

    def is_ui_var(self, var: str) -> bool:
        if self.ctx.areas.is_ui_control(var.split(":")[-1]):
            return True
        by = self.a.var_access.get(var, {})
        first = min((ln for x in by.values() for ln in x["write"]), default=0)
        return bool(first) and bool(UI_CREATE_RE.search(self.ctx.line_text(first)))

    def ui_controls(self, comp: str, vars_info: dict) -> list[dict]:
        out = []
        for group in ("private", "state_used_outside", "shared_with_components"):
            for r in vars_info[group]:
                if r["ui_control"]:
                    out.append({"variable": r["variable"], "scope": group, "created_in": r["first_write_unit"], "line": r["first_write_line"], "outside": [o["unit"] for o in r.get("outside", [])][:6]})
        for r in vars_info["named_but_outside"]:
            if r["ui_control"]:
                out.append({"variable": r["variable"], "scope": "named_but_outside", "created_in": r["first_write_unit"], "line": r["first_write_line"], "outside": [o["unit"] for o in r.get("outside", [])][:6]})
        return sorted(out, key=lambda r: r["line"])

    # ---- 3. timers, runspaces, handlers -----------------------------------------------------------------
    def timers(self) -> list[dict]:
        a, ctx = self.a, self.ctx
        rows = []
        for i, text in enumerate(ctx.lines, 1):
            m = TIMER_RE.search(text)
            if not m or not a.code_lines[i]:
                continue
            var = m.group(1).lower().replace("$script:", "").replace("$global:", "").lstrip("$")
            scoped = "$script:" in m.group(1).lower() or "$global:" in m.group(1).lower()
            creator = a.unit_at_line(i)
            interval = None
            for j in range(i, min(i + 8, len(ctx.lines)) + 1):
                mi = re.search(re.escape(m.group(1)) + r"\.Interval\s*=\s*([^\s;#]+)", ctx.line_text(j), re.I)
                if mi:
                    interval = mi.group(1)
                    break
            ticks = [
                h
                for h in ctx.handlers
                if h["control"].lower().replace("$script:", "").lstrip("$") == var
                and h["event"] in ("Add_Tick", "Add_Elapsed")
                and (scoped or creator.line <= h["sbLine"] <= creator.end)  # a local name like $t is reused everywhere: only this function's handlers
            ]
            ops = [
                {"op": mm["member"], "line": mm["line"], "unit": a.unit_at_line(mm["line"]).name}
                for mm in ctx.members
                if mm["member"] in ("Start", "Stop", "Dispose", "Close")
                and mm["target"].lower().replace("$script:", "").lstrip("$") == var
                and (scoped or creator.line <= mm["line"] <= creator.end)
            ]
            tick_units = [a.h_unit[h["id"]] if h["id"] in a.h_unit else a.unit_at_line(h["sbLine"]) for h in ticks]
            comps = set()
            if scoped and a.var_home.get(var, "main") in a.keys:
                comps.add(a.var_home[var])
            comps |= {c for t in ticks for c in self.range_components(t["sbLine"], t["end"])}
            if not comps:
                comps |= set(a.assigned(creator))
            members_of = a.assigned(creator)
            rows.append(
                {
                    "variable": ("$script:" if scoped else "$") + var,
                    "scope": "script" if scoped else "local",
                    "line": i,
                    "created_in": creator.name,
                    "created_by_component": members_of,
                    "interval": interval,
                    "tick_handlers": [{"line": h["sbLine"], "end": h["end"], "components": sorted(self.range_components(h["sbLine"], h["end"]))} for h in ticks],
                    "start_stop_dispose": ops[:12],
                    "components": sorted(comps),
                }
            )
        return rows

    def range_components(self, start: int, end: int) -> set[str]:
        """Components a block of code is about: boundary evidence, component settings, calls to members, or owned variables."""
        out: set[str] = set()
        for comps in self.a.line_evidence(start, end).values():
            out |= comps
        return out

    def runspaces(self, comp: str) -> list[dict]:
        a, ctx = self.a, self.ctx
        member_keys = {u.key for u in a.members(comp)}
        rows = []
        for h in ctx.runspace_blocks:
            host = a.unit_of(h["fn"], h["id"])
            comps = self.range_components(h["sbLine"], h["end"])
            if host.key not in member_keys and comp not in comps:
                continue
            body = ctx.lines[h["sbLine"] - 1 : h["end"]]
            inject = sorted({next(g for g in m.groups() if g) if any(m.groups()) else "(positional argument)" for ln in ctx.lines[max(0, h["sbLine"] - 1) : min(len(ctx.lines), h["line"] + 25)] for m in RUNSPACE_INJECT_RE.finditer(ln)})
            session_calls = sorted(
                {
                    name
                    for (fn, name), n in a.runspace_unresolved.items()
                    if fn == h["fn"]
                }
            )
            rows.append(
                {
                    "host": host.name,
                    "host_is_member": host.key in member_keys,
                    "block_lines": [h["sbLine"], h["end"]],
                    "registered_at": h["line"],
                    "kind": h["event"],
                    "group": h["group"],
                    "components_touched": sorted(comps),
                    "injected_variables": inject[:20],
                    "session_functions_not_defined_in_runspace": session_calls[:20],
                    "local_functions": sorted(f.name for f in ctx.functions if f.rs == h["group"])[:12],
                }
            )
        return sorted(rows, key=lambda r: r["block_lines"][0])

    def handlers(self, comp: str) -> dict:
        """Every UI event handler related to the component, wherever it is registered."""
        a, ctx = self.a, self.ctx
        spec = a.specs[comp]
        member_keys = {u.key for u in a.members(comp)}
        inside, outside_hosts = [], []
        for h in ctx.ui_handlers:
            host = a.unit_of(h["fn"], h["id"])
            comps = self.range_components(h["sbLine"], h["end"])
            row = {
                "control": h["control"],
                "event": h["event"],
                "line": h["sbLine"],
                "end": h["end"],
                "host": host.name,
                "host_component": self.comp_of(host),
                "components_touched": sorted(comps),
                "exclusive": comps == {comp},
            }
            if host.key in member_keys:
                inside.append(row)
            elif comp in comps:
                outside_hosts.append(row)
        return {"registered_inside_component": inside, "registered_elsewhere_touching_component": outside_hosts}

    # ---- 4. settings -------------------------------------------------------------------------------------------
    def settings(self, comp: str) -> dict:
        a = self.a
        spec = a.specs[comp]
        member_keys = {u.key for u in a.members(comp)}
        keys: dict[str, dict] = defaultdict(lambda: {"readers": Counter(), "writers": Counter()})
        whole = []
        for line, section, key, is_write in a.cfg_hits:
            if section != spec.cfg_section:
                continue
            u = a.unit_at_line(line)
            if not key:
                whole.append({"line": line, "unit": u.name})
                continue
            (keys[key]["writers"] if is_write else keys[key]["readers"])[u.name] += 1
        rows = []
        for key, d in sorted(keys.items()):
            units = set(d["readers"]) | set(d["writers"])
            outside = sorted(n for n in units if not self.is_member_name(n, member_keys))
            rows.append(
                {
                    "key": key,
                    "readers": sorted(d["readers"]),
                    "writers": sorted(d["writers"]),
                    "used_outside_component": outside,
                    "outside_components": sorted({self.comp_of(a.units[k]) for k in self.name_keys(outside)} - {comp}),
                }
            )
        return {"section": spec.cfg_section, "keys": rows, "whole_section_references": cap(whole, 20)}

    def name_keys(self, names: list[str]) -> list[str]:
        idx = {}
        for k, u in self.a.units.items():
            idx.setdefault(u.name, k)
        return [idx[n] for n in names if n in idx]

    def is_member_name(self, name: str, member_keys: set) -> bool:
        return any(self.a.units[k].name == name for k in member_keys)

    def cross_settings(self) -> list[dict]:
        """Units using another component's configuration section."""
        a = self.a
        sections = {s.cfg_section: k for k, s in a.specs.items() if s.cfg_section}
        out = defaultdict(lambda: defaultdict(set))
        for line, section, key, _ in a.cfg_hits:
            if section not in sections or not key:
                continue
            u = a.unit_at_line(line)
            owner = self.comp_of(u)
            target = sections[section]
            if owner != target:
                out[(owner, target)][u.name].add(key)
        return [{"from": o, "to": t, "units": {n: sorted(k) for n, k in sorted(d.items())}} for (o, t), d in sorted(out.items())]

    # ---- 5. XR -> mixer ---------------------------------------------------------------------------------------------
    def mixer_boundary(self) -> dict:
        a, ctx = self.a, self.ctx
        units = []
        for u in sorted(a.members("xr"), key=lambda u: u.line):
            tr = a.hits_in("xr", u.line, u.end, ("transport", "weak"))
            if not tr:
                continue
            addrs = sorted({m.group(1) for ln in {h[0] for h in tr} for m in OSC_ADDR_RE.finditer(ctx.line_text(ln))})
            socks = [h[0] for h in tr if h[1] == "udp-socket"]
            ops_u = [(m["member"], m["line"]) for m in ctx.members if u.line <= m["line"] <= u.end and m["member"] in ("Send", "SendTo", "SendAsync", "Connect", "Receive", "ReceiveAsync", "Close") and m["fn"] == u.fn]
            units.append(
                {
                    "unit": u.name,
                    "line": u.line,
                    "labels": dict(Counter(h[1] for h in tr)),
                    "udp_clients_created": socks[:6],
                    "socket_operations": [{"op": o, "line": ln} for o, ln in ops_u][:14],
                    "osc_addresses": addrs[:14],
                    "direction": "+".join(x for x in ("send" if any(o in ("Send", "SendTo", "Connect") for o, _ in ops_u) else "", "receive" if any(o.startswith("Receive") for o, _ in ops_u) else "") if x),
                }
            )
        send_sites = []
        for c in ctx.calls:
            if c["name"].lower() == "send-xrosc":
                u = a.unit_at_line(c["line"])
                m = OSC_ADDR_RE.search(c["text"]) or OSC_FMT_RE.search(c["text"])
                send_sites.append({"line": c["line"], "unit": u.name, "component": self.comp_of(u), "address": m.group(1) if m else "(computed)"})
        by_unit: dict[str, dict] = {}
        for s in send_sites:
            d = by_unit.setdefault(s["unit"], {"unit": s["unit"], "component": s["component"], "sends": 0, "addresses": set()})
            d["sends"] += 1
            d["addresses"].add(s["address"])
        endpoint_cfg = sorted({k for _, sec, k, _w in a.cfg_hits if sec == "XR" and k in ("MixerIP", "OscPort")})
        localhost_guard = [ln for ln, t in enumerate(ctx.lines, 1) if '"127.0.0.1"' in t and "ip" in t.lower() and ln >= 25668 and ln <= 25700]
        return {
            "endpoint_settings": endpoint_cfg,
            "transport_units": units,
            "send_xrosc_callers": [{**d, "addresses": sorted(d["addresses"])} for d in sorted(by_unit.values(), key=lambda d: -d["sends"])],
            "send_xrosc_call_sites": len(send_sites),
            "osc_addresses_sent_via_send_xrosc": dict(Counter(s["address"] for s in send_sites).most_common()),
            "send_xrosc_rejects_127_0_0_1_at": localhost_guard[:2],
        }

    # ---- 6. cross-component edges -----------------------------------------------------------------------------------
    def unit_side(self, u: Unit) -> str:
        c = self.comp_of(u)
        return c

    def edges(self) -> dict:
        """What each side uses of the others: calls, variables (by home), settings sections and mentions."""
        a, ctx = self.a, self.ctx
        sections = {s.cfg_section: k for k, s in a.specs.items() if s.cfg_section}
        agg: dict[tuple[str, str], dict[str, list]] = defaultdict(lambda: {"calls": [], "variables": [], "settings": [], "mentions": []})
        # calls
        for (ukey, callee), lines in a.call_sites.items():
            u = a.units[ukey]
            src = self.unit_side(u)
            dst = self.fn_comp(callee)
            if src == dst:
                continue
            agg[(src, dst)]["calls"].append({"from": u.name, "to": ctx.functions[callee].name, "line": lines[0], "n": len(lines)})
        # variables, by home. Infrastructure (written by ordinary application code as well: form, configuration, status bar,
        # theme...) is not a dependency between components, so it is excluded here and reported per component instead.
        for var, by in a.var_access.items():
            home = a.var_home.get(var, "main")
            homes = home[7:].split("+") if home.startswith("shared:") else [home]
            if "main" in homes:
                continue
            for ukey, x in by.items():
                u = a.units[ukey]
                if ukey == "main":
                    continue
                src = self.unit_side(u)
                for h in homes:
                    if h == src or h.startswith("by-name") or src.split("+") == [h]:
                        continue
                    if h == "main" and src == "main":
                        continue
                    agg[(src, h)]["variables"].append(
                        {"from": u.name, "variable": a.disp(var), "home": home, "reads": len(x["read"]), "writes": len(x["write"]) + len(x["mutate"]), "line": min(x["read"] + x["write"] + x["mutate"])}
                    )
        # settings sections
        for line, section, key, is_write in a.cfg_hits:
            if section not in sections or not key:
                continue
            u = a.unit_at_line(line)
            src, dst = self.unit_side(u), sections[section]
            if src != dst:
                agg[(src, dst)]["settings"].append({"from": u.name, "key": f"{section}.{key}", "line": line, "write": is_write})
        # mentions (weak): identifiers of another component inside a member's code, outside call/variable evidence
        for comp, spec in a.specs.items():
            for ln in a.mentions[comp]:
                u = a.unit_at_line(ln)
                src = self.unit_side(u)
                if src not in a.keys or src == comp:
                    continue
                agg[(src, comp)]["mentions"].append({"from": u.name, "line": ln, "text": self.lines_text(ln)})
        out = {}
        for (s, d), v in sorted(agg.items()):
            out[f"{s}->{d}"] = {
                "from": s,
                "to": d,
                "counts": {k: len(x) for k, x in v.items()},
                **{k: cap(self.dedupe(x), 40) for k, x in v.items()},
            }
        return out

    @staticmethod
    def dedupe(rows: list[dict]) -> list[dict]:
        seen, out = set(), []
        for r in rows:
            k = tuple(sorted((k, str(v)) for k, v in r.items() if k not in ("line", "n", "reads", "writes")))
            if k in seen:
                continue
            seen.add(k)
            out.append(r)
        return out

    # ---- 7. regions inside large mixed units ----------------------------------------------------------------------------
    def regions(self, start: int, end: int, comps: tuple[str, ...] | None = None, gap: int = 4) -> list[dict]:
        """Line ranges inside [start, end] that are about a component, from boundary hits, settings keys, calls to members and homed variables."""
        a = self.a
        per_line = a.line_evidence(start, end, comps or tuple(a.keys))
        out: list[dict] = []
        cur = None
        for ln in sorted(per_line):
            cs = frozenset(per_line[ln])
            if cur and cur["comps"] == cs and ln - cur["end"] <= gap:
                cur["end"] = ln
                cur["lines"] += 1
            else:
                cur = {"start": ln, "end": ln, "comps": cs, "lines": 1}
                out.append(cur)
        return [{"start": r["start"], "end": r["end"], "components": sorted(r["comps"]), "evidence_lines": r["lines"], "first_line": self.lines_text(r["start"], 90)} for r in out]

    # ---- 8. top-level code: initialisation, load blocks, shutdown --------------------------------------------------------
    def top_level_touchpoints(self, comp: str, gap: int = 6) -> list[dict]:
        """Statements at the top level of the script (outside every function and handler) that set up or use the component."""
        a, ctx = self.a, self.ctx
        member_fns = {u.fn for u in a.members(comp) if u.kind == "function"}
        items: list[tuple[int, str, str]] = []
        for r in ctx.var_rows:
            if a.unit_of(r["fn"], r["h"]).key != "main":
                continue
            if comp in a.exclusive_comps(r["key"]):
                items.append((r["line"], "variable " + ("assigned" if r["kind"] != "read" else "read"), a.disp(r["key"])))
        for c in ctx.calls:
            if a.unit_of(c["fn"], c["h"]).key != "main" or c.get("dynamic"):
                continue
            callee = ctx.resolve_function(c["name"], c["line"], c["h"])
            if callee in member_fns:
                items.append((c["line"], "calls", ctx.functions[callee].name))
        spec = a.specs[comp]
        for ln, label, kind in a.hits[comp]:
            if kind == "transport" and a.unit_at_line(ln).key == "main":
                items.append((ln, "boundary code", label))
        for ln, sec, key, w in a.cfg_hits:
            if sec == spec.cfg_section and a.unit_at_line(ln).key == "main":
                items.append((ln, "setting " + ("written" if w else "read"), f"{sec}.{key}"))
        for u in a.members(comp):
            if u.kind == "main-handler":
                items.append((u.line, "handler registered", u.name))
        items.sort()
        blocks: list[dict] = []
        for ln, what, detail in items:
            if blocks and ln - blocks[-1]["end"] <= gap:
                b = blocks[-1]
                b["end"] = ln
            else:
                b = {"start": ln, "end": ln, "items": Counter(), "examples": []}
                blocks.append(b)
            b["items"][what] += 1
            if len(b["examples"]) < 4 and detail not in b["examples"]:
                b["examples"].append(detail)
        return [{"start": b["start"], "end": b["end"], "kinds": dict(b["items"]), "examples": b["examples"], "first_line": self.lines_text(b["start"], 100)} for b in blocks]

    def load_blocks(self, comp: str) -> dict:
        """Contiguous runs of the component's function definitions, and what else sits between them."""
        a = self.a
        members = sorted((u for u in a.members(comp) if u.kind == "function" and not u.nested), key=lambda u: u.line)
        member_keys = {u.key for u in members}
        others = sorted((u for u in a.units.values() if u.kind == "function" and not u.nested and u.key not in member_keys), key=lambda u: u.line)
        blocks: list[dict] = []
        for u in members:
            if blocks:
                prev = blocks[-1]
                between_fns = [o for o in others if prev["end"] < o.line < u.line]
                code = [ln for ln in range(prev["end"] + 1, u.line) if a.code_lines[ln] and a.unit_at_line(ln).key == "main"]
                if not between_fns and not code:
                    prev["end"] = u.end
                    prev["functions"].append(u.name)
                    continue
            blocks.append({"start": u.line, "end": u.end, "functions": [u.name]})
        for b in blocks:
            inside_fns = [o.name for o in others if b["start"] < o.line < b["end"]]
            b["foreign_functions_inside"] = inside_fns
        first_use = {}
        for u in members:
            sites = self.a.call_sites
            lines = [ln for (ck, callee), v in sites.items() if callee == u.fn and ck == "main" for ln in v]
            if lines:
                first_use[u.name] = min(lines)
        return {
            "blocks": [{"start": b["start"], "end": b["end"], "functions": len(b["functions"]), "names": b["functions"][:6], "other_functions_inside": cap(b["foreign_functions_inside"], 10)} for b in blocks],
            "earliest_definition": members[0].line if members else None,
            "earliest_top_level_use": min(first_use.values()) if first_use else None,
            "first_top_level_use_by_function": dict(sorted(first_use.items(), key=lambda kv: kv[1])[:12]),
        }

    def shutdown(self, comp: str) -> dict:
        a, ctx = self.a, self.ctx
        member_units = a.members(comp)
        member_fns = {u.fn for u in member_units if u.kind == "function"}
        teardown_re = re.compile(r"^(Stop|Hide|Close|Unregister|Dispose|Disconnect|Suspend)-")
        teardown = sorted(
            ({"name": u.name, "line": u.line} for u in member_units if u.kind == "function" and teardown_re.search(u.name)),
            key=lambda r: r["line"],
        )
        exit_units: list[tuple[Unit, str]] = []
        for h in ctx.ui_handlers:
            if h["event"].lower() in CLOSE_EVENTS:
                exit_units.append((a.unit_of(h["fn"], h["id"]) if h["fn"] < 0 else a.unit_at_line(h["sbLine"]), f"{h['control']}.{h['event']} (L{h['sbLine']}-{h['end']})"))
        for u in a.units.values():
            if u.kind == "function" and EXIT_FN_RE.search(u.name):
                exit_units.append((u, "exit/shutdown function"))
        rows = []
        for u, why in exit_units:
            start, end = (u.line, u.end)
            m = re.search(r"\(L(\d+)-(\d+)\)", why)
            if m:
                start, end = int(m.group(1)), int(m.group(2))
            calls = []
            for c in ctx.calls:
                if start <= c["line"] <= end and not c.get("dynamic"):
                    callee = ctx.resolve_function(c["name"], c["line"], c["h"])
                    if callee in member_fns:
                        calls.append({"line": c["line"], "call": ctx.functions[callee].name})
            # variables the component owns, plus timers/sockets named for it (a timer with no tick handler has no other evidence)
            spec = a.specs[comp]
            owned = {v for v in a.var_access if comp in a.exclusive_comps(v)} | {v for v in a.var_access if spec.var_match(v) and re.search(r"timer|udp|socket", v)}
            stops = []
            for mm in ctx.members:
                if start <= mm["line"] <= end and mm["member"] in ("Stop", "Dispose", "Close", "Hide"):
                    tv = mm["target"].lower().replace("$script:", "").lstrip("$")
                    if tv in owned:
                        stops.append({"line": mm["line"], "op": f"{mm['target']}.{mm['member']}()"})
            if calls or stops:
                rows.append({"where": u.name, "why": why, "calls": calls[:8], "stops": stops[:8]})
        return {"teardown_functions": teardown, "called_during_exit": rows}

    # ---- 9. scope risks ----------------------------------------------------------------------------------------------------------
    def scope_risks(self, comp: str) -> dict:
        a, ctx = self.a, self.ctx
        members = [u for u in a.members(comp) if u.kind in ("function", "main-handler")]

        def lines_in(src: list[int]) -> list[dict]:
            out = []
            for ln in src:
                u = a.unit_at_line(ln)
                if any(m.key == u.key or (u.kind == "function" and m.kind == "function" and m.line <= ln <= m.end) for m in members):
                    out.append({"line": ln, "unit": u.name, "text": self.lines_text(ln, 100)})
            return out

        member_ranges = [(u.line, u.end) for u in members]
        in_members = lambda ln: any(s <= ln <= e for s, e in member_ranges)  # noqa: E731
        dyn = [c for c in ctx.calls if c.get("dynamic") and in_members(c["line"])]
        closures = [m for m in ctx.member_calls if m["member"] == "GetNewClosure" and in_members(m["line"])]
        add_type = [c for c in ctx.calls if c["name"].lower() == "add-type" and in_members(c["line"])]
        dups, seen_dups = [], set()
        for u in members:
            if u.kind != "function" or u.name.lower() in seen_dups:
                continue
            idxs = ctx.fn_index[ctx.functions[u.fn].name.lower()]
            if len(idxs) > 1:
                seen_dups.add(u.name.lower())
                dups.append({"name": u.name, "definitions": [{"line": ctx.functions[i].start, "runspace_local": ctx.functions[i].rs >= 0} for i in idxs]})
        nested = [{"name": u.name, "parent": ctx.functions[ctx.functions[u.fn].parent].name} for u in a.members(comp) if u.kind == "function" and u.nested]
        conditional = [u.name for u in members if u.kind == "function" and ctx.functions[u.fn].conditional]
        return {
            "global_scope_variables": cap(lines_in(a.global_lines), 20),
            "script_path_dependent_code": cap(lines_in(a.scope_lines), 20),
            "dynamic_invocations": cap([{"line": c["line"], "unit": a.unit_at_line(c["line"]).name, "text": c["text"][:80]} for c in dyn], 20),
            "closures": cap([{"line": c["line"], "unit": a.unit_at_line(c["line"]).name} for c in closures], 20),
            "add_type_in_members": cap([{"line": c["line"], "unit": a.unit_at_line(c["line"]).name, "kind": c.get("at")} for c in add_type], 20),
            "duplicate_definitions": dups,
            "nested_functions": nested,
            "conditionally_defined": conditional,
        }

    # ---- 10. movability, order, shared utilities -------------------------------------------------------------------------------------
    def movability(self, comp: str, fn_rows: list[dict]) -> list[dict]:
        a = self.a
        out = []
        for r in fn_rows:
            others = set(r["other_components"])
            callee_comps = {x["component"] for x in r["callees_outside"]} - {"main", comp}
            foreign_vars = set(r["variables"]["foreign_components"])
            cross = sorted(others | callee_comps | foreign_vars)
            infra = r["variables"]["homes"].get("infrastructure", 0)
            if cross:
                grade = "C"
                note = "depends on or is shared with another component: " + ", ".join(cross)
            elif infra or r["callees_outside"]:
                grade = "B"
                note = "uses main-application state or helpers (same-scope dot-sourcing keeps these working)"
            else:
                grade = "A"
                note = "self-contained"
            out.append({"name": r["name"], "grade": grade, "note": note})
        return out

    def extraction_order(self, comp: str) -> list[dict]:
        """Levels over the component's own call graph: level 0 calls nothing else in the component; a function is one level above its deepest callee."""
        a = self.a
        members = [u for u in a.members(comp) if u.kind == "function" and not u.nested]
        keys = {u.key for u in members}
        deps = {u.key: {a.fn_unit[c].key for c in a.callees.get(u.key, ()) if a.fn_unit[c].key in keys} - {u.key} for u in members}
        level: dict[str, int] = {}
        visiting: set[str] = set()

        def lv(k: str) -> int:
            if k in level:
                return level[k]
            if k in visiting:
                return 0  # cycle: broken here
            visiting.add(k)
            level[k] = 1 + max((lv(d) for d in deps[k]), default=-1)
            visiting.discard(k)
            return level[k]

        for k in deps:
            lv(k)
        by: dict[int, list[str]] = defaultdict(list)
        for k, n in level.items():
            by[n].append(a.units[k].name)
        return [{"level": n, "functions": sorted(set(v))} for n, v in sorted(by.items())]

    def shared_utilities(self, comp: str) -> dict:
        a, ctx = self.a, self.ctx
        member_keys = {u.key for u in a.members(comp)}
        used: dict[int, dict] = {}
        for u in a.members(comp):
            for callee in sorted(a.callees.get(u.key, ())):
                ck = a.fn_unit[callee].key
                if ck in member_keys:
                    continue
                d = used.setdefault(callee, {"calls": 0, "from": set()})
                d["calls"] += len(a.call_sites[(u.key, callee)])
                d["from"].add(u.name)
        rows = []
        for callee, d in used.items():
            f = ctx.functions[callee]
            other_callers = {k for k in a.callers.get(callee, ()) if k not in member_keys}
            comps_using = {self.comp_of(a.units[k]) for k in a.callers.get(callee, ())}
            single = len(other_callers) == 0
            shared = len(other_callers) >= 3 or f.area in SHARED_UTILITY_AREAS
            rows.append(
                {
                    "name": f.name,
                    "line": f.start,
                    "area_by_name": f.area,
                    "calls_from_component": d["calls"],
                    "component_functions_calling": len(d["from"]),
                    "other_units_calling": len(other_callers),
                    "components_using": sorted(comps_using),
                    "verdict": "shared utility: retain in main" if shared else "used only by this component: could move with it" if single else "shared with a few units: retain in main unless those callers are also moved",
                }
            )
        return {"outbound": sorted(rows, key=lambda r: (-r["other_units_calling"], r["name"]))}

    def large_unit_regions(self, comp: str, min_loc: int = 300, gap: int = 25) -> list[dict]:
        """Where the component's code sits inside large units it does not belong to (the settings dialog, the preview shell, the
        settings persistence functions). Only lines about this component alone are grouped; `gap` merges nearby lines."""
        a = self.a
        out = []
        for u in sorted(a.units.values(), key=lambda u: u.line):
            if u.kind == "main" or u.nested or a.rel[comp].get(u.key) in MEMBER_VERDICTS or u.end - u.line + 1 < min_loc:
                continue
            per_line = a.line_evidence(u.line, u.end, (comp,))
            if not per_line:
                continue
            regs: list[dict] = []
            for ln in sorted(per_line):
                if regs and ln - regs[-1]["end"] <= gap:
                    regs[-1]["end"] = ln
                    regs[-1]["evidence_lines"] += 1
                else:
                    regs.append({"start": ln, "end": ln, "evidence_lines": 1})
            out.append(
                {
                    "unit": u.name,
                    "line": u.line,
                    "loc": u.end - u.line + 1,
                    "evidence_lines": len(per_line),
                    "regions": [{**r, "first_line": self.lines_text(r["start"], 90)} for r in regs],
                }
            )
        return out

    def obs_driving_calls(self, target: str = "xr", other: str = "obs", window: int = 12) -> list[dict]:
        """Calls into `target` that `other` code makes (kind `exact`: the caller is a member of `other`) or that sit next to a call
        into `other` in the same unit (kind `adjacent`: a real OBS call within `window` lines, nothing about settings or variables).
        Adjacent sites are sequences worth checking, not proof that one drives the other."""
        a, ctx = self.a, self.ctx
        target_fns = {u.fn for u in a.members(target) if u.kind == "function"}
        other_fns = {u.fn for u in a.members(other) if u.kind == "function"}
        other_members = {u.key for u in a.members(other)}
        target_members = {u.key for u in a.members(target)}

        def owner(c: dict) -> Unit:
            u = a.unit_of(c["fn"], c["h"])
            return a.unit_at_line(c["line"]) if u.key == "main" else u

        other_calls: dict[str, list[int]] = defaultdict(list)
        for c in ctx.calls:
            if c.get("dynamic"):
                continue
            callee = ctx.resolve_function(c["name"], c["line"], c["h"])
            if callee in other_fns:
                other_calls[owner(c).key].append(c["line"])
        out = []
        for c in ctx.calls:
            if c.get("dynamic"):
                continue
            callee = ctx.resolve_function(c["name"], c["line"], c["h"])
            if callee not in target_fns:
                continue
            u = owner(c)
            if u.key in target_members:
                continue
            if u.key in other_members:
                kind = "exact"
            elif any(abs(ln - c["line"]) <= window for ln in other_calls.get(u.key, ())):
                kind = "adjacent"
            else:
                continue
            out.append({"unit": u.name, "component": self.comp_of(u), "calls": ctx.functions[callee].name, "line": c["line"], "kind": kind})
        return sorted(out, key=lambda r: (r["kind"], r["line"]))

    def touchers(self, comp: str) -> list[dict]:
        """Units outside the component that call it, own its state, or read its settings: its consumers. A unit that serves
        only this component (touches no other) and is small is a candidate to move with it; everything else stays."""
        a, ctx = self.a, self.ctx
        spec = a.specs[comp]
        member_fns = {u.fn: u for u in a.members(comp) if u.kind == "function"}
        owned = {v for v in a.var_access if comp in a.exclusive_comps(v)}
        rows = []
        for u in a.units.values():
            if u.kind == "main" or u.nested or a.rel[comp].get(u.key) in MEMBER_VERDICTS:
                continue
            calls = sorted({ctx.functions[c].name for c in a.callees.get(u.key, ()) if c in member_fns})
            vars_ = sorted(a.disp(v) for v in owned if u.key in a.var_access[v])
            keys = sorted({k for _, _sec, k, _w in a.cfg_in(spec.cfg_section, u.line, u.end) if k})
            if not (calls or vars_ or keys):
                continue
            touched = self.range_components(u.line, u.end)
            rows.append(
                {
                    "unit": u.name,
                    "kind": u.kind,
                    "line": u.line,
                    "loc": u.end - u.line + 1,
                    "area_by_name": ctx.functions[u.fn].area if u.kind == "function" else "-",
                    "calls": calls[:8],
                    "owned_variables": vars_[:8],
                    "settings_keys": keys[:8],
                    "other_components_touched": sorted(touched - {comp}),
                    "serves_only_this_component": touched == {comp},
                }
            )
        return sorted(rows, key=lambda r: (not r["serves_only_this_component"], r["line"]))

    def interface(self, comp: str, fn_rows: list[dict]) -> list[dict]:
        """Component functions the rest of the script calls: the surface that must keep working after a move."""
        out = []
        for r in fn_rows:
            if r["callers_outside"]:
                out.append({"name": r["name"], "line": r["line"], "callers": r["callers_outside"]})
        return out

