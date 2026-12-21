"""ADB-backed driver and device-condition parsers.

Every query returns a provenance object; anything unreadable is recorded as
unavailable with a reason, never as a guessed value."""

from __future__ import annotations

import json
import re
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from typing import Callable

from .events import parse_log_line
from .plan import file_sha256
from .sampler import SAMPLE_COMMAND_MARK, parse_memory_output
from .spec import prov, unavailable

PACKAGE = "org.croptimum.croptimum_mobile"
RUN_CONFIG_REMOTE = "files/research/run.json"  # relative to the app's private dir


class AdbError(RuntimeError):
    pass


class Adb:
    """Thin wrapper; ``executor`` is injectable so tests need no device."""

    def __init__(self, serial: str, adb: str = "adb",
                 executor: Callable[[list[str]], tuple[int, str, str]] | None = None,
                 popen: Callable[..., subprocess.Popen] = subprocess.Popen):
        self.serial, self.adb, self.popen = serial, adb, popen
        self._executor = executor or self._run

    @staticmethod
    def _run(argv: list[str]) -> tuple[int, str, str]:
        r = subprocess.run(argv, capture_output=True, text=True, encoding="utf-8", errors="replace")
        return r.returncode, r.stdout, r.stderr

    def argv(self, *parts: str) -> list[str]:
        return [self.adb, "-s", self.serial, *parts]

    def cmd(self, *parts: str, check: bool = True) -> str:
        code, out, err = self._executor(self.argv(*parts))
        if check and code:
            raise AdbError(f"adb {' '.join(parts)} failed: {err.strip()}")
        return out.strip()

    def shell(self, *parts: str, check: bool = True) -> str:
        return self.cmd("shell", *parts, check=check)

    def devices(self) -> list[str]:
        code, out, _ = self._executor([self.adb, "devices"])
        return [l.split()[0] for l in out.splitlines()[1:] if l.strip().endswith("device")]


def _p(getter: Callable[[], str], parse: Callable[[str], object], what: str) -> dict:
    try:
        raw = getter()
    except Exception as exc:
        return unavailable(f"{what}: {exc}")
    try:
        value = parse(raw)
    except Exception as exc:
        return unavailable(f"{what}: unparseable ({exc})")
    return prov(value, "queried") if value not in (None, "") else unavailable(f"{what}: empty")


def query_device_facts(adb: Adb) -> dict:
    prop = lambda name: (lambda: adb.shell("getprop", name))
    def ram():
        text = adb.shell("cat", "/proc/meminfo")
        return round(int(re.search(r"MemTotal:\s*(\d+)", text).group(1)) / 1024)
    def storage():
        out = adb.shell("df", "-k", "/data").splitlines()[-1].split()
        return round(int(out[3]) / 1024)
    return {
        "model": _p(prop("ro.product.model"), str, "ro.product.model"),
        "soc": _p(lambda: adb.shell("getprop", "ro.soc.model", check=False)
                  or adb.shell("getprop", "ro.board.platform"), str, "soc property"),
        "installedRamMb": _p(ram, int, "MemTotal (kernel-visible RAM, a little below marketed RAM)"),
        "androidRelease": _p(prop("ro.build.version.release"), str, "release"),
        "androidApi": _p(prop("ro.build.version.sdk"), int, "sdk"),
        "storageFreeMb": _p(storage, int, "df /data"),
        "abi": _p(prop("ro.product.cpu.abi"), str, "abi"),
    }


def parse_battery(text: str) -> dict:
    def grab(key):
        m = re.search(rf"^\s*{key}:\s*(.+)$", text, re.M)
        return m.group(1).strip() if m else None
    level = grab("level")
    powered = [grab("AC powered"), grab("USB powered"), grab("Wireless powered")]
    return {"level": int(level) if level else None,
            "charging": any(p == "true" for p in powered) if any(powered) else None,
            "temperatureTenthsC": int(grab("temperature")) if grab("temperature") else None}


