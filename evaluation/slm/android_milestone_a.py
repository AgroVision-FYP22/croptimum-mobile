"""Run the Milestone A real-model fixture on an Android emulator or phone.

Builds nothing: install the APK first (see ANDROID_MILESTONE_A.md). Runs a
cold phase and, after a force-stop (a real process restart), a restart phase,
then writes one JSON artifact. Synthetic inputs only; no model weights and no
checkpoints are copied off the device.
"""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import time

PACKAGE = "org.croptimum.croptimum_mobile"
EXTERNAL = f"/sdcard/Android/data/{PACKAGE}/files"
ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--serial", required=True)
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--timeout", type=int, default=5400)
    args = parser.parse_args()
    adb = [args.adb, "-s", args.serial]

    def call(*parts, check=True, timeout=120):
        result = subprocess.run([*adb, *parts], capture_output=True, text=True,
                                encoding="utf-8", errors="replace", timeout=timeout)
        if check and result.returncode:
            raise RuntimeError(f"adb {' '.join(parts)} failed: {result.stderr}")
        return result.stdout

    def prop(name):
        return call("shell", "getprop", name, check=False).strip()

    def git(*parts):
        return subprocess.run(["git", *parts], cwd=ROOT, capture_output=True,
                              text=True).stdout.strip()

    def run_phase(phase):
        with tempfile.TemporaryDirectory() as temp:
            marker = Path(temp) / "milestone_a_phase.txt"
            marker.write_text(phase)
            call("shell", "mkdir", "-p", EXTERNAL)
            call("push", str(marker), f"{EXTERNAL}/milestone_a_phase.txt")
        call("shell", "rm", "-f", f"{EXTERNAL}/milestone_a_{phase}.json")
        call("shell", "am", "force-stop", PACKAGE)
        call("logcat", "-c")
        call("shell", "am", "start", "-n", f"{PACKAGE}/.MainActivity")
        deadline = time.time() + args.timeout
        while time.time() < deadline:
            time.sleep(20)
            log = call("logcat", "-d", "-s", "flutter", check=False)
            if '"event":"written"' in log and f'"phase":"{phase}"' in log or (
                    '"event":"written"' in log):
                break
        else:
            raise TimeoutError(f"phase {phase} did not finish")
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp) / "result.json"
            call("pull", f"{EXTERNAL}/milestone_a_{phase}.json", str(out))
            return json.loads(out.read_text(encoding="utf-8"))

    # Fresh production checkpoints, so the cold phase creates them.
    call("shell", "run-as", PACKAGE, "sh", "-c",
         "rm -f no_backup/role-checkpoints/*", check=False)
    call("shell", "mkdir", "-p", EXTERNAL)
    call("push", str(ROOT / "evaluation/slm/unsupported_claims_v1.json"),
         f"{EXTERNAL}/unsupported_claims_v1.json")

    started = datetime.now(timezone.utc).isoformat()
    cold = run_phase("cold")
    restart = run_phase("restart")

    def turns(result):
        return {e["label"]: e for e in result["events"] if e.get("event") == "turn"}

    cold_turns, restart_turns = turns(cold), turns(restart)
    cross = {}
    for label, turn in restart_turns.items():
        before = cold_turns.get(label)
        if before is None:
            continue
        cross[label] = [
            {"role": a["role"], "coldPath": b["cachePath"],
             "restartPath": a["cachePath"],
             "restartReusedTokens": a["reusedPromptTokens"],
             "outputsEqual": a["output"] == b["output"]}
            for a, b in zip(turn["calls"], before["calls"])
            if a["role"] == b["role"]
        ]

    status = git("status", "--porcelain")
    artifact = {
        "artifactVersion": 1,
        "kind": "croptimum.milestone_a.real_model_smoke",
        "caveat": ("Exact configuration of a small synthetic smoke run. One "
                   "emulator, frozen weather, a handful of inputs. It shows "
                   "whether the pipeline ran and what it did, not general "
                   "answer quality."),
        "startedAtUtc": started,
        "device": {
            "serial": args.serial,
            "model": prop("ro.product.model"),
            "abi": prop("ro.product.cpu.abi"),
            "sdk": prop("ro.build.version.sdk"),
            "fingerprint": prop("ro.build.fingerprint"),
            "qemu": prop("ro.kernel.qemu"),
        },
        "build": {
            "gitCommit": git("rev-parse", "HEAD"),
            "workingTreeDirty": bool(status),
            "apkSha256": hashlib.sha256(args.apk.read_bytes()).hexdigest(),
        },
        "restartCrossCheck": cross,
        "cold": cold,
        "restart": restart,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(artifact, indent=2, ensure_ascii=False),
                           encoding="utf-8")
    print(f"wrote {args.output}")


if __name__ == "__main__":
    main()
