"""Read-only analysis of run artifacts. Never modifies inputs."""

from __future__ import annotations

import csv
import json
import math
import random
import statistics
from collections import defaultdict
from pathlib import Path

from .spec import RESULT_SCHEMA, SPEC_SCHEMA

MIN_TRACES_FOR_INTERVAL = 8   # documented in PROTOCOL.md; below this no interval is reported
BOOTSTRAP = 2000


def load_runs(root: Path) -> tuple[list[dict], list[str]]:
    """Return (runs, problems). A run is {manifest, result, events, samples}."""
    runs, problems = [], []
    for manifest_path in sorted(Path(root).rglob("manifest.json")):
        d = manifest_path.parent
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            problems.append(f"{d}: manifest is not valid JSON")
            continue
        if manifest.get("schema") != SPEC_SCHEMA:
            problems.append(f"{d}: unexpected manifest schema {manifest.get('schema')!r}")
            continue
        result_path = d / "result.json"
        if not result_path.exists():
            problems.append(f"{d.name}: manifest without result (crashed run); counted as missing")
            result = {"schema": RESULT_SCHEMA, "runId": manifest["runId"], "status": "interrupted",
                      "reason": "no result.json", "driver": {"synthetic": False}, "metrics": {},
                      "outcome": {"reported": False}, "memory": {}, "armVerification": {"status": "unverified"}}
        else:
            result = json.loads(result_path.read_text(encoding="utf-8"))
            if result.get("schema") != RESULT_SCHEMA:
                problems.append(f"{d.name}: unexpected result schema")
                continue
        runs.append({"manifest": manifest, "result": result})
    return runs, problems


def _med(values):
    return statistics.median(values) if values else None


def _spread(values):
    if len(values) < 2:
        return None
    q = statistics.quantiles(values, n=4, method="inclusive")
    return {"q1": q[0], "q3": q[2], "min": min(values), "max": max(values)}


def _bootstrap_ci(diffs, seed=7):
    if len(diffs) < MIN_TRACES_FOR_INTERVAL:
        return None
    rnd = random.Random(seed)
    meds = sorted(statistics.median(rnd.choices(diffs, k=len(diffs))) for _ in range(BOOTSTRAP))
    return [meds[int(0.025 * BOOTSTRAP)], meds[int(0.975 * BOOTSTRAP) - 1]]