def parse_thermal_status(text: str) -> int | None:
    m = re.search(r"Thermal Status:\s*(\d+)", text)
    return int(m.group(1)) if m else None


def query_conditions(adb: Adb) -> dict:
    battery = lambda: parse_battery(adb.shell("dumpsys", "battery"))
    def field(key, label):
        try:
            value = battery()[key]
        except Exception as exc:
            return unavailable(f"{label}: {exc}")
        return prov(value, "queried") if value is not None else unavailable(f"{label}: not reported")
    return {
        "batteryPercent": field("level", "dumpsys battery level"),
        "charging": field("charging", "dumpsys battery power source"),
        "batterySaver": _p(lambda: adb.shell("settings", "get", "global", "low_power"),
                           lambda t: t == "1", "settings low_power"),
        "thermalStatus": _p(lambda: adb.shell("dumpsys", "thermalservice"),
                            parse_thermal_status, "dumpsys thermalservice"),
        "network": _p(lambda: adb.shell("settings", "get", "global", "airplane_mode_on"),
                      lambda t: "airplane" if t == "1" else "not_airplane", "airplane_mode_on"),
        "backgroundLoad": unavailable("not measured; operator records it in the protocol log"),
    }


def measure_clock_offset(adb: Adb, samples: int = 5) -> dict:
    """Device wall clock minus host wall clock, with round-trip uncertainty."""
    best = None
    for _ in range(samples):
        t0 = time.time_ns()
        out = adb.shell("date", "+%s%3N")
        t1 = time.time_ns()
        device_ms = int(out)
        rtt_ms = (t1 - t0) / 1e6
        offset = device_ms - ((t0 + t1) / 2) / 1e6
        if best is None or rtt_ms < best["roundTripMs"]:
            best = {"deviceMinusHostMs": offset, "roundTripMs": rtt_ms,
                    "uncertaintyMs": rtt_ms / 2}
    return best


