"""Collect the debug LFM2 multi-sequence and Android memory probe."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import subprocess
import threading
import time


PACKAGE = "org.croptimum.croptimum_mobile"
MARKER = "KvMultiProbe "
MODEL_SHA = "684e8406dc13321452b3f6aeca432776e2a6a7e1ad6c23f7887b8fe3efbe2efa"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--serial", required=True)
    parser.add_argument("--apk", required=True, type=Path,
                        help="APK already installed on the device")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--interval", type=float, default=2)
    parser.add_argument("--timeout", type=int, default=1200)
    parser.add_argument("--copy-only", action="store_true",
                        help="APK was built with KV_MULTI_COPY_ONLY=true")
    args = parser.parse_args()
    if args.interval <= 0 or args.timeout <= 0:
        parser.error("interval and timeout must be positive")

    adb = [args.adb, "-s", args.serial]

    def call(*parts, check=True):
        result = subprocess.run([*adb, *parts], capture_output=True, text=True,
                                encoding="utf-8", errors="replace", timeout=30)
        if check and result.returncode:
            raise RuntimeError(f"adb {' '.join(parts)} failed: {result.stderr}")
        return result.stdout.strip()

    installed_hash = call("shell", "run-as", PACKAGE, "sha256sum",
                          "no_backup/LFM2-700M-Q4_K_M.gguf").split()[0]
    if installed_hash != MODEL_SHA:
        raise SystemExit("Installed LFM2 model checksum does not match")
    with args.apk.open("rb") as apk:
        apk_hash = hashlib.file_digest(apk, "sha256").hexdigest()
    root = Path(__file__).resolve().parents[2]
    with (root / "apps/mobile/lib/kv_multi_probe.dart").open("rb") as source:
        fixture_hash = hashlib.file_digest(source, "sha256").hexdigest()
    commit = subprocess.run(["git", "-C", str(root), "rev-parse", "HEAD"],
                            capture_output=True, text=True, encoding="utf-8")
    config = {
        "serial": args.serial,
        "device": call("shell", "getprop", "ro.product.model"),
        "android": call("shell", "getprop", "ro.build.version.release"),
        "abi": call("shell", "getprop", "ro.product.cpu.abi"),
        "apkSha256": apk_hash,
        "apkMatchesInstalled": "not independently verified",
        "fixtureSourceSha256": fixture_hash,
        "repositoryCommit": commit.stdout.strip() if commit.returncode == 0 else None,
        "modelSha256": MODEL_SHA,
        "runtimeRevision": "09c1410642fa0395ca234571980093bc5c7f2ef5",
        "threads": 2,
        "requestedCapacities": [2048] if args.copy_only else [2048, 1024],
        "sequenceLimits": [4] if args.copy_only else [3, 4],
        "copyOnly": args.copy_only,
        "memorySamplingIntervalSeconds": args.interval,
        "startedUtc": datetime.now(timezone.utc).isoformat(),
        "osFileCache": "uncontrolled",
    }
    call("shell", "am", "force-stop", PACKAGE)
    call("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
    pid = call("shell", "pidof", PACKAGE)
    if len(pid.split()) != 1:
        raise SystemExit("Could not identify the probe app process")
    samples = []
    stop = threading.Event()
    started = time.monotonic()

    def sample_memory():
        while not stop.is_set():
            try:
                memory = call("shell", "dumpsys", "meminfo", pid, check=False)
                status = call("shell", "cat", f"/proc/{pid}/status", check=False)
                pss = re.search(r"TOTAL PSS:\s*(\d+)", memory)
                rss = re.search(r"VmRSS:\s*(\d+)\s*kB", status)
                samples.append({
                    "elapsedMs": round((time.monotonic() - started) * 1000),
                    "pssKiB": int(pss.group(1)) if pss else None,
                    "rssKiB": int(rss.group(1)) if rss else None,
                })
            except (subprocess.TimeoutExpired, OSError) as error:
                samples.append({"elapsedMs": round((time.monotonic() - started) * 1000),
                                "error": str(error)})
            stop.wait(args.interval)

    thread = threading.Thread(target=sample_memory)
    thread.start()
    events = []
    terminal = None
    try:
        while time.monotonic() - started < args.timeout:
            log = call("logcat", "-d", "--pid", pid, "-s", "flutter:I")
            events = [json.loads(line.split(MARKER, 1)[1])
                      for line in log.splitlines() if MARKER in line]
            terminal = next((e for e in reversed(events)
                             if e.get("event") in ("complete", "error")), None)
            if terminal or not call("shell", "pidof", PACKAGE, check=False):
                break
            time.sleep(1)
    finally:
        stop.set()
        thread.join()
        pss = [s["pssKiB"] for s in samples if s.get("pssKiB") is not None]
        rss = [s["rssKiB"] for s in samples if s.get("rssKiB") is not None]
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps({
            "configuration": config,
            "terminal": terminal,
            "events": events,
            "peakSampledPssKiB": max(pss) if pss else None,
            "peakSampledRssKiB": max(rss) if rss else None,
            "memorySamples": samples,
        }, indent=2), encoding="utf-8")
    copies = [e for e in events if e.get("event") == "working_copy"]
    if (not terminal or terminal.get("event") != "complete" or
            not terminal.get("passed") or len(copies) != 3):
        raise SystemExit("Probe did not pass; inspect the saved partial results")
    print(f"Probe passed. Saved {len(events)} events and {len(samples)} memory samples.")


if __name__ == "__main__":
    main()