def analyze(root: Path, *, include_synthetic: bool = False, baseline_arm: str = "full_prefill") -> dict:
    runs, problems = load_runs(root)
    synthetic = [r for r in runs if r["result"].get("driver", {}).get("synthetic")]
    if synthetic and not include_synthetic:
        problems.append(f"{len(synthetic)} synthetic (fake driver) run(s) excluded from results")
        runs = [r for r in runs if r not in synthetic]
    # Blocks: matched inputs. Check every arm in a block shares workload/evidence hashes.
    blocks = defaultdict(list)
    for r in runs:
        m = r["manifest"]
        blocks[(m["device"]["serial"], m["workload"]["scenario"], m["traceId"],
                m["schedule"]["repetition"])].append(r)
    mismatched, missing_arms, bad_blocks = [], [], set()
    for key, members in blocks.items():
        hashes = {(m["manifest"]["workload"]["sha256"], m["manifest"]["workload"]["evidenceSha256"],
                   json.dumps(m["manifest"]["runtime"], sort_keys=True)) for m in members}
        if len(hashes) > 1:
            mismatched.append({"block": list(key), "reason": "workload, evidence or runtime differs between arms"})
            bad_blocks.add(key)
        planned = set(members[0]["manifest"]["schedule"]["armOrder"])
        present = {m["manifest"]["arm"]["name"] for m in members}
        if planned - present:
            missing_arms.append({"block": list(key), "missing": sorted(planned - present)})

    excluded = []
    usable = []
    def block_key(r):
        m = r["manifest"]
        return (m["device"]["serial"], m["workload"]["scenario"], m["traceId"], m["schedule"]["repetition"])
    for r in runs:
        status = r["result"]["status"]
        verification = r["result"].get("armVerification", {}).get("status")
        arm = r["manifest"]["arm"]["name"]
        if block_key(r) in bad_blocks:
            excluded.append({"runId": r["manifest"]["runId"], "status": "mismatched_block",
                             "reason": "block has differing workload, evidence or runtime across arms"})
        elif status != "completed":
            excluded.append({"runId": r["manifest"]["runId"], "status": status,
                             "reason": r["result"].get("reason")})
        elif arm != "full_prefill" and verification != "verified":
            excluded.append({"runId": r["manifest"]["runId"], "status": "unverified_arm",
                             "reason": "; ".join(r["result"]["armVerification"].get("reasons", []))})
        else:
            usable.append(r)

    # Aggregate: one value per (device, scenario, trace, arm) = median across repetitions.
    per_trace = defaultdict(lambda: defaultdict(list))
    for r in usable:
        m = r["manifest"]
        k = (m["device"]["serial"], m["workload"]["scenario"], m["traceId"], m["arm"]["name"])
        for metric, value in (("endToEndMs", r["result"]["metrics"].get("endToEndMs")),
                              ("ttftMs", r["result"]["metrics"].get("timeToFirstTokenMs")),
                              ("peakPssKiB", r["result"]["memory"].get("peakSampledPssKiB")),
                              ("prefillMs", r["result"]["metrics"].get("prefillMs")),
                              ("generationMs", r["result"]["metrics"].get("generationMs"))):
            if value is not None:
                per_trace[k][metric].append(value)
    trace_values = {k: {mt: _med(v) for mt, v in d.items()} for k, d in per_trace.items()}

    arms = sorted({k[3] for k in trace_values})
    groups = sorted({(k[0], k[1]) for k in trace_values})
    summary_rows, paired_rows = [], []
    for device, scenario in groups:
        for arm in arms:
            traces = {k[2]: v for k, v in trace_values.items()
                      if k[0] == device and k[1] == scenario and k[3] == arm}
            for metric in ("endToEndMs", "ttftMs", "peakPssKiB"):
                vals = [v[metric] for v in traces.values() if metric in v]
                summary_rows.append({"device": device, "scenario": scenario, "arm": arm,
                                     "metric": metric, "nTraces": len(vals), "median": _med(vals),
                                     "spread": _spread(vals)})
            if arm == baseline_arm:
                continue
            base = {k[2]: v for k, v in trace_values.items()
                    if k[0] == device and k[1] == scenario and k[3] == baseline_arm}
            for metric in ("endToEndMs", "ttftMs", "peakPssKiB"):
                diffs = [traces[t][metric] - base[t][metric] for t in traces
                         if t in base and metric in traces[t] and metric in base[t]]
                paired_rows.append({
                    "device": device, "scenario": scenario, "arm": arm, "versus": baseline_arm,
                    "metric": metric, "nPairedTraces": len(diffs), "medianDifference": _med(diffs),
                    "interval95": _bootstrap_ci(diffs),
                    "intervalNote": None if len(diffs) >= MIN_TRACES_FOR_INTERVAL else
                    f"fewer than {MIN_TRACES_FOR_INTERVAL} paired traces; no interval reported"})

    by_arm = defaultdict(lambda: defaultdict(int))
    for r in runs:
        arm = r["manifest"]["arm"]["name"]
        by_arm[arm]["planned"] += 1
        by_arm[arm][r["result"]["status"]] += 1
        o = r["result"].get("outcome", {})
        if o.get("abstained"):
            by_arm[arm]["abstained"] += 1
        if o.get("plannerFallback"):
            by_arm[arm]["plannerFallback"] += 1
        if o.get("planValid") is False:
            by_arm[arm]["invalidPlan"] += 1
        if o.get("reported") and set(o.get("rolesExpected") or []) - set(o.get("rolesRan") or []):
            by_arm[arm]["expectedRoleNotRun"] += 1
    rates = {arm: {**dict(c), "completionRate": c["completed"] / c["planned"]}
             for arm, c in by_arm.items()}

    return {
        "schema": "croptimum.analysis/1", "root": str(root), "runCount": len(runs),
        "problems": problems, "excluded": excluded, "mismatchedBlocks": mismatched,
        "missingArms": missing_arms,
        "aggregationNote": ("Repetitions of a trace are reduced to their median; the analysis "
                            "unit is the trace. Calls inside a trace are never counted as samples."),
        "summary": summary_rows, "paired": paired_rows, "rates": rates,
        "checkpointBreakEven": _break_even(usable),
    }


