"""Command line: validate | freeze | plan | run | retry | analyze | overhead."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from . import analyze as analysis
from .events import atomic_write_json
from .plan import ROOT, expand_plan, freeze, load_json, verify_frozen
from .runner import CampaignAbort, CampaignRunner, make_retry_spec
from .spec import validate_plan, validate_run_spec


def _driver(args, plan):
    if args.driver == "fake":
        from .fake_driver import FakeDriver
        behaviours = json.loads(args.fake_behaviours) if args.fake_behaviours else {}
        return FakeDriver(behaviours)
    from .device import Adb, AdbDriver
    return AdbDriver(Adb(args.serial, args.adb), Path(args.apk) if args.apk else None)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(prog="campaign")
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("validate", "freeze", "plan", "run"):
        p = sub.add_parser(name)
        p.add_argument("plan", type=Path)
        p.add_argument("--base", type=Path, default=ROOT, help="folder holding workloads/ and evidence/")
        if name == "freeze":
            p.add_argument("--output", type=Path, required=True)
        if name in ("plan", "run"):
            p.add_argument("--frozen", type=Path)
        if name == "plan":
            p.add_argument("--output", type=Path)
        if name == "run":
            p.add_argument("--out", type=Path, required=True)
            p.add_argument("--driver", choices=("adb", "fake"), default="adb")
            p.add_argument("--serial")
            p.add_argument("--adb", default="adb")
            p.add_argument("--apk")
            p.add_argument("--dry-run", action="store_true",
                           help="expand, validate and write manifests with no device contact")
            p.add_argument("--fake-behaviours", help="JSON {runId|arm: behaviour} for the fake driver")
            p.add_argument("--timeout", type=float)
    r = sub.add_parser("retry")
    r.add_argument("campaign", type=Path)
    r.add_argument("--run-id", required=True)
    r.add_argument("--reason", required=True)
    a = sub.add_parser("analyze")
    a.add_argument("runs", type=Path)
    a.add_argument("--out", type=Path, required=True)
    a.add_argument("--include-synthetic", action="store_true")
    o = sub.add_parser("overhead")
    o.add_argument("--sampling-on", type=Path, required=True)
    o.add_argument("--sampling-off", type=Path, required=True)
    args = parser.parse_args(argv)

    if args.command == "analyze":
        result = analysis.analyze(args.runs, include_synthetic=args.include_synthetic)
        for p in analysis.write_outputs(result, args.out):
            print(p)
        print(f"{result['runCount']} runs; {len(result['excluded'])} excluded; "
              f"{len(result['problems'])} problems")
        return 0
    if args.command == "overhead":
        print(json.dumps(analysis.sampling_overhead(args.sampling_on, args.sampling_off), indent=2))
        return 0
    if args.command == "retry":
        manifest = load_json(args.campaign / args.run_id / "manifest.json")
        n = len(list(args.campaign.glob(f"{args.run_id}-retry*"))) + 1
        spec = make_retry_spec(manifest, args.reason, n)
        print(f"retry spec for {spec['runId']} created; run it with `run` after adding it to a plan")
        atomic_write_json(args.campaign / f"{spec['runId']}.pending.json", spec)
        return 0

    plan = load_json(args.plan)
    errors = validate_plan(plan)
    if errors:
        print("INVALID PLAN:\n  " + "\n  ".join(errors))
        return 2
    if args.command == "validate":
        print("plan is valid")
        return 0
    if args.command == "freeze":
        atomic_write_json(args.output, freeze(args.plan, args.base))
        print(f"frozen -> {args.output}")
        return 0
    frozen = load_json(args.frozen) if args.frozen else None
    if frozen:
        changed = verify_frozen(frozen, args.plan, args.base)
        if changed:
            print("FROZEN INPUTS CHANGED:\n  " + "\n  ".join(changed))
            return 2
    specs = expand_plan(plan, args.base, frozen=frozen)
    if args.command == "plan":
        text = json.dumps(specs, indent=2)
        if args.output:
            args.output.write_text(text, encoding="utf-8")
        print(f"{len(specs)} runs planned; first arm orders: " +
              "; ".join(" > ".join(s["schedule"]["armOrder"]) for s in specs[:1]))
        return 0
    bad = [(s["runId"], e) for s in specs for e in validate_run_spec(s)][:10]
    if plan["stage"] == "final" and bad:
        print("REFUSING FINAL RUN, spec problems:\n  " + "\n  ".join(f"{i}: {e}" for i, e in bad))
        return 2
    if args.dry_run:
        from .fake_driver import FakeDriver
        runner = CampaignRunner(FakeDriver({"__none__": ""}), args.out, validate_for_run=False)
        args.out.mkdir(parents=True, exist_ok=True)
        for s in specs:
            (args.out / s["runId"]).mkdir(parents=True, exist_ok=False)
            atomic_write_json(args.out / s["runId"] / "manifest.json", s)
        print(f"dry run: {len(specs)} manifests written, no device contact, no results")
        return 0
    runner = CampaignRunner(_driver(args, plan), args.out, timeout_override_s=args.timeout)
    try:
        results = runner.run_all(specs)
    except CampaignAbort as exc:
        print(f"CAMPAIGN ABORTED: {exc}")
        return 3
    counts: dict[str, int] = {}
    for res in results:
        counts[res["status"]] = counts.get(res["status"], 0) + 1
    print(json.dumps(counts))
    return 0


if __name__ == "__main__":
    sys.exit(main())
