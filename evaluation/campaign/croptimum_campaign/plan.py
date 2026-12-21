"""Expand a campaign plan into run specs with counterbalanced arm order."""

from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path

from .ordering import arm_order
from .spec import (
    SPEC_SCHEMA, canonical_json, prov, sha256_text, unavailable, validate_plan,
)

ROOT = Path(__file__).resolve().parents[1]


def file_sha256(path: Path) -> str:
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def load_json(path: Path) -> dict:
    return json.loads(Path(path).read_text(encoding="utf-8"))


def _supplied(value, reason="not supplied in the plan; the runner queries it before the run"):
    return prov(value, "supplied") if value is not None else unavailable(reason)


def freeze(plan_path: Path, base: Path) -> dict:
    """Hash everything that must not change before collection."""
    plan = load_json(plan_path)
    files = {"plan": str(plan_path)}
    hashes = {"plan": file_sha256(plan_path)}
    for ref in plan.get("workloads", []):
        path = (base / ref["path"]).resolve()
        hashes[f"workload:{ref['path']}"] = file_sha256(path)
        evidence = load_json(path).get("scenarios", [])
        for scenario in evidence:
            ev = scenario.get("evidenceVersion")
            if ev:
                ev_path = (base / "evidence" / f"{ev}.json")
                hashes[f"evidence:{ev}"] = file_sha256(ev_path)
    digest = sha256_text(canonical_json(hashes))
    return {"schema": "croptimum.frozen/1", "frozenSha256": digest, "hashes": hashes,
            "files": files, "createdUtc": datetime.now(timezone.utc).isoformat()}


def verify_frozen(frozen: dict, plan_path: Path, base: Path) -> list[str]:
    current = freeze(plan_path, base)
    changed = [k for k in set(frozen["hashes"]) | set(current["hashes"])
               if frozen["hashes"].get(k) != current["hashes"].get(k)]
    return [f"{k} changed after freeze" for k in sorted(changed)]


def expand_plan(plan: dict, base: Path, *, frozen: dict | None = None,
                capabilities: dict | None = None) -> list[dict]:
    """Return run specs in planned execution order.

    A block is one (device, scenario, trace, repetition). All arms in a block
    share identical workload/evidence hashes (matched inputs); only the arm and
    its position differ. Blocks cycle through a Williams design so position and
    carry-over effects are balanced and recorded."""
    errors = validate_plan(plan)
    if errors:
        raise ValueError("invalid plan: " + "; ".join(errors))
    capabilities = capabilities or plan.get("declaredCapabilities", {})
    specs: list[dict] = []
    block_index = 0
    campaign_id = plan.get("campaignId") or f"{plan['experimentId']}-{sha256_text(canonical_json(plan))[:8]}"
    for device in plan["devices"]:
        for ref in plan["workloads"]:
            workload_path = (base / ref["path"]).resolve()
            workload = load_json(workload_path)
            workload_hash = file_sha256(workload_path)
            wanted = set(ref.get("scenarios") or [])
            for scenario in workload["scenarios"]:
                if wanted and scenario["id"] not in wanted:
                    continue
                evidence_version = scenario.get("evidenceVersion", "none")
                evidence_hash = "none"
                if evidence_version != "none":
                    evidence_hash = file_sha256(base / "evidence" / f"{evidence_version}.json")
                for trace in scenario["traces"]:
                    for repetition in range(1, plan["repetitions"] + 1):
                        order = arm_order(plan["arms"], plan["orderSeed"], block_index)
                        block_index += 1
                        for position, arm in enumerate(order, start=1):
                            specs.append(_spec(plan, device, workload, workload_hash, scenario,
                                               trace, repetition, arm, order, position,
                                               evidence_version, evidence_hash, campaign_id,
                                               frozen, capabilities))
    return specs


