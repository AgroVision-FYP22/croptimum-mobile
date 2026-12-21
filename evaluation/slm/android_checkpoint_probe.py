"""Verify the debug LFM2 fixed-prefix probe across separate app processes."""

import argparse
import json
from pathlib import Path
import subprocess
import time


PACKAGE = "org.croptimum.croptimum_mobile"
MARKER = "KvCheckpointProbe "


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--serial", required=True)
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=300)
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("timeout must be positive")
    adb = [args.adb, "-s", args.serial]

    def call(*parts):
        result = subprocess.run([*adb, *parts], capture_output=True, text=True,
                                encoding="utf-8", errors="replace")
        if result.returncode:
            raise RuntimeError(f"adb {' '.join(parts)} failed: {result.stderr}")
        return result.stdout.strip()

    call("shell", "am", "force-stop", PACKAGE)
    call("shell", "run-as", PACKAGE, "rm", "-f", "cache/planner-prefix-probe.bin")
    call("shell", "run-as", PACKAGE, "rm", "-f", "cache/planner-prefix-probe.bin.pos")
    results = []
    args.output.parent.mkdir(parents=True, exist_ok=True)
    for stage in ("save", "restore"):
        call("shell", "am", "force-stop", PACKAGE)
        call("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
        pid = call("shell", "pidof", PACKAGE)
        deadline = time.monotonic() + args.timeout
        while time.monotonic() < deadline:
            log = call("logcat", "-d", "--pid", pid, "-s", "flutter:I")
            entries = [json.loads(line.split(MARKER, 1)[1])
                       for line in log.splitlines() if MARKER in line]
            if entries:
                result = entries[-1]
                results.append(result)
                args.output.write_text(json.dumps(results, indent=2), encoding="utf-8")
                if result.get("stage") != stage:
                    raise RuntimeError(f"Expected {stage}, received {result}")
                break
            time.sleep(1)
        else:
            raise TimeoutError(f"No {stage} result within {args.timeout} seconds")
    first, second = results
    if (first["prefixTokens"] != second["prefixTokens"] or
            first["outputTokens"] != second["outputTokens"] or
            first["secondOutputTokens"] != second["secondOutputTokens"] or
            not second["mismatchRejected"] or
            first["outputTokens"] != second["mismatchFallbackTokens"] or
            not second["corruptRejected"] or
            first["outputTokens"] != second["corruptFallbackTokens"]):
        raise SystemExit("Checkpoint verification failed; inspect the saved results")
    print(f"Verified {first['prefixTokens']} prefix tokens, "
          f"{first['bytes']} checkpoint bytes and "
          f"{len(first['outputTokens'])} identical generated tokens per fixture; "
          "mismatch and corruption fallbacks passed.")


if __name__ == "__main__":
    main()
