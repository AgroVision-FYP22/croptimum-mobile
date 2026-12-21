import copy
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from croptimum_campaign import analyze as an
from croptimum_campaign.derive import verify_arm
from croptimum_campaign.events import JsonlWriter, atomic_write_json, parse_log_line
from croptimum_campaign.fake_driver import FakeDriver
from croptimum_campaign.ordering import arm_order, williams_rows
from croptimum_campaign.plan import expand_plan, freeze, load_json, verify_frozen
from croptimum_campaign.runner import CampaignAbort, CampaignRunner, make_retry_spec
from croptimum_campaign.sampler import MemorySampler, parse_memory_output, summarise_samples
from croptimum_campaign.spec import ARMS, prov, unavailable, validate_run_spec
from croptimum_campaign.device import parse_battery, parse_thermal_status


def pilot_plan(**over):
    plan = load_json(ROOT / "plans/emulator-pilot.json")
    plan["declaredCapabilities"] = {"controlledWeatherEvidence": True, "assistantWorkflow": True}
    plan["workloads"] = [{"path": "workloads/dev-v1.json", "scenarios": ["repeated_same_role"]}]
    plan["devices"] = [{"serial": "dev1", "isEmulator": True, "model": "Test", "installedRamMb": 8000,
                        "abi": "x86_64"}]
    plan.update(over)
    return plan


def good_specs(**over):
    return expand_plan(pilot_plan(**over), ROOT)


class OrderingTests(unittest.TestCase):
    def test_williams_balances_positions_and_adjacency(self):
        for n in (3, 4, 5):
            rows = williams_rows(n)
            for pos in range(n):
                counts = [sum(1 for r in rows if r[pos] == a) for a in range(n)]
                self.assertEqual(len(set(counts)), 1)
            pairs = {}
            for r in rows:
                for a, b in zip(r, r[1:]):
                    pairs[(a, b)] = pairs.get((a, b), 0) + 1
            self.assertEqual(len(set(pairs.values())), 1)
            self.assertEqual(len(pairs), n * (n - 1))

    def test_order_is_deterministic_and_seeded(self):
        a = arm_order(list(ARMS), 5, 3)
        self.assertEqual(a, arm_order(list(ARMS), 5, 3))
        self.assertNotEqual([arm_order(list(ARMS), 5, i) for i in range(10)],
                            [arm_order(list(ARMS), 6, i) for i in range(10)])
        self.assertEqual(sorted(a), sorted(ARMS))


class SpecTests(unittest.TestCase):
    def test_expanded_spec_with_unknowns_is_valid_for_pilot_but_unknowns_are_explicit(self):
        spec = good_specs()[0]
        self.assertEqual(validate_run_spec(spec), [])
        self.assertEqual(spec["build"]["installedApkSha256"]["source"], "unavailable")
        self.assertTrue(spec["build"]["installedApkSha256"]["reason"])

    def test_silent_null_is_rejected(self):
        spec = good_specs()[0]
        spec["device"]["model"] = {"value": None, "source": "supplied", "reason": None}
        self.assertTrue(any("device.model" in e for e in validate_run_spec(spec)))

    def test_missing_field_and_bad_arm_rejected(self):
        spec = good_specs()[0]
        del spec["workload"]["sha256"]
        spec["arm"]["name"] = "magic"
        errors = validate_run_spec(spec)
        self.assertTrue(any("workload.sha256" in e for e in errors))
        self.assertTrue(any("arm.name" in e for e in errors))

    def test_final_stage_rules(self):
        spec = good_specs()[0]
        spec["stage"] = "final"
        errors = " | ".join(validate_run_spec(spec))
        for needle in ("physical devices", "heldout", "frozenSha256", "clean repository", "must not leave"):
            self.assertIn(needle, errors)

    def test_os_cache_cannot_claim_control_without_method(self):
        spec = good_specs()[0]
        spec["residency"]["osFileCache"] = "flushed"
        self.assertTrue(validate_run_spec(spec))

    def test_condition_must_be_present(self):
        spec = good_specs()[0]
        del spec["conditions"]["thermalStatus"]
        self.assertTrue(any("thermalStatus" in e for e in validate_run_spec(spec)))


