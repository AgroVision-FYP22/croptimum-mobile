"""Verify production host checkpoint creation and recovery across app restarts."""

import argparse
import json
from pathlib import Path
import subprocess
import time


PACKAGE = "org.croptimum.croptimum_mobile"
MARKER = "KvHostCheckpointProbe "


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--serial", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=900)
    args = parser.parse_args()
    adb = [args.adb, "-s", args.serial]

    def call(*parts):
        result = subprocess.run([*adb, *parts], capture_output=True, text=True,
                                encoding="utf-8", errors="replace", timeout=60)
        if result.returncode:
            raise RuntimeError(f"adb {' '.join(parts)} failed: {result.stderr}")
        return result.stdout.strip()

    call("shell", "am", "force-stop", PACKAGE)
    for filename in ("planner.state", "planner.state.pos", "planner.json"):
        call("shell", "run-as", PACKAGE, "rm", "-f", f"cache/role-checkpoint-test/{filename}")
    reports = []
    args.output.parent.mkdir(parents=True, exist_ok=True)
    for stage in ("create", "restore"):
        call("shell", "am", "force-stop", PACKAGE)
        call("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
        pid = call("shell", "pidof", PACKAGE)
        deadline = time.monotonic() + args.timeout
        while time.monotonic() < deadline:
            log = call("logcat", "-d", "--pid", pid, "-s", "flutter:I")
            entries = [json.loads(line.split(MARKER, 1)[1])
                       for line in log.splitlines() if MARKER in line]
            if entries:
                report = entries[-1]
                reports.append(report)
                args.output.write_text(json.dumps(reports, indent=2), encoding="utf-8")
                if report.get("stage") != stage:
                    raise RuntimeError(f"Expected {stage}, received {report}")
                break
            time.sleep(1)
        else:
            raise TimeoutError(f"No {stage} result within {args.timeout} seconds")
    if (reports[0]["output"] != reports[1]["output"] or
            not reports[1].get("corruptFallback") or
            not reports[1].get("recreated")):
        raise SystemExit("Host checkpoint verification failed")
    print("Host checkpoint creation, restart restore, corruption fallback, and rebuild passed.")


if __name__ == "__main__":
    main()
