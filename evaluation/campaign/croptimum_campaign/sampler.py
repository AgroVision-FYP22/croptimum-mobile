"""Whole-app memory sampler with explicit timing and limitations."""

from __future__ import annotations

import re
import threading
import time
from typing import Callable

SAMPLE_COMMAND_MARK = "---CROPTIMUM-STATUS---"


def _kib(pattern: str, text: str) -> int | None:
    match = re.search(pattern, text)
    return int(match.group(1)) if match else None


def parse_memory_output(text: str) -> dict:
    """Parse `dumpsys meminfo <pid>` followed by `/proc/<pid>/status`.

    Anything that is not readable is None; the sampler never substitutes zero.
    PSS and RSS are different measures: PSS apportions shared pages across the
    processes sharing them, RSS counts every resident page."""
    meminfo, _, status = text.partition(SAMPLE_COMMAND_MARK)
    pss = _kib(r"TOTAL PSS:\s*(\d+)", meminfo)
    if pss is None:
        pss = _kib(r"(?m)^\s*TOTAL\s+(\d+)", meminfo)
    return {
        "pssKiB": pss,
        "swapPssKiB": _kib(r"TOTAL SWAP PSS:\s*(\d+)", meminfo),
        "rssKiB": _kib(r"VmRSS:\s*(\d+)\s*kB", status),
        "rssHighWaterKiB": _kib(r"VmHWM:\s*(\d+)\s*kB", status),
        "rssAnonKiB": _kib(r"RssAnon:\s*(\d+)\s*kB", status),
        "rssFileKiB": _kib(r"RssFile:\s*(\d+)\s*kB", status),
        "rssShmemKiB": _kib(r"RssShmem:\s*(\d+)\s*kB", status),
        "swapKiB": _kib(r"VmSwap:\s*(\d+)\s*kB", status),
    }


class MemorySampler:
    """Poll ``read()`` on a thread, recording every sample with its own timing.

    Each sample records when the read started and ended (monotonic ns), so the
    effective interval and the read's own cost are visible. Nothing is
    discarded: peaks are derived from the full series afterwards."""

    def __init__(
        self,
        read: Callable[[], dict],
        interval_s: float,
        emit: Callable[[dict], None],
        clock: Callable[[], int] = time.monotonic_ns,
    ):
        if interval_s <= 0:
            raise ValueError("interval must be positive")
        self.read = read
        self.interval_s = interval_s
        self.emit = emit
        self.clock = clock
        self.samples: list[dict] = []
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None

    def sample_once(self) -> dict:
        start = self.clock()
        try:
            values = self.read()
            error = None
        except Exception as exc:  # recorded, never swallowed silently
            values, error = {}, f"{type(exc).__name__}: {exc}"
        end = self.clock()
        record = {"tStartNs": start, "tEndNs": end, "readMs": (end - start) / 1e6,
                  "intervalRequestedMs": self.interval_s * 1000, **values}
        if error:
            record["error"] = error
        self.samples.append(record)
        self.emit(record)
        return record

    def start(self) -> None:
        def loop() -> None:
            while not self._stop.is_set():
                self.sample_once()
                self._stop.wait(self.interval_s)

        self._thread = threading.Thread(target=loop, name="memory-sampler", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        if self._thread:
            self._thread.join(timeout=30)


def summarise_samples(samples: list[dict], launch_ns: int | None = None) -> dict:
    """Peaks, spacing and limitations of a sample series."""
    def peak(key: str) -> int | None:
        values = [s[key] for s in samples if s.get(key) is not None]
        return max(values) if values else None

    starts = [s["tStartNs"] for s in samples]
    gaps = [(b - a) / 1e6 for a, b in zip(starts, starts[1:])]
    gaps_sorted = sorted(gaps)
    median_gap = gaps_sorted[len(gaps_sorted) // 2] if gaps_sorted else None
    unreadable = {
        key: sum(1 for s in samples if s.get(key) is None)
        for key in ("pssKiB", "rssKiB", "rssAnonKiB", "rssFileKiB", "swapKiB")
    }
    return {
        "count": len(samples),
        "peakSampledPssKiB": peak("pssKiB"),
        "peakSampledRssKiB": peak("rssKiB"),
        "processRssHighWaterKiB": peak("rssHighWaterKiB"),
        "peakSampledSwapKiB": peak("swapKiB"),
        "medianEffectiveIntervalMs": median_gap,
        "maxGapMs": max(gaps) if gaps else None,
        "medianReadMs": sorted(s["readMs"] for s in samples)[len(samples) // 2] if samples else None,
        "firstSampleDelayMs": ((starts[0] - launch_ns) / 1e6) if samples and launch_ns else None,
        "unreadableCounts": unreadable,
        "limitations": [
            "PSS peak is a sampled value; brief peaks between samples are missed.",
            "VmHWM is the kernel's RSS high-water mark, not a sampled PSS peak.",
            "Samples taken after process discovery can miss startup peaks.",
            "Logical cache occupancy is not physical memory; compare only with these samples.",
        ],
    }