class PlanTests(unittest.TestCase):
    def test_matched_inputs_and_rotated_order(self):
        specs = good_specs()
        blocks = {}
        for s in specs:
            blocks.setdefault((s["traceId"], s["schedule"]["repetition"]), []).append(s)
        self.assertEqual(len(blocks), 4)  # 2 traces x 2 repetitions
        orders = set()
        for members in blocks.values():
            self.assertEqual(len({m["workload"]["sha256"] for m in members}), 1)
            self.assertEqual({m["arm"]["name"] for m in members}, set(ARMS))
            orders.add(tuple(members[0]["schedule"]["armOrder"]))
            for m in members:
                self.assertEqual(m["schedule"]["armOrder"][m["schedule"]["plannedPosition"] - 1],
                                 m["arm"]["name"])
        self.assertGreater(len(orders), 1)

    def test_declared_infeasible_arms_are_marked(self):
        specs = expand_plan(pilot_plan(declaredCapabilities={
            "arm:all_resident": {"supported": False, "reason": "no multi-role residency"}}), ROOT)
        flagged = [s for s in specs if "declaredInfeasible" in s]
        self.assertTrue(flagged)
        self.assertTrue(all(s["arm"]["name"] == "all_resident" for s in flagged))

    def test_missing_required_capability_blocks_scenario(self):
        plan = pilot_plan(declaredCapabilities={"memoryIntensiveSpecialist": False})
        plan["workloads"] = [{"path": "workloads/dev-v1.json", "scenarios": ["memory_intensive_specialist"]}]
        specs = expand_plan(plan, ROOT)
        self.assertTrue(all("declaredInfeasible" in s for s in specs))

    def test_freeze_detects_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            (base / "workloads").mkdir()
            (base / "evidence").mkdir()
            (base / "workloads/w.json").write_text(json.dumps({"scenarios": []}))
            plan = {"workloads": [{"path": "workloads/w.json"}]}
            (base / "plan.json").write_text(json.dumps(plan))
            frozen = freeze(base / "plan.json", base)
            self.assertEqual(verify_frozen(frozen, base / "plan.json", base), [])
            (base / "workloads/w.json").write_text(json.dumps({"scenarios": [{"id": "x"}]}))
            self.assertTrue(verify_frozen(frozen, base / "plan.json", base))


