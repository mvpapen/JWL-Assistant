"""Runs the PowerShell AST extractor (read-only) and caches its JSON output by content hash."""

from __future__ import annotations

import hashlib
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

from .safety import sha256_file

PACKAGE_DIR = Path(__file__).resolve().parent
EXTRACTOR = PACKAGE_DIR / "extract_ast.ps1"
DEFAULT_CACHE = PACKAGE_DIR.parent / ".cache"


class ExtractError(RuntimeError):
    pass


def find_pwsh(explicit: str | None = None) -> str | None:
    """PowerShell 7+ is the primary parser. An explicit path that does not exist yields None."""
    if explicit:
        return shutil.which(explicit)
    return shutil.which("pwsh")


def find_windows_powershell() -> str | None:
    return shutil.which("powershell")


def _cache_key(target: Path, mode: str, host: str) -> str:
    h = hashlib.sha256()
    h.update(sha256_file(target).encode())
    h.update(sha256_file(EXTRACTOR).encode())
    h.update(f"{mode}:{host}".encode())
    return h.hexdigest()[:24]


def run_extractor(
    target: Path,
    host_exe: str,
    *,
    parse_only: bool = False,
    cache_dir: Path | None = DEFAULT_CACHE,
    timeout: int = 600,
) -> dict:
    """Parse `target` with the PowerShell parser and return the extractor JSON.

    The target is only read. The extractor writes exactly one file, the JSON output,
    into the cache directory (or a temp file when caching is disabled).
    """
    mode = "parse-only" if parse_only else "full"
    cached: Path | None = None
    if cache_dir is not None:
        cache_dir.mkdir(parents=True, exist_ok=True)
        cached = cache_dir / f"{target.stem.replace(' ', '_')}.{mode}.{_cache_key(target, mode, Path(host_exe).name)}.json"
        if cached.exists():
            try:
                return json.loads(cached.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                pass  # unreadable or truncated cache entry: extract again and overwrite it

    with tempfile.TemporaryDirectory(prefix="jwl_analyzer_") as tmp:
        out_file = Path(tmp) / "extract.json"
        cmd = [
            host_exe,
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(EXTRACTOR),
            "-Path",
            str(target),
            "-OutFile",
            str(out_file),
        ]
        if parse_only:
            cmd.append("-ParseOnly")
        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        except FileNotFoundError as e:
            raise ExtractError(f"PowerShell host not found: {host_exe}") from e
        except subprocess.TimeoutExpired as e:
            raise ExtractError(f"Extractor timed out after {timeout}s using {host_exe}") from e
        if proc.returncode != 0 or not out_file.exists():
            raise ExtractError(
                f"Extractor failed (exit {proc.returncode}) using {host_exe}:\n{proc.stderr.strip() or proc.stdout.strip()}"
            )
        data = json.loads(out_file.read_text(encoding="utf-8"))
        if cached is not None:
            staging = cached.with_name(cached.name + ".tmp")  # write-then-rename: never leave a half-written entry
            shutil.copyfile(out_file, staging)
            staging.replace(cached)
    return data
