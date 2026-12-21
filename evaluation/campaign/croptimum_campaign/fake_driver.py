"""Deterministic scripted driver for tests and dry pilots. Never real data.

Every record it emits is tagged ``synthetic: true`` and the driver reports
``synthetic = True`` so analysis excludes its runs from results by default."""

from __future__ import annotations

import hashlib

from .spec import ARM_TO_APP_MODE, prov, unavailable


class FakeDriver:
    name = "fake"
    synthetic = True

    def __init__(self, behaviours: dict[str, str] | None = None, sample_mib: int = 900):
        # behaviours maps a run id or arm name to: timeout, mismatch, partial, crash,
        # evict (all_resident evicts), abstain, mismatch_prepare
        self.behaviours = behaviours or {}
        self.sample_mib = sample_mib
        self.executed: list[str] = []

    def _behaviour(self, spec):
        return self.behaviours.get(spec["runId"]) or self.behaviours.get(spec["arm"]["name"])

    def capabilities(self, spec):
        return {}

    def prepare(self, spec):
        mismatches = ["installed APK hash does not match"] if self._behaviour(spec) == "mismatch_prepare" else []
        return {"facts": {}, "installedApkSha256": unavailable("fake driver"),
                "installedModelSha256": unavailable("fake driver"),
                "conditions": {}, "clockAlignment": {"deviceMinusHostMs": 0, "uncertaintyMs": 0},
                "mismatches": mismatches, "synthetic": True}

    def _jitter(self, spec, salt: str) -> float:
        h = hashlib.sha256((spec["runId"] + salt).encode()).digest()[0]
        return 1 + (h % 20) / 100

    def execute(self, spec, emit, start_sampler, timeout_s):
        self.executed.append(spec["runId"])
        behaviour = self._behaviour(spec)
        arm = spec["arm"]["name"]
        mode = ARM_TO_APP_MODE[arm]
        if behaviour == "crash":
            raise RuntimeError("scripted crash")
        n = [0]

        def read():
            n[0] += 1
            kib = (self.sample_mib + 10 * n[0]) * 1024
            return {"pssKiB": kib, "rssKiB": kib + 4096, "rssHighWaterKiB": kib + 8192,
                    "rssAnonKiB": kib - 1024, "rssFileKiB": 2048, "swapKiB": 0}
        start_sampler(read)
        wrong = "adaptive" if mode != "adaptive" else "fullPrefill"
        emit("kv", {"kind": "capability", "mode": wrong if behaviour == "mismatch" else mode,
                    "residencySupported": arm != "full_prefill", "synthetic": True})
        roles = [c["role"] for c in spec["workload"]["trace"].get("calls", [])] or \
            ["planner", "synthesizer", "judge"]
        path = "prefill" if arm == "full_prefill" else "resident"
        factor = self._jitter(spec, "t")
        for i, role in enumerate(roles):
            emit("kv", {"kind": "dispatch", "mode": mode, "role": role, "path": path, "synthetic": True})
            emit("kv", {"kind": "outcome", "mode": mode, "role": role, "path": path,
                        "backendPath": path, "hit": path == "resident" and i > 0,
                        "success": True, "prefillUs": int(40000 * factor) if path == "prefill" else 2000,
                        "decodeUs": int(30000 * factor), "synthetic": True})
        if behaviour == "evict" and arm == "all_resident":
            emit("kv", {"kind": "retention", "mode": mode, "released": ["judge"], "synthetic": True})
        if behaviour == "timeout":
            return {"terminal": False, "timedOut": True, "reason": "run timeout"}
        if behaviour == "partial":
            return {"terminal": False, "timedOut": False, "reason": "app exited early"}
        abstain = behaviour == "abstain"
        emit("research", {"event": "turnOutcome", "kind": "turnOutcome", "terminal": "abstention" if abstain else "answer",
                          "elapsedUs": int(len(roles) * 90000 * factor), "planValid": True,
                          "rolesExpected": ["planner", "synthesizer", "judge"],
                          "rolesRan": ["planner", "synthesizer", "judge"], "plannerFallback": False,
                          "gateSkips": [], "judgeDecision": "ABSTAIN" if abstain else "PASS",
                          "abstained": abstain, "failures": [], "evidenceGaps": [],
                          "deadlineOutcome": "met", "synthetic": True})
        emit("research", {"event": "complete", "synthetic": True})
        return {"terminal": True, "timedOut": False, "reason": None}

    def cleanup(self, spec):
        pass