class EventTests(unittest.TestCase):
    def test_parse_markers_and_malformed_visible(self):
        self.assertEqual(parse_log_line('I/flutter ( 1): KvEvent {"kind":"outcome","mode":"adaptive"}')[0], "kv")
        self.assertEqual(parse_log_line("KvEvent {not json")[0], "malformed")
        self.assertIsNone(parse_log_line("unrelated"))

    def test_writers_never_overwrite(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "a.json"
            atomic_write_json(p, {"a": 1})
            with self.assertRaises(FileExistsError):
                atomic_write_json(p, {"a": 2})
            w = JsonlWriter(Path(tmp) / "e.jsonl")
            w.write({"x": 1})
            w.close()
            with self.assertRaises(FileExistsError):
                JsonlWriter(Path(tmp) / "e.jsonl")


class SamplerTests(unittest.TestCase):
    def test_parse_and_null_for_unreadable(self):
        parsed = parse_memory_output("TOTAL PSS: 100\n---CROPTIMUM-STATUS---\nVmRSS: 90 kB\n")
        self.assertEqual(parsed["pssKiB"], 100)
        self.assertEqual(parsed["rssKiB"], 90)
        self.assertIsNone(parsed["swapKiB"])
        self.assertIsNone(parse_memory_output("")["pssKiB"])

    def test_samples_are_kept_and_summarised_with_limitations(self):
        ticks = iter(range(0, 10**12, 1_000_000))
        out = []
        s = MemorySampler(lambda: {"pssKiB": 5}, 1, out.append, clock=lambda: next(ticks))
        for _ in range(3):
            s.sample_once()
        summary = summarise_samples(s.samples, launch_ns=0)
        self.assertEqual(summary["count"], 3)
        self.assertEqual(summary["peakSampledPssKiB"], 5)
        self.assertIsNone(summary["peakSampledSwapKiB"])
        self.assertTrue(summary["limitations"])
        self.assertEqual(len(out), 3)

    def test_read_error_is_recorded_not_swallowed(self):
        def bad():
            raise OSError("adb gone")
        s = MemorySampler(bad, 1, lambda r: None)
        self.assertIn("adb gone", s.sample_once()["error"])


class ParserTests(unittest.TestCase):
    def test_battery_and_thermal(self):
        b = parse_battery("  AC powered: false\n  USB powered: true\n  level: 81\n  temperature: 301\n")
        self.assertEqual((b["level"], b["charging"], b["temperatureTenthsC"]), (81, True, 301))
        self.assertEqual(parse_thermal_status("Thermal Status: 2"), 2)
        self.assertIsNone(parse_thermal_status("nothing"))


class RunnerTests(unittest.TestCase):
    def run_campaign(self, behaviours=None, specs=None, tmp=None):
        driver = FakeDriver(behaviours or {})
        runner = CampaignRunner(driver, tmp)
        return driver, runner.run_all(specs or good_specs())

    def test_every_arm_gets_a_result_including_infeasible(self):
        specs = expand_plan(pilot_plan(declaredCapabilities={
            "arm:all_resident": {"supported": False, "reason": "no residency"}}), ROOT)
        with tempfile.TemporaryDirectory() as tmp:
            driver, results = self.run_campaign(specs=specs, tmp=Path(tmp))
            self.assertEqual(len(results), len(specs))
            statuses = {r["status"] for r in results}
            self.assertIn("infeasible", statuses)
            self.assertIn("completed", statuses)
            infeasible = [r for r in results if r["status"] == "infeasible"]
            self.assertTrue(all(r["reason"] and not r.get("launched", True) for r in infeasible))
            self.assertFalse(any("all_resident" in rid for rid in driver.executed))
            for s in specs:
                self.assertTrue((Path(tmp) / s["runId"] / "manifest.json").exists())

    def test_timeout_partial_crash_and_mismatch_are_recorded(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, results = self.run_campaign(
                {"fixed_budget": "timeout", "adaptive": "partial", "fixed_on_demand": "crash",
                 "all_resident": "mismatch"}, tmp=Path(tmp))
            statuses = {r["runId"]: r["status"] for r in results}
            self.assertTrue(any(k.endswith("fixed_budget") and v == "timeout" for k, v in statuses.items()))
            self.assertTrue(any(k.endswith("adaptive") and v == "partial" for k, v in statuses.items()))
            self.assertTrue(any(k.endswith("fixed_on_demand") and v == "failed" for k, v in statuses.items()))
            self.assertTrue(any(k.endswith("all_resident") and v == "nonconforming" for k, v in statuses.items()))
            crashed = next(r for r in results if r["runId"].endswith("fixed_on_demand"))
            self.assertIn("scripted crash", crashed["reason"])
            self.assertTrue(all(r["eventCount"] >= 1 for r in results))

    def test_all_resident_eviction_is_nonconforming(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, results = self.run_campaign({"all_resident": "evict"}, tmp=Path(tmp))
            r = next(r for r in results if r["runId"].endswith("all_resident"))
            self.assertEqual(r["status"], "nonconforming")
            self.assertIn("released", r["reason"])

    def test_preparation_mismatch_aborts_and_is_recorded(self):
        spec = good_specs()[0]
        with tempfile.TemporaryDirectory() as tmp:
            runner = CampaignRunner(FakeDriver({"__": ""}), Path(tmp))
            runner.driver.behaviours = {spec["runId"]: "mismatch_prepare"}
            with self.assertRaises(CampaignAbort):
                runner.run_all([spec])
            result = json.loads((Path(tmp) / spec["runId"] / "result.json").read_text())
            self.assertEqual(result["status"], "failed")
            self.assertIn("mismatch", result["reason"])

    def test_resume_does_not_overwrite_or_silently_rerun(self):
        specs = good_specs()[:2]
        with tempfile.TemporaryDirectory() as tmp:
            driver, first = self.run_campaign(specs=specs, tmp=Path(tmp))
            (Path(tmp) / specs[1]["runId"] / "result.json").unlink()
            driver2 = FakeDriver()
            second = CampaignRunner(driver2, Path(tmp)).run_all(specs)
            self.assertEqual(driver2.executed, [])
            self.assertEqual(second[0]["status"], first[0]["status"])
            self.assertEqual(second[1]["status"], "interrupted")

    def test_retry_has_new_id_and_reason(self):
        spec = good_specs()[0]
        retry = make_retry_spec(spec, "emulator froze", 1)
        self.assertNotEqual(retry["runId"], spec["runId"])
        self.assertEqual(retry["repeatOf"]["runId"], spec["runId"])
        with self.assertRaises(ValueError):
            make_retry_spec(spec, " ", 1)

    def test_invalid_spec_is_recorded_not_run(self):
        spec = copy.deepcopy(good_specs()[0])
        del spec["workload"]["sha256"]
        with tempfile.TemporaryDirectory() as tmp:
            driver = FakeDriver()
            result = CampaignRunner(driver, Path(tmp)).run_one(spec)
            self.assertEqual(result["status"], "failed")
            self.assertEqual(driver.executed, [])

    def test_memory_samples_written_with_timing(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, results = self.run_campaign(specs=good_specs()[:1], tmp=Path(tmp))
            lines = (Path(tmp) / good_specs()[0]["runId"] / "memory_samples.jsonl").read_text().splitlines()
            self.assertTrue(lines)
            first = json.loads(lines[0])
            self.assertIn("tStartNs", first)
            self.assertIn("readMs", first)
            self.assertTrue(results[0]["memory"]["limitations"])


class DeriveTests(unittest.TestCase):
    def ev(self, *payloads):
        return [{"channel": "kv", "payload": p} for p in payloads]

    def test_unverified_when_backend_silent(self):
        self.assertEqual(verify_arm("adaptive", [])["status"], "unverified")

    def test_fallback_is_not_a_resident_hit(self):
        from croptimum_campaign.derive import derive_metrics
        events = self.ev({"kind": "outcome", "mode": "allResident", "path": "resident",
                          "backendPath": "prefill", "hit": True})
        metrics = derive_metrics(events)
        self.assertEqual(metrics["fallbackCount"], 1)
        self.assertEqual(metrics["residentHits"], 0)

    def test_infeasible_event_reported(self):
        v = verify_arm("all_resident", self.ev({"kind": "infeasible", "mode": "allResident",
                                                "reason": "all_resident_single_sequence"}))
        self.assertEqual(v["status"], "infeasible")


class AnalysisTests(unittest.TestCase):
    def build(self, tmp, n_traces=1, behaviours=None, driver_cls=FakeDriver):
        plan = pilot_plan(declaredCapabilities={})
        plan["workloads"] = [{"path": "workloads/dev-v1.json", "scenarios": ["repeated_same_role"]}]
        specs = expand_plan(plan, ROOT)
        CampaignRunner(driver_cls(behaviours or {}), Path(tmp)).run_all(specs)
        return specs

    def test_synthetic_runs_excluded_by_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.build(tmp)
            result = an.analyze(Path(tmp))
            self.assertEqual(result["runCount"], 0)
            self.assertTrue(any("synthetic" in p for p in result["problems"]))

    def test_paired_results_failures_and_missing_visible(self):
        with tempfile.TemporaryDirectory() as tmp:
            specs = self.build(tmp, behaviours={"adaptive": "timeout", "all_resident": "evict"})
            result = an.analyze(Path(tmp), include_synthetic=True)
            self.assertEqual(result["runCount"], len(specs))
            excluded = {e["status"] for e in result["excluded"]}
            self.assertIn("timeout", excluded)
            self.assertIn("nonconforming", excluded)
            self.assertEqual(result["rates"]["adaptive"]["timeout"], 4)
            self.assertEqual(result["rates"]["adaptive"]["completionRate"], 0.0)
            paired = [p for p in result["paired"] if p["arm"] == "fixed_budget" and p["metric"] == "endToEndMs"]
            self.assertTrue(paired)
            # 2 traces: far below the interval threshold, so no interval is claimed
            self.assertTrue(all(p["interval95"] is None for p in paired))
            self.assertTrue(all(p["nPairedTraces"] == 2 for p in paired))  # trace is the unit, not call or repetition
            out = Path(tmp) / "analysis"
            files = an.write_outputs(result, out)
            self.assertTrue(all(f.exists() for f in files))

    def test_mismatched_workload_between_arms_flagged_and_inputs_untouched(self):
        with tempfile.TemporaryDirectory() as tmp:
            specs = self.build(tmp)
            victim = Path(tmp) / specs[0]["runId"] / "manifest.json"
            m = json.loads(victim.read_text())
            m["workload"]["sha256"] = "0" * 64
            victim.write_text(json.dumps(m))
            before = victim.read_text()
            result = an.analyze(Path(tmp), include_synthetic=True)
            self.assertTrue(result["mismatchedBlocks"])
            self.assertEqual(victim.read_text(), before)

    def test_missing_arm_in_block_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            specs = self.build(tmp)
            import shutil
            shutil.rmtree(Path(tmp) / specs[0]["runId"])
            result = an.analyze(Path(tmp), include_synthetic=True)
            self.assertTrue(result["missingArms"])

    def test_interval_reported_only_with_enough_traces(self):
        diffs = list(range(10))
        self.assertIsNotNone(an._bootstrap_ci(diffs))
        self.assertIsNone(an._bootstrap_ci(diffs[:3]))

    def test_sampling_overhead_is_paired_and_counts_unmatched(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            self.build(a)
            self.build(b)
            import shutil
            victim = next(Path(b).iterdir())
            shutil.rmtree(victim)
            out = an.sampling_overhead(Path(a), Path(b))
            self.assertEqual(out["nMatchedPairs"], out["nOff"])
            self.assertEqual(out["unmatchedOn"], 1)
            self.assertEqual(out["medianPairedOverheadMs"], 0)
            self.assertNotIn("interval95", out)

    def test_mismatched_block_is_excluded_from_comparisons(self):
        with tempfile.TemporaryDirectory() as tmp:
            specs = self.build(tmp)
            first = specs[0]
            victim = Path(tmp) / first["runId"] / "manifest.json"
            m = json.loads(victim.read_text())
            m["workload"]["sha256"] = "0" * 64
            victim.write_text(json.dumps(m))
            result = an.analyze(Path(tmp), include_synthetic=True)
            bad = [e for e in result["excluded"] if e["status"] == "mismatched_block"]
            self.assertEqual(len(bad), len(first["schedule"]["armOrder"]))
            counted = {(p["scenario"], p["arm"]): p["nPairedTraces"] for p in result["paired"]
                       if p["metric"] == "endToEndMs"}
            self.assertTrue(all(n <= 2 for n in counted.values()))

    def test_break_even_uses_paired_end_to_end_and_per_call(self):
        def run(arm, e2e, setup=None):
            m = {"device": {"serial": "d"}, "workload": {"scenario": "s"}, "traceId": "t",
                 "arm": {"name": arm}}
            metrics = {"endToEndMs": e2e, "inferenceCalls": 10}
            if setup:
                metrics["checkpointCreateMs"] = setup
            return {"manifest": m, "result": {"metrics": metrics}}
        rows = an._break_even([run("full_prefill", 1000), run("adaptive", 900, setup=500)])
        self.assertEqual(rows[0]["savedPerCallMs"], 10)
        self.assertEqual(rows[0]["breakEvenCalls"], 50)
        none = an._break_even([run("full_prefill", 1000), run("adaptive", 1100, setup=500)])
        self.assertIsNone(none[0]["breakEvenCalls"])


class TtftTests(unittest.TestCase):
    def test_ttft_adds_preparation_back_and_lists_components(self):
        from croptimum_campaign.derive import derive_metrics
        ev = [{"channel": "baseline", "payload": {"event": "inference", "firstTokenUs": 100000,
               "queueUs": 5000, "loadUs": 20000, "checkpointUs": 30000}}]
        m = derive_metrics(ev)
        self.assertEqual(m["timeToFirstTokenMs"], 155)
        self.assertEqual(m["firstTokenAfterPrefillStartMs"], 100)
        self.assertIn("checkpointPrep", m["timeToFirstTokenComponents"])

    def test_ttft_unknown_without_queue_component(self):
        from croptimum_campaign.derive import derive_metrics
        ev = [{"channel": "baseline", "payload": {"event": "inference", "firstTokenUs": 100000}}]
        self.assertIsNone(derive_metrics(ev)["timeToFirstTokenMs"])


class RunnerCloseTests(unittest.TestCase):
    def test_abort_closes_event_files(self):
        import warnings
        spec = good_specs()[0]
        with tempfile.TemporaryDirectory() as tmp:
            runner = CampaignRunner(FakeDriver({spec["runId"]: "mismatch_prepare"}), Path(tmp))
            with warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always")
                with self.assertRaises(CampaignAbort):
                    runner.run_all([spec])
                import gc; gc.collect()
            self.assertEqual([w for w in caught if issubclass(w.category, ResourceWarning)], [])
            (Path(tmp) / spec["runId"] / "events.jsonl").unlink()  # fails on Windows if still open


if __name__ == "__main__":
    unittest.main()
