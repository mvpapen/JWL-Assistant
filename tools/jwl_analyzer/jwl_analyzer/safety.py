"""Safety helpers that keep the analyzer strictly read-only with respect to the target script."""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from pathlib import Path


class SafetyError(RuntimeError):
    pass


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def read_source_text(path: Path) -> str:
    """Read the target as text. The file is opened read-only in binary mode."""
    raw = path.read_bytes()
    for enc in ("utf-8-sig", "cp1252"):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            continue
    return raw.decode("utf-8", errors="replace")


def validate_output_dir(target: Path, out_dir: Path) -> Path:
    """Refuse output locations that could touch or sit beside the analyzed script.

    Reports must never be written into the directory that directly contains the target
    (so a stray file can never collide with the application's own files).
    """
    target = target.resolve()
    out_dir = out_dir.resolve()
    if out_dir == target.parent:
        raise SafetyError(
            f"Output directory must not be the directory that contains the target ({target.parent}). "
            "Choose a sub-directory such as tools/jwl_analyzer/reports/<name>."
        )
    if out_dir == target or target in out_dir.parents:
        raise SafetyError("Output directory must not be the target file or inside it.")
    return out_dir


@dataclass
class ReadOnlyGuard:
    """Records the target's fingerprint at start and verifies it is unchanged at the end."""

    target: Path
    sha256_before: str = ""
    size_before: int = 0
    mtime_before: int = 0

    def __enter__(self) -> "ReadOnlyGuard":
        st = self.target.stat()
        self.size_before, self.mtime_before = st.st_size, st.st_mtime_ns
        self.sha256_before = sha256_file(self.target)
        return self

    def verify(self) -> str:
        after = sha256_file(self.target)
        if after != self.sha256_before:
            raise SafetyError(f"Target file changed during analysis: {self.target}")
        return after

    def __exit__(self, exc_type, exc, tb) -> None:
        return None
