"""Event-log parsing and crash-safe artifact writers."""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

# Markers the app prints through debugPrint (visible in logcat as `flutter` lines).
MARKERS = {
    "KvEvent ": "kv",              # role KV controller decisions/outcomes
    "KvBaseline ": "baseline",     # full-prefill baseline entry point
    "CroptimumTiming ": "timing",  # turn/task/planner timings (CROPTIMUM_TRACE_TIMINGS)
    "CroptimumResearch ": "research",  # research/1 events (turn outcome, roles, clock anchor)
}


def parse_log_line(line: str) -> tuple[str, dict] | None:
    """Return (channel, payload) for a research marker line, else None.

    Lines whose JSON is malformed are reported as channel ``malformed`` so that
    they stay visible instead of vanishing."""
    for marker, channel in MARKERS.items():
        index = line.find(marker)
        if index < 0:
            continue
        text = line[index + len(marker):].strip()
        try:
            payload = json.loads(text)
        except json.JSONDecodeError:
            return "malformed", {"marker": marker.strip(), "lineLength": len(line)}
        if isinstance(payload, dict):
            return channel, payload
        return "malformed", {"marker": marker.strip(), "lineLength": len(line)}
    return None


class JsonlWriter:
    """Append-only JSON Lines file, created exclusively and fsynced per record."""

    def __init__(self, path: Path):
        self.path = Path(path)
        self._fh = open(self.path, "x", encoding="utf-8")
        self.count = 0

    def write(self, record: dict[str, Any]) -> None:
        self._fh.write(json.dumps(record, sort_keys=True, ensure_ascii=False) + "\n")
        self._fh.flush()
        os.fsync(self._fh.fileno())
        self.count += 1

    def close(self) -> None:
        if not self._fh.closed:
            self._fh.close()

    def __enter__(self) -> "JsonlWriter":
        return self

    def __exit__(self, *exc) -> None:
        self.close()


def atomic_write_json(path: Path, value: Any, *, overwrite: bool = False) -> None:
    """Write via a temporary file and rename so readers never see a half file."""
    path = Path(path)
    if path.exists() and not overwrite:
        raise FileExistsError(f"refusing to overwrite {path}")
    tmp = path.with_name(path.name + ".tmp")
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(value, fh, indent=2, sort_keys=True, ensure_ascii=False)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, path)


def create_run_dir(base: Path, run_id: str) -> Path:
    """Create a fresh run directory; never reuse or overwrite an existing one."""
    path = Path(base) / run_id
    path.mkdir(parents=True, exist_ok=False)
    return path
