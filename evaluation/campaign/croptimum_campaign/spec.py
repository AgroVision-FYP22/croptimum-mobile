"""Versioned run specification: provenance-tagged fields and validation.

A run spec never silently fills in unknown data. Every value that describes the
device, build, model or runtime is either present with a provenance label or is
explicitly ``unavailable`` with a reason.
"""

from __future__ import annotations

import hashlib
import json
from typing import Any

SPEC_SCHEMA = "croptimum.runspec/1"
PLAN_SCHEMA = "croptimum.campaignplan/1"
RESULT_SCHEMA = "croptimum.runresult/1"
EVENT_SCHEMA = "croptimum.event/1"

STAGES = ("pilot", "development", "final")
ARMS = ("full_prefill", "all_resident", "fixed_on_demand", "fixed_budget", "adaptive")
# Names the app's KvPolicyMode enum uses for each arm (see role_kv_controller.dart).
ARM_TO_APP_MODE = {
    "full_prefill": "fullPrefill",
    "all_resident": "allResident",
    "fixed_on_demand": "fixedOnDemand",
    "fixed_budget": "fixedBudget",
    "adaptive": "adaptive",
}
SOURCES = ("queried", "compiled", "supplied", "derived", "unavailable")
PROCESS_STATES = ("process_cold", "model_loaded")
CHECKPOINT_READS = ("none", "first", "repeated")
RUN_STATUSES = (
    "completed",     # ran to a terminal app outcome (which may itself be an abstention)
    "failed",        # app or harness error
    "timeout",       # exceeded the bounded run timeout
    "partial",       # some events captured, no terminal outcome, not a timeout
    "infeasible",    # the arm cannot run on this device/build; never launched
    "unsupported",   # a required capability is absent in the build
    "nonconforming", # ran, but the backend did not execute the intended arm
    "interrupted",   # operator or signal stopped the run
)

# Paths whose value must be a provenance object {value, source, reason}.
PROVENANCE_PATHS = (
    "device.model", "device.soc", "device.installedRamMb", "device.androidRelease",
    "device.androidApi", "device.storageFreeMb", "device.abi",
    "build.apkSha256", "build.installedApkSha256", "build.fixtureSourceSha256",
    "model.filename", "model.sha256", "model.tokenizerTemplate",
    "runtime.revision", "runtime.buildFlags", "runtime.kvRepresentation",
    "runtime.contextTokens", "runtime.sequenceCapacity", "runtime.threads",
    "runtime.decoding",
)
CONDITION_KEYS = (
    "batteryPercent", "charging", "batterySaver", "thermalStatus", "network",
    "backgroundLoad",
)
REQUIRED_PLAIN = (
    "schema", "protocolVersion", "experimentId", "campaignId", "runId", "traceId",
    "analysisUnit", "stage", "operator",
    "device.serial", "device.isEmulator", "build.repository.commit",
    "build.repository.dirty", "arm.name", "arm.parameters", "workload.id",
    "workload.version", "workload.sha256", "workload.split", "workload.scenario",
    "workload.evidenceVersion", "workload.evidenceSha256", "schedule.orderSeed",
    "schedule.plannedPosition", "schedule.repetition", "schedule.armOrder",
    "limits.runTimeoutS", "limits.turnDeadlineS", "limits.failurePolicy",
    "residency.processState", "residency.checkpointRead", "residency.osFileCache",
    "sampling.enabled", "sampling.method", "output.dir",
)
# A final-stage run must not leave these unknown.
FINAL_MUST_BE_KNOWN = (
    "device.model", "device.installedRamMb", "build.apkSha256",
    "build.installedApkSha256", "model.sha256", "runtime.revision",
    "runtime.contextTokens", "runtime.threads", "runtime.decoding",
)


def prov(value: Any, source: str, reason: str | None = None) -> dict:
    """Build a provenance-tagged field."""
    return {"value": value, "source": source, "reason": reason}


def unavailable(reason: str) -> dict:
    return prov(None, "unavailable", reason)


def canonical_json(value: Any) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def spec_digest(spec: dict) -> str:
    """Digest of the immutable parts of a spec (excludes actuals filled in later)."""
    frozen = {k: v for k, v in spec.items() if k not in ("actual", "deviations", "startedUtc")}
    return sha256_text(canonical_json(frozen))


def get_path(doc: dict, path: str) -> tuple[bool, Any]:
    node: Any = doc
    for part in path.split("."):
        if not isinstance(node, dict) or part not in node:
            return False, None
        node = node[part]
    return True, node


def _check_prov(path: str, field: Any, errors: list[str]) -> None:
    if not isinstance(field, dict) or set(field) < {"value", "source"}:
        errors.append(f"{path}: must be a provenance object with value and source")
        return
    source = field["source"]
    if source not in SOURCES:
        errors.append(f"{path}: unknown source {source!r}")
    if source == "unavailable":
        if field["value"] is not None:
            errors.append(f"{path}: unavailable values must be null")
        if not field.get("reason"):
            errors.append(f"{path}: unavailable values need a reason")
    elif field["value"] is None:
        errors.append(f"{path}: null value must use source 'unavailable' with a reason")


