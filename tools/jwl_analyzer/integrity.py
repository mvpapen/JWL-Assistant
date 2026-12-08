"""Integrity manifest for preserved reports and the JWL Assistant script.

    python integrity.py record   # write reports/integrity_manifest.json (hashes of preserved folders + app script)
    python integrity.py verify   # compare current files against the manifest; exit 1 on any difference

Preserved folders are never written to by the analyzer; this proves it. The manifest lives in reports/ (not
inside a preserved folder) so recording it cannot alter what it protects.
"""

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPORTS = ROOT / "reports"
MANIFEST = REPORTS / "integrity_manifest.json"
APP_GLOB = "JWL+OBS Assistant v7.1.0.ps1"
PRESERVED = ["baseline_v0.1.0", "JWL_OBS_Assistant_v7.1.0", "stage1_v0.2.0", "stage2_v0.3.0"]


def sha(path: Path) -> str:
    h = hashlib.sha256()
    h.update(path.read_bytes())
    return h.hexdigest()


def snapshot() -> dict:
    out: dict = {"folders": {}, "app": {}}
    for name in PRESERVED:
        d = REPORTS / name
        if d.is_dir():
            out["folders"][name] = {p.name: sha(p) for p in sorted(d.iterdir()) if p.is_file()}
    app = ROOT.parent.parent / APP_GLOB
    if app.exists():
        out["app"] = {app.name: sha(app)}
    return out


def main(argv: list[str]) -> int:
    cmd = argv[0] if argv else "verify"
    cur = snapshot()
    if cmd == "record":
        MANIFEST.write_text(json.dumps(cur, indent=1), encoding="utf-8")
        files = sum(len(v) for v in cur["folders"].values())
        print(f"recorded {files} report files in {len(cur['folders'])} folders and {len(cur['app'])} app script")
        return 0
    old = json.loads(MANIFEST.read_text(encoding="utf-8"))
    problems = []
    for folder, files in old["folders"].items():
        for name, digest in files.items():
            now = cur["folders"].get(folder, {}).get(name)
            if now != digest:
                problems.append(f"{folder}/{name}: {'missing' if now is None else 'CHANGED'}")
        for name in cur["folders"].get(folder, {}):
            if name not in files:
                problems.append(f"{folder}/{name}: unexpected new file")
    if old["app"] != cur["app"]:
        problems.append(f"app script: {old['app']} -> {cur['app']}")
    if problems:
        print("INTEGRITY FAILURE")
        for p in problems:
            print(" ", p)
        return 1
    print(f"OK: {sum(len(v) for v in old['folders'].values())} report files and the app script match the manifest")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