class AdbDriver:
    """Runs the research harness APK that is already installed on the device.

    The runner never installs or removes anything: use `install` explicitly (see
    README) so the production app and its data are never touched implicitly."""

    name = "adb"
    synthetic = False

    def __init__(self, adb: Adb, apk: Path | None, *, popen_logcat=None):
        self.adb, self.apk = adb, apk
        self.pid: str | None = None
        self.launch_ns: int | None = None

    def capabilities(self, spec: dict) -> dict:
        return {}  # the app reports capability KvEvents; plan-declared ones apply before launch

    def prepare(self, spec: dict) -> dict:
        mismatches: list[str] = []
        if self.adb.serial not in self.adb.devices():
            raise AdbError(f"device {self.adb.serial} is not connected")
        facts = query_device_facts(self.adb)
        mismatches += _compare(spec["device"], facts, ("model", "installedRamMb", "abi"))
        installed = unavailable("apk path not found on device")
        try:
            path = self.adb.shell("pm", "path", PACKAGE).split(":", 1)[1].splitlines()[0]
            installed = prov(self.adb.shell("sha256sum", path).split()[0], "queried")
        except Exception as exc:
            installed = unavailable(f"installed apk hash: {exc}")
        expected = spec["build"]["apkSha256"].get("value")
        if self.apk and Path(self.apk).exists():
            expected = file_sha256(Path(self.apk))
        if installed["value"] and expected and installed["value"] != expected:
            mismatches.append("installed APK hash does not match the supplied APK")
        if installed["value"] is None:
            mismatches.append("installed APK hash could not be read")
        model_sha = spec["model"]["sha256"].get("value")
        model_name = spec["model"]["filename"].get("value")
        actual_model = unavailable("model file not readable with run-as (needs a debuggable build)")
        if model_name:
            try:
                out = self.adb.shell("run-as", PACKAGE, "sha256sum", f"no_backup/{model_name}")
                actual_model = prov(out.split()[0], "queried")
            except Exception as exc:
                actual_model = unavailable(f"model hash: {exc}")
        if model_sha and actual_model["value"] != model_sha:
            mismatches.append("installed model hash does not match the planned model hash")
        return {"facts": facts, "installedApkSha256": installed, "installedModelSha256": actual_model,
                "conditions": query_conditions(self.adb),
                "clockAlignment": measure_clock_offset(self.adb), "mismatches": mismatches}

    def _push_config(self, spec: dict) -> None:
        config = {"runId": spec["runId"], "campaignId": spec["campaignId"],
                  "arm": spec["arm"], "workload": spec["workload"],
                  "limits": spec["limits"], "turnDeadlineS": spec["limits"]["turnDeadlineS"]}
        with tempfile.TemporaryDirectory() as tmp:
            local = Path(tmp) / "run.json"
            local.write_text(json.dumps(config), encoding="utf-8")
            self.adb.cmd("push", str(local), "/data/local/tmp/croptimum-run.json")
        self.adb.shell("run-as", PACKAGE, "sh", "-c",
                       f"mkdir -p files/research && cp /data/local/tmp/croptimum-run.json {RUN_CONFIG_REMOTE}")

    def read_memory(self) -> dict:
        text = self.adb.shell(
            "sh", "-c",
            f"dumpsys meminfo {self.pid}; echo {SAMPLE_COMMAND_MARK}; cat /proc/{self.pid}/status",
            check=False)
        return parse_memory_output(text)

    def execute(self, spec: dict, emit, start_sampler, timeout_s: float) -> dict:
        self._push_config(spec)
        self.adb.shell("am", "force-stop", PACKAGE)
        self.adb.cmd("logcat", "-c")
        self.launch_ns = time.monotonic_ns()
        self.adb.shell("am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
        pids = self.adb.shell("pidof", PACKAGE, check=False).split()
        if len(pids) != 1:
            return {"terminal": False, "timedOut": False,
                    "reason": f"expected one app process, found {len(pids)}", "launchNs": self.launch_ns}
        self.pid = pids[0]
        start_sampler(self.read_memory)
        proc = self.adb.popen(self.adb.argv("logcat", "-v", "epoch", "--pid", self.pid, "-s", "flutter:I"),
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                              encoding="utf-8", errors="replace")
        done = threading.Event()
        state = {"terminal": False}

        def reader():
            for line in proc.stdout:
                parsed = parse_log_line(line)
                if not parsed:
                    continue
                channel, payload = parsed
                device_ms = None
                m = re.match(r"\s*(\d+)\.(\d+)", line)
                if m:
                    device_ms = int(m.group(1)) * 1000 + int(m.group(2).ljust(3, "0")[:3])
                emit(channel, payload, device_ms)
                if payload.get("event") == "complete" or payload.get("kind") == "complete":
                    state["terminal"] = True
                    done.set()
            done.set()

        thread = threading.Thread(target=reader, daemon=True)
        thread.start()
        deadline = time.monotonic() + timeout_s
        reason = None
        while not done.wait(1.0):
            if time.monotonic() > deadline:
                reason = "run timeout"
                break
            if not self.adb.shell("pidof", PACKAGE, check=False):
                reason = "app process exited before a terminal event"
                break
        proc.terminate()
        thread.join(timeout=5)
        return {"terminal": state["terminal"], "timedOut": reason == "run timeout",
                "reason": reason, "launchNs": self.launch_ns}

    def cleanup(self, spec: dict) -> None:
        self.adb.shell("am", "force-stop", PACKAGE, check=False)


def _compare(plan_section: dict, queried: dict, keys) -> list[str]:
    problems = []
    for key in keys:
        planned = (plan_section.get(key) or {}).get("value")
        actual = (queried.get(key) or {}).get("value")
        if planned is not None and actual is not None and str(planned) != str(actual):
            problems.append(f"device.{key}: planned {planned!r}, observed {actual!r}")
    return problems
