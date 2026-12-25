"""Makes the cases the Dart policy is tested with.

python make_cases.py <policy_cases.json of the handover>

Takes the situations of the handover's cases, which come from tuning questions only, and
answers them again with policy_reference.py. No result of a test question is used.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import policy_reference as R  # noqa: E402

PACKAGE = os.path.join(HERE, "..", "..", "packages", "croptimum_orchestration")
STEP = {"writer": "answer", "judge": "answer", "rewrite": "answer"}


def main(source):
    config = json.load(open(os.path.join(PACKAGE, "config", "cost_policy.v1.json")))
    out, seen = [], set()
    for case in json.load(open(source)):
        step, agent = STEP.get(case["step"], case["step"]), case.get("agent")
        if agent == "J":
            agent = "S"  # the two are one step
        turn, link = case["turn"], case["link"]
        key = json.dumps([step, agent, turn, link], sort_keys=True)
        if key in seen:
            continue
        seen.add(key)
        policy = R.Policy(config)
        policy.link_history.bands = [list(b) for b in link]
        x = R.Turn(**turn)
        new = {"step": step, "link": link, "turn": turn}
        if step == "start":
            new["scores"] = {"/".join(k): v for k, v in policy.scores(x).items()}
            new["answer"] = policy.start(x)
            new["answerNoCloudTurn"] = policy.start(x, cloud_turn=False)
            new["answerNoCloudPlan"] = policy.start(x, cloud_turn=False, cloud_planner=False)
        elif step == "specialists":
            new["answer"] = policy.specialists(x)
        elif step == "answer":
            new["answer"] = policy.answer(x)
        else:
            new["agent"], new["answer"] = agent, policy.after_lost_call(x, agent)
        new["pHard"] = policy.p_hard(x)
        out.append(new)
    target = os.path.join(PACKAGE, "test", "fixtures", "cost_policy_cases.json")
    with open(target, "w") as f:
        f.write("[\n" + ",\n".join(json.dumps(c, separators=(",", ":")) for c in out) + "\n]\n")
    from collections import Counter

    print(Counter((c["step"], json.dumps(c["answer"])) for c in out))


if __name__ == "__main__":
    main(sys.argv[1])