def _break_even(usable) -> list[dict]:
    """Calls needed to repay checkpoint setup, from paired whole-trace latency.

    Saving per call = (full-prefill end-to-end - arm end-to-end) / calls on the
    same trace, so restore, verification and copy costs paid on reuse are
    already inside the arm's end-to-end time. Setup comes from measured
    checkpoint-create events; null when absent or when nothing was saved."""
    by = defaultdict(dict)
    for r in usable:
        m = r["manifest"]
        key = (m["device"]["serial"], m["workload"]["scenario"], m["traceId"])
        by[key].setdefault(m["arm"]["name"], []).append(r["result"]["metrics"])
    grouped = defaultdict(lambda: defaultdict(lambda: {"saved": [], "setup": []}))
    for (device, scenario, trace), arms in by.items():
        base = [x["endToEndMs"] for x in arms.get("full_prefill", []) if x.get("endToEndMs") is not None]
        if not base:
            continue
        for arm, metrics in arms.items():
            if arm == "full_prefill":
                continue
            e2e = [x["endToEndMs"] for x in metrics if x.get("endToEndMs") is not None]
            calls = [x["inferenceCalls"] for x in metrics if x.get("inferenceCalls")]
            if e2e and calls:
                grouped[(device, scenario)][arm]["saved"].append((_med(base) - _med(e2e)) / _med(calls))
            grouped[(device, scenario)][arm]["setup"] += [x["checkpointCreateMs"] for x in metrics
                                                         if x.get("checkpointCreateMs") is not None]
    rows = []
    for (device, scenario), arms in grouped.items():
        for arm, d in arms.items():
            setup, saved = _med(d["setup"]), _med(d["saved"])
            rows.append({"device": device, "scenario": scenario, "arm": arm, "setupMs": setup,
                         "savedPerCallMs": saved, "nTraces": len(d["saved"]),
                         "breakEvenCalls": math.ceil(setup / saved) if setup is not None and saved and saved > 0 else None,
                         "note": "null when setup was not measured or no saving was observed"})
    return rows


def sampling_overhead(on_root: Path, off_root: Path) -> dict:
    """Paired comparison of matched pilots with sampling on versus off.

    Runs are matched on device, scenario, trace, repetition and arm; unmatched
    runs are counted and left out, never pooled."""
    def latencies(root):
        runs, _ = load_runs(root)
        out = {}
        for r in runs:
            m = r["manifest"]
            value = r["result"].get("metrics", {}).get("endToEndMs")
            if r["result"]["status"] == "completed" and value is not None:
                out[(m["device"]["serial"], m["workload"]["scenario"], m["traceId"],
                     m["schedule"]["repetition"], m["arm"]["name"])] = value
        return out
    on, off = latencies(on_root), latencies(off_root)
    keys = sorted(set(on) & set(off))
    diffs = [on[k] - off[k] for k in keys]
    result = {"nOn": len(on), "nOff": len(off), "nMatchedPairs": len(keys),
              "unmatchedOn": len(set(on) - set(off)), "unmatchedOff": len(set(off) - set(on)),
              "medianPairedOverheadMs": _med(diffs), "pairedSpreadMs": _spread(diffs)}
    result["note"] = ("Paired by matched run (same device, scenario, trace, repetition, arm). Pairs share "
                      "traces and arms, so they are not independent samples and no interval is reported; "
                      "compare the paired spread with the overhead before drawing a conclusion.")
    return result


def write_outputs(analysis: dict, out_dir: Path) -> list[Path]:
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    written = []
    path = out_dir / "analysis.json"
    path.write_text(json.dumps(analysis, indent=2, sort_keys=True), encoding="utf-8")
    written.append(path)

    def csv_out(name, rows, fields):
        p = out_dir / name
        with open(p, "w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=fields, extrasaction="ignore")
            w.writeheader()
            w.writerows(rows)
        written.append(p)
    csv_out("fig_latency_memory.csv", [
        {"device": s["device"], "scenario": s["scenario"], "arm": s["arm"], "metric": s["metric"],
         "nTraces": s["nTraces"], "median": s["median"]} for s in analysis["summary"]],
        ["device", "scenario", "arm", "metric", "nTraces", "median"])
    csv_out("fig_paired_differences.csv", [
        {**p, "interval95": json.dumps(p["interval95"])} for p in analysis["paired"]],
        ["device", "scenario", "arm", "versus", "metric", "nPairedTraces", "medianDifference",
         "interval95", "intervalNote"])
    csv_out("fig_failures.csv", [{"arm": a, **r} for a, r in analysis["rates"].items()],
            ["arm", "planned", "completed", "failed", "timeout", "partial", "infeasible",
             "unsupported", "nonconforming", "interrupted", "abstained", "plannerFallback",
             "invalidPlan", "expectedRoleNotRun", "completionRate"])
    csv_out("fig_checkpoint_breakeven.csv", analysis["checkpointBreakEven"],
            ["device", "scenario", "arm", "setupMs", "savedPerCallMs", "nTraces", "breakEvenCalls", "note"])
    csv_out("excluded.csv", analysis["excluded"], ["runId", "status", "reason"])
    return written