def _spec(plan, device, workload, workload_hash, scenario, trace, repetition, arm, order,
          position, evidence_version, evidence_hash, campaign_id, frozen, capabilities) -> dict:
    model = plan.get("model", {})
    runtime = plan.get("runtime", {})
    build = plan.get("build", {})
    run_id = "-".join([device["serial"], scenario["id"], trace["traceId"], f"r{repetition}", arm])
    requires = list(scenario.get("requires", []))
    spec = {
        "schema": SPEC_SCHEMA,
        "protocolVersion": plan["protocolVersion"],
        "experimentId": plan["experimentId"],
        "campaignId": campaign_id,
        "runId": run_id,
        "traceId": trace["traceId"],
        "analysisUnit": "trace",
        "stage": plan["stage"],
        "operator": plan["operator"],
        "startedUtc": None,
        "protocol": {"frozenSha256": (frozen or {}).get("frozenSha256")},
        "device": {
            "serial": device["serial"],
            "isEmulator": bool(device.get("isEmulator", False)),
            "model": _supplied(device.get("model")),
            "soc": _supplied(device.get("soc")),
            "installedRamMb": _supplied(device.get("installedRamMb")),
            "androidRelease": _supplied(device.get("androidRelease")),
            "androidApi": _supplied(device.get("androidApi")),
            "storageFreeMb": _supplied(device.get("storageFreeMb")),
            "abi": _supplied(device.get("abi")),
        },
        "build": {
            "repository": {"commit": build.get("commit", "unknown"),
                           "dirty": build.get("dirty", True)},
            "apkSha256": _supplied(build.get("apkSha256")),
            "installedApkSha256": unavailable("queried from the device at run time"),
            "fixtureSourceSha256": _supplied(build.get("fixtureSourceSha256")),
        },
        "model": {
            "filename": _supplied(model.get("filename")),
            "sha256": _supplied(model.get("sha256")),
            "tokenizerTemplate": _supplied(model.get("tokenizerTemplate")),
        },
        "runtime": {
            "revision": _supplied(runtime.get("revision")),
            "buildFlags": _supplied(runtime.get("buildFlags")),
            "kvRepresentation": _supplied(runtime.get("kvRepresentation")),
            "contextTokens": _supplied(runtime.get("contextTokens")),
            "sequenceCapacity": _supplied(runtime.get("sequenceCapacity")),
            "threads": _supplied(runtime.get("threads")),
            "decoding": _supplied(runtime.get("decoding")),
        },
        "arm": {"name": arm, "parameters": plan.get("armParameters", {}).get(arm, {}),
                "requires": requires},
        "workload": {
            "id": workload["id"], "version": workload["version"], "sha256": workload_hash,
            "split": workload["split"], "scenario": scenario["id"],
            "memoryCondition": scenario.get("memoryCondition", "normal"),
            "evidenceVersion": evidence_version, "evidenceSha256": evidence_hash,
            "trace": trace,
        },
        "schedule": {"orderSeed": plan["orderSeed"], "plannedPosition": position,
                     "repetition": repetition, "armOrder": order},
        "limits": plan["limits"],
        "residency": {
            "processState": plan.get("residency", {}).get("processState", "process_cold"),
            "checkpointRead": plan.get("residency", {}).get("checkpointRead", "none"),
            "osFileCache": "uncontrolled",
            "note": "A process restart does not flush the Android OS file cache.",
        },
        "conditions": {k: unavailable("queried by the runner before the run")
                       for k in ("batteryPercent", "charging", "batterySaver",
                                 "thermalStatus", "network", "backgroundLoad")},
        "sampling": plan["sampling"],
        "output": {"dir": plan.get("outputDir", "runs")},
        "deviations": [],
    }
    unsupported = [r for r in requires if capabilities.get(r) is False
                   or (isinstance(capabilities.get(r), dict) and not capabilities[r].get("supported", False))]
    arm_cap = capabilities.get(f"arm:{arm}")
    if isinstance(arm_cap, dict) and not arm_cap.get("supported", True):
        spec["declaredInfeasible"] = {"reason": arm_cap.get("reason", "arm declared unsupported")}
    elif unsupported:
        spec["declaredInfeasible"] = {"reason": "required capability unavailable: " + ", ".join(unsupported)}
    return spec