def validate_run_spec(spec: dict) -> list[str]:
    """Return a list of problems; an empty list means the spec is acceptable."""
    errors: list[str] = []
    if spec.get("schema") != SPEC_SCHEMA:
        errors.append(f"schema must be {SPEC_SCHEMA!r}")
    for path in REQUIRED_PLAIN:
        found, value = get_path(spec, path)
        if not found:
            errors.append(f"{path}: missing")
        elif value is None or value == "":
            errors.append(f"{path}: must not be empty")
    for path in PROVENANCE_PATHS:
        found, field = get_path(spec, path)
        if not found:
            errors.append(f"{path}: missing")
        else:
            _check_prov(path, field, errors)
    conditions = spec.get("conditions")
    if not isinstance(conditions, dict):
        errors.append("conditions: missing")
    else:
        for key in CONDITION_KEYS:
            if key not in conditions:
                errors.append(f"conditions.{key}: missing (use an unavailable field with a reason)")
            else:
                _check_prov(f"conditions.{key}", conditions[key], errors)
    if spec.get("stage") not in STAGES:
        errors.append(f"stage must be one of {STAGES}")
    arm = (spec.get("arm") or {}).get("name")
    if arm not in ARMS:
        errors.append(f"arm.name must be one of {ARMS}")
    order = (spec.get("schedule") or {}).get("armOrder")
    if isinstance(order, list):
        if arm not in order:
            errors.append("schedule.armOrder must contain the run's arm")
        if len(set(order)) != len(order):
            errors.append("schedule.armOrder has duplicates")
        if any(a not in ARMS for a in order):
            errors.append("schedule.armOrder has an unknown arm")
    residency = spec.get("residency") or {}
    if residency.get("processState") not in PROCESS_STATES:
        errors.append(f"residency.processState must be one of {PROCESS_STATES}")
    if residency.get("checkpointRead") not in CHECKPOINT_READS:
        errors.append(f"residency.checkpointRead must be one of {CHECKPOINT_READS}")
    if residency.get("osFileCache") not in ("uncontrolled",) and not residency.get("osFileCacheMethod"):
        errors.append(
            "residency.osFileCache must be 'uncontrolled' unless osFileCacheMethod "
            "documents a verified control"
        )
    if spec.get("analysisUnit") != "trace":
        errors.append("analysisUnit must be 'trace'")
    sampling = spec.get("sampling") or {}
    if sampling.get("enabled") and not (sampling.get("intervalMs") or 0) > 0:
        errors.append("sampling.intervalMs must be positive when sampling is enabled")
    limits = spec.get("limits") or {}
    for key in ("runTimeoutS", "turnDeadlineS"):
        if not isinstance(limits.get(key), (int, float)) or limits.get(key, 0) <= 0:
            errors.append(f"limits.{key} must be a positive number")
    if spec.get("stage") == "final":
        for path in FINAL_MUST_BE_KNOWN:
            found, field = get_path(spec, path)
            if found and isinstance(field, dict) and field.get("source") == "unavailable":
                errors.append(f"{path}: a final run must not leave this unavailable")
        if (spec.get("device") or {}).get("isEmulator"):
            errors.append("final stage runs must use physical devices, not an emulator")
        if (spec.get("workload") or {}).get("split") != "heldout":
            errors.append("final stage runs must use the heldout split")
        if not (spec.get("protocol") or {}).get("frozenSha256"):
            errors.append("final stage runs need protocol.frozenSha256 from `freeze`")
        _, dirty = get_path(spec, "build.repository.dirty")
        if dirty:
            errors.append("final stage runs need a clean repository (build.repository.dirty)")
    return errors


def validate_plan(plan: dict) -> list[str]:
    errors: list[str] = []
    if plan.get("schema") != PLAN_SCHEMA:
        errors.append(f"schema must be {PLAN_SCHEMA!r}")
    for key in ("experimentId", "protocolVersion", "stage", "operator", "orderSeed",
                "devices", "workloads", "arms", "repetitions", "limits", "sampling"):
        if key not in plan or plan[key] in (None, "", []):
            errors.append(f"{key}: missing or empty")
    if plan.get("stage") not in STAGES:
        errors.append(f"stage must be one of {STAGES}")
    for arm in plan.get("arms") or []:
        if arm not in ARMS:
            errors.append(f"unknown arm {arm!r}")
    if len(set(plan.get("arms") or [])) != len(plan.get("arms") or []):
        errors.append("arms has duplicates")
    if not isinstance(plan.get("repetitions"), int) or plan.get("repetitions", 0) < 1:
        errors.append("repetitions must be a positive integer")
    return errors
