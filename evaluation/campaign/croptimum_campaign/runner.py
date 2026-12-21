"""Campaign runner: executes planned runs through a driver, preserving everything."""

from __future__ import annotations

import copy
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

from .derive import derive_metrics, derive_outcome, verify_arm
from .events import JsonlWriter, atomic_write_json, create_run_dir
from .sampler import MemorySampler, summarise_samples
from .spec import EVENT_SCHEMA, RESULT_SCHEMA, validate_run_spec


class CampaignAbort(RuntimeError):
    """Raised when continuing would produce unsafe or misleading data."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def make_retry_spec(original: dict, reason: str, attempt: int) -> dict:
    """A repeat is a new run with its own ID and a recorded reason; the original
    result is untouched."""
    if not reason.strip():
        raise ValueError("a repeat needs a reason")
    spec = copy.deepcopy(original)
    spec["runId"] = f"{original['runId']}-retry{attempt}"
    spec["repeatOf"] = {"runId": original["runId"], "reason": reason}
    return spec


class CampaignRunner:
    def __init__(self, driver, out_dir: Path, *, validate_for_run: bool = True,
                 timeout_override_s: float | None = None):
        self.driver = driver
        self.campaign_dir = Path(out_dir)
        self.validate_for_run = validate_for_run
        self.timeout_override_s = timeout_override_s

    def run_all(self, specs: list[dict]) -> list[dict]:
        self.campaign_dir.mkdir(parents=True, exist_ok=True)
        results = []
        for spec in specs:
            run_dir = self.campaign_dir / spec["runId"]
            if run_dir.exists():
                results.append(self._recover(run_dir, spec))
                continue
            try:
                results.append(self.run_one(spec))
            except KeyboardInterrupt:
                raise
        return results

    def _recover(self, run_dir: Path, spec: dict) -> dict:
        """A directory without a result is an earlier crash. Record it as
        interrupted; do not silently re-run (a repeat needs its own run ID)."""
        result_path = run_dir / "result.json"
        if result_path.exists():
            import json
            return json.loads(result_path.read_text(encoding="utf-8"))
        result = self._result(spec, "interrupted",
                              "run directory found without a result (earlier crash or kill)",
                              events=[], samples=[], extra={"recoveredOnResume": True})
        atomic_write_json(result_path, result)
        return result

    def _result(self, spec, status, reason, events, samples, extra=None, launch_ns=None) -> dict:
        arm = verify_arm(spec["arm"]["name"], events)
        result = {
            "schema": RESULT_SCHEMA, "runId": spec["runId"], "campaignId": spec["campaignId"],
            "traceId": spec["traceId"], "status": status, "reason": reason,
            "driver": {"name": self.driver.name, "synthetic": self.driver.synthetic},
            "finishedUtc": utc_now(),
            "armVerification": arm,
            "metrics": derive_metrics(events),
            "outcome": derive_outcome(events),
            "memory": summarise_samples(samples, launch_ns),
            "eventCount": len(events),
        }
        if extra:
            result.update(extra)
        return result

    def run_one(self, spec: dict) -> dict:
        errors = validate_run_spec(spec) if self.validate_for_run else []
        run_dir = create_run_dir(self.campaign_dir, spec["runId"])
        spec = copy.deepcopy(spec)
        spec["startedUtc"] = utc_now()
        atomic_write_json(run_dir / "manifest.json", spec)
        events: list[dict] = []
        samples: list[dict] = []
        if errors:
            result = self._result(spec, "failed", "invalid run spec: " + "; ".join(errors[:5]),
                                  events, samples, {"specErrors": errors})
            atomic_write_json(run_dir / "result.json", result)
            return result
        declared = spec.get("declaredInfeasible")
        if declared:
            result = self._result(spec, "infeasible", declared["reason"], events, samples,
                                  {"launched": False})
            atomic_write_json(run_dir / "result.json", result)
            return result
        writer = JsonlWriter(run_dir / "events.jsonl")
        sample_writer = JsonlWriter(run_dir / "memory_samples.jsonl")
        seq = [0]

        def emit(channel, payload, device_wall_ms=None, source="app"):
            seq[0] += 1
            record = {"schema": EVENT_SCHEMA, "campaignId": spec["campaignId"],
                      "runId": spec["runId"], "seq": seq[0], "hostMonoNs": time.monotonic_ns(),
                      "hostWallUtc": utc_now(), "source": source, "channel": channel,
                      "payload": payload}
            if device_wall_ms is not None:
                record["deviceWallMs"] = device_wall_ms
            events.append(record)
            writer.write(record)

        emit("runner", {"kind": "runStart", "plannedPosition": spec["schedule"]["plannedPosition"],
                        "armOrder": spec["schedule"]["armOrder"]}, source="runner")
        sampler_holder: list[MemorySampler] = []
        status, reason, report = "failed", None, {}
        try:
            prepared = self.driver.prepare(spec)
            atomic_write_json(run_dir / "actual.json", prepared)
            emit("runner", {"kind": "prepared", "mismatches": prepared["mismatches"]}, source="runner")
            if prepared["mismatches"]:
                reason = "preparation mismatch: " + "; ".join(prepared["mismatches"])
                result = self._result(spec, "failed", reason, events, samples,
                                      {"preparationMismatch": prepared["mismatches"]})
                atomic_write_json(run_dir / "result.json", result)
                raise CampaignAbort(reason)

            def start_sampler(read):
                if spec["sampling"].get("enabled"):
                    sampler = MemorySampler(read, spec["sampling"]["intervalMs"] / 1000,
                                            emit=lambda s: (samples.append(s), sample_writer.write(s)))
                    sampler.start()
                    sampler_holder.append(sampler)

            timeout = self.timeout_override_s or spec["limits"]["runTimeoutS"]
            report = self.driver.execute(spec, emit, start_sampler, timeout)
            if report.get("timedOut"):
                status, reason = "timeout", report.get("reason")
            elif report.get("terminal"):
                status, reason = "completed", None
            else:
                status, reason = "partial", report.get("reason") or "no terminal event"
        except CampaignAbort:
            raise
        except KeyboardInterrupt:
            status, reason = "interrupted", "operator interrupt"
            self._finish(spec, run_dir, status, reason, events, samples, sampler_holder, writer,
                         sample_writer, report)
            raise
        except Exception as exc:
            status, reason = "failed", f"{type(exc).__name__}: {exc}"
        finally:
            for s in sampler_holder:
                s.stop()
            if sys.exc_info()[0] is not None:  # abort/interrupt paths skip _finish
                writer.close()
                sample_writer.close()
            try:
                self.driver.cleanup(spec)
            except Exception as exc:  # cleanup trouble is recorded, not hidden
                emit("runner", {"kind": "cleanupError", "error": str(exc)}, source="runner")
        return self._finish(spec, run_dir, status, reason, events, samples, sampler_holder, writer,
                            sample_writer, report)

    def _finish(self, spec, run_dir, status, reason, events, samples, holders, writer,
                sample_writer, report) -> dict:
        for s in holders:
            s.stop()
        writer.close()
        sample_writer.close()
        if (run_dir / "result.json").exists():
            import json
            return json.loads((run_dir / "result.json").read_text(encoding="utf-8"))
        result = self._result(spec, status, reason, events, samples, launch_ns=report.get("launchNs"))
        verification = result["armVerification"]["status"]
        if status == "completed":
            if verification in ("mismatch", "nonconforming"):
                result["status"] = "nonconforming"
                result["reason"] = "; ".join(result["armVerification"]["reasons"])
            elif verification == "infeasible":
                result["status"] = "infeasible"
                result["reason"] = "; ".join(result["armVerification"]["reasons"])
        atomic_write_json(run_dir / "result.json", result)
        return result
