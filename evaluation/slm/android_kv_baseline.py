"""Collect full-prefill benchmark events and sampled Android app memory."""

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
MARKER = "KvBaseline "


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--serial", required=True)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--model-sha256", required=True)
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--already-installed", action="store_true",
                        help="Use the installed app without reinstalling; verify it matches the APK")
    parser.add_argument("--interval", type=float, default=2)
    parser.add_argument("--timeout", type=int, default=600)
    args = parser.parse_args()
    if args.interval <= 0 or args.timeout <= 0:
        parser.error("interval and timeout must be positive")

    adb = [args.adb, "-s", args.serial]

    def command(*parts, check=True):
        result = subprocess.run(
            [*adb, *parts], capture_output=True, text=True,
            encoding="utf-8", errors="replace"
        )
        if check and result.returncode:
            raise RuntimeError(f"adb {' '.join(parts)} failed: {result.stderr.strip()}")
        return result.stdout.strip()

    if not args.already_installed:
        command("install", "-r", str(args.apk))
    package_info = command("shell", "run-as", PACKAGE, "sha256sum",
                           "no_backup/Qwen_Qwen3-0.6B-Q4_K_M.gguf")
    if package_info.split()[0].lower() != args.model_sha256.lower():
        raise SystemExit("Installed model checksum does not match the supplied hash")
    with args.apk.open("rb") as apk:
        apk_hash = hashlib.file_digest(apk, "sha256").hexdigest()
    root = Path(__file__).resolve().parents[2]
    fixture_source = root / "apps/mobile/lib/kv_baseline.dart"
    with fixture_source.open("rb") as source:
        fixture_hash = hashlib.file_digest(source, "sha256").hexdigest()
    commit = subprocess.run(
        ["git", "-C", str(root), "rev-parse", "HEAD"],
        capture_output=True, text=True, encoding="utf-8"
    )
    config = {
        "serial": args.serial,
        "device": command("shell", "getprop", "ro.product.model"),
        "android": command("shell", "getprop", "ro.build.version.release"),
        "androidApi": command("shell", "getprop", "ro.build.version.sdk"),
        "abi": command("shell", "getprop", "ro.product.cpu.abi"),
        "apkSha256": apk_hash,
        "apkInstalledByRunner": not args.already_installed,
        "fixtureSourceSha256": fixture_hash,
        "repositoryCommit": commit.stdout.strip() if commit.returncode == 0 else None,
        "modelSha256": args.model_sha256.lower(),
        "model": "Qwen_Qwen3-0.6B-Q4_K_M",
        "runtimeRevision": "09c1410642fa0395ca234571980093bc5c7f2ef5",
        "policy": "full_prefill",
        "threads": 2,
        "contextTokens": 2048,
        "decoding": "greedy",
        "memorySamplingIntervalSeconds": args.interval,
        "startedUtc": datetime.now(timezone.utc).isoformat(),
        "osFileCache": "uncontrolled",
    }
    command("shell", "am", "force-stop", PACKAGE)
    command("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
    pid = command("shell", "pidof", PACKAGE)
    if not pid or len(pid.split()) != 1:
        raise SystemExit("Could not identify one benchmark app process")

    samples = []
    stop = threading.Event()
    start = time.monotonic()

    def sample():
        while not stop.is_set():
            output = command("shell", "dumpsys", "meminfo", pid, check=False)
            match = re.search(r"TOTAL PSS:\s*(\d+)", output)
            status = command("shell", "cat", f"/proc/{pid}/status", check=False)
            rss = re.search(r"VmRSS:\s*(\d+)\s*kB", status)
            high_water = re.search(r"VmHWM:\s*(\d+)\s*kB", status)
            samples.append({
                "elapsedMs": round((time.monotonic() - start) * 1000),
                "pssKiB": int(match.group(1)) if match else None,
                "rssKiB": int(rss.group(1)) if rss else None,
                "rssHighWaterKiB": int(high_water.group(1)) if high_water else None,
            })
            stop.wait(args.interval)

    thread = threading.Thread(target=sample)
    thread.start()
    events = []
    completed = False
    try:
        while time.monotonic() - start < args.timeout:
            log = command("logcat", "-d", "--pid", pid, "-s", "flutter:I")
            events = [
                json.loads(line.split(MARKER, 1)[1])
                for line in log.splitlines() if MARKER in line
            ]
            if any(event.get("event") == "complete" for event in events):
                completed = True
                break
            if not command("shell", "pidof", PACKAGE, check=False):
                break
            time.sleep(1)
    finally:
        stop.set()
        thread.join()
        pss = [sample["pssKiB"] for sample in samples if sample["pssKiB"] is not None]
        rss = [sample["rssKiB"] for sample in samples if sample["rssKiB"] is not None]
        hwm = [sample["rssHighWaterKiB"] for sample in samples
               if sample["rssHighWaterKiB"] is not None]
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps({
            "configuration": config,
            "completed": completed,
            "events": events,
            "peakSampledPssKiB": max(pss) if pss else None,
            "peakSampledRssKiB": max(rss) if rss else None,
            "processRssHighWaterKiB": max(hwm) if hwm else None,
            "memorySamples": samples,
        }, indent=2), encoding="utf-8")
    if not completed:
        raise SystemExit("Benchmark did not complete; partial results were saved")


if __name__ == "__main__":
    main()
