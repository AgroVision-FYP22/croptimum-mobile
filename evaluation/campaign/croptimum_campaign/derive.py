"""Derive outcome, metrics and arm conformance from raw events.

Raw events are never modified; this module only reads them."""

from __future__ import annotations

from .spec import ARM_TO_APP_MODE


def _by(events, channel, kind=None):
    for e in events:
        if e.get("channel") != channel:
            continue
        p = e.get("payload", {})
        if kind is None or p.get("kind") == kind or p.get("event") == kind:
            yield p


def verify_arm(arm: str, events: list[dict]) -> dict:
    """Compare the planned arm with what the backend actually reported."""
    expected = ARM_TO_APP_MODE[arm]
    kv = list(_by(events, "kv"))
    modes = sorted({p["mode"] for p in kv if "mode" in p})
    result = {"plannedMode": expected, "reportedModes": modes, "status": "verified",
              "reasons": []}
    if not kv:
        result["status"] = "unverified"
        result["reasons"].append("no KvEvent records; the backend did not report its policy")
        return result
    if modes != [expected]:
        result["status"] = "mismatch"
        result["reasons"].append(f"reported modes {modes}, planned {expected}")
        return result
    infeasible = [p for p in kv if p.get("kind") == "infeasible"]
    if infeasible:
        result["status"] = "infeasible"
        result["reasons"] += sorted({str(p.get("reason")) for p in infeasible})
    if arm == "all_resident":
        released = [p for p in kv if p.get("kind") == "retention" and p.get("released")]
        if released:
            result["status"] = "nonconforming"
            result["reasons"].append("a resident role was released during an all-resident run")
    if arm == "full_prefill":
        resident = [p for p in kv if p.get("kind") == "outcome"
                    and p.get("backendPath") in ("resident", "restore")]
        if resident:
            result["status"] = "nonconforming"
            result["reasons"].append("full-prefill arm used a cached path")
    return result


def derive_metrics(events: list[dict]) -> dict:
    kv_out = list(_by(events, "kv", "outcome"))
    inferences = list(_by(events, "baseline", "inference")) + list(_by(events, "research", "inference"))
    planned_paths: dict[str, int] = {}
    actual_paths: dict[str, int] = {}
    fallbacks = 0
    hits = 0
    for p in kv_out:
        planned = p.get("path")
        actual = p.get("backendPath") or planned
        planned_paths[planned] = planned_paths.get(planned, 0) + 1
        actual_paths[actual] = actual_paths.get(actual, 0) + 1
        if planned and actual and planned != actual:
            fallbacks += 1
        if p.get("hit") and planned == actual:  # a fallback is never a hit
            hits += 1
    def total_ms(key):
        values = [p[key] for p in inferences if p.get(key) is not None]
        return sum(values) / 1000 if values else None  # sequential calls only
    def total_ms_kv(key):
        values = [p[key] for p in kv_out if p.get(key) is not None]
        return sum(values) / 1000 if values else None
    turn = next(iter(_by(events, "research", "turnOutcome")), {})
    checkpoint = [p.get("elapsedUs") for p in _by(events, "research", "checkpointCreate")
                  if p.get("elapsedUs") is not None]
    first = inferences[0] if inferences else {}
    ttft, ttft_parts = None, []
    if first.get("firstTokenUs") is not None and first.get("queueUs") is not None:
        # firstTokenUs is measured from the start of prefill by the native
        # layer, so preparation done before it must be added back.
        total = first["firstTokenUs"] + first["queueUs"]
        ttft_parts = ["firstTokenAfterPrefillStart", "queue"]
        for key, label in (("loadUs", "modelLoad"), ("checkpointUs", "checkpointPrep")):
            if first.get(key) is not None:
                total += first[key]
                ttft_parts.append(label)
        ttft = total / 1000
    return {
        "endToEndMs": (turn["elapsedUs"] / 1000) if turn.get("elapsedUs") is not None else total_ms("elapsedUs"),
        "endToEndSource": "turnOutcome" if turn.get("elapsedUs") is not None else "sum of sequential inference calls",
        "timeToFirstTokenMs": ttft,
        "timeToFirstTokenComponents": ttft_parts,
        "firstTokenAfterPrefillStartMs": (first["firstTokenUs"] / 1000) if first.get("firstTokenUs") is not None else None,
        "ttftNote": "TTFT sums only the listed components; prompt construction and tokenization are not in the event and are excluded unless the end-to-end time is used",
        "prefillMs": total_ms("prefillUs") if inferences else total_ms_kv("prefillUs"),
        "generationMs": total_ms("generationUs") if inferences else total_ms_kv("decodeUs"),
        "checkpointCreateMs": sum(checkpoint) / 1000 if checkpoint else None,
        "plannedPaths": planned_paths, "actualPaths": actual_paths,
        "fallbackCount": fallbacks, "residentHits": hits,
        "inferenceCalls": len(inferences) or len(kv_out),
        "concurrencyNote": "durations are summed only over sequential calls",
    }


def derive_outcome(events: list[dict]) -> dict:
    """Task-level outcome as the app reported it; absent means not reported."""
    turn = next(iter(_by(events, "research", "turnOutcome")), None)
    if turn is None:
        return {"reported": False}
    return {"reported": True, **{k: turn.get(k) for k in (
        "terminal", "planValid", "rolesExpected", "rolesRan", "plannerFallback",
        "gateSkips", "judgeDecision", "abstained", "failures", "evidenceGaps",
        "deadlineOutcome", "quality")}}
