"""The placement policy the Dart code is checked against (ADR 0027). Standard library only.

Taken from Randeepa's handover of 26 December 2026 (policy c-hard-1), with two changes:
the Synthesizer and the Judge always run at one site, and the caller says which ways of
starting a question exist. The weights and tables are unchanged and were NOT tuned again.

Sites: 'L' phone, 'C' cloud, 'T' checked facts only. Steps: P planner, D disease, W weather, S synthesizer, J judge.
Kind of question: 'D' disease, 'W' weather, 'B' both. Pairs such as q[step][site] are (easy, hard).
All functions are pure except LinkHistory.
"""
import math
from dataclasses import dataclass, field

INF = float("inf")


@dataclass
class Turn:
    """What the phone knows now. Nothing here comes from the right answer."""
    kind: str                       # D, W or B
    hard_flag: bool                 # a simple rule says the question looks hard
    slm_ok: bool                    # enough memory and battery for the phone model
    link_up: bool
    rtt: float                      # seconds
    mbps: float                     # upload speed
    photo_bytes: float
    thermal: float                  # 1.0 = normal phone speed
    cold: dict                      # P, S, J -> True when the role's prompt is not loaded
    t: float = 0.0                  # seconds since the farmer sent the question
    recent_drops: int = 0           # link drops seen in this question, one for starting offline included
    started_down: bool = False
    done: dict = field(default_factory=dict)      # agent -> site that did it
    reported: dict = field(default_factory=dict)  # phone specialist -> True when it says it could not do the job
    plan_failed: bool = False       # the phone planner visibly failed
    mode: str = None                # cloud, hybrid or mobile, once chosen


class LinkHistory:
    """Kept on the phone between questions, for each speed band."""
    def __init__(self): self.bands = [[0.0, 0.0, 0.0, 0.0] for _ in range(3)]  # drops, seconds, questions, started offline
    @staticmethod
    def band(mbps): return 0 if mbps < 0.55 else (1 if mbps < 1.1 else 2)
    def end_turn(self, x, phone_owned):
        """phone_owned: also true for a question that was later restarted in the cloud."""
        s = self.bands[self.band(x.mbps)]; s[2] += 1; s[3] += 1 if x.started_down else 0
        if phone_owned and x.t > 0: s[0] += max(0, x.recent_drops - (1 if x.started_down else 0)); s[1] += x.t


class Policy:
    def __init__(self, config, link=None):
        self.c = config; self.link_history = link or LinkHistory()
        self.mu, self.lam, self.nu, self.kappa = (config["weights"][k] for k in ("mu", "lam", "nu", "kappa"))

    # ---------------------------------------------------------------- beliefs
    def link(self, x):
        """(drops per second, expected length of an outage)"""
        d, sec, n, n0 = self.link_history.bands[LinkHistory.band(x.mbps)]
        h = (d + 0.5) / (sec + 100.0); down = (n0 + 0.5) / (n + 10.0)
        outage = min(30.0, max(2.0, down / (1 - down) / h))
        here = max(0, x.recent_drops - (1 if x.started_down else 0))
        return (h * 40.0 + here) / (40.0 + x.t), outage

    def p_hard(self, x):
        c, k = self.c, self.c["kinds"][x.kind]; h = c["hard_share"]
        a, b = (c["flag_recall"], c["flag_false"]) if x.hard_flag else (1 - c["flag_recall"], 1 - c["flag_false"])
        p = h * a / (h * a + (1 - h) * b); odds = p / (1 - p)
        (e, d), (ve, vh) = k["q"]["P"]["L"], k["reports"]["P"]
        if x.plan_failed: odds *= (1 - d) * vh / max((1 - e) * ve, 1e-6)
        elif x.done.get("P") == "L": odds *= (1 - (1 - d) * vh) / (1 - (1 - e) * ve)
        return odds / (1 + odds)

    # ---------------------------------------------------------------- one step at one site: (seconds, tokens, quality loss)
    def q(self, x, a, site, ph):
        e, h = self.c["kinds"][x.kind]["q"][a][site]; return (1 - ph) * e + ph * h

    def text_loss(self, x, s, j, ph):
        """loss from a bad text by writer s, after judge j had its chance"""
        def bad(g):
            f = 1 - self.c["kinds"][x.kind]["q"]["S"][s][g]
            return f if s == "T" else f * (1 - self.c["judge_catch"][j] * self.c["repair_cloud"])
        return 0.5 * ((1 - ph) * bad(0) + ph * bad(1))

    def loss(self, x, a, site, ph):
        if a == "P": return (1 - self.q(x, "P", site, ph)) * 0.65
        if a == "S": return 0.0                       # priced once, with the judge
        if a == "J": return self.text_loss(x, x.done.get("S", "C"), site, ph)
        return (1 - self.q(x, a, site, ph)) * 0.7 / (2 if x.kind == "B" else 1)

    def cloud(self, x, a, down):
        k = self.c["kinds"][x.kind]; work = k["cloud_s"][a]
        e = x.rtt + ((x.photo_bytes if a == "D" else 0) + 4000) * 8 / (x.mbps * 1e6) + work
        h, outage = self.link(x); pf = 1 - math.exp(-h * e); odds = pf / max(1 - pf, 0.05)
        t = e + min(1.0, odds) * (e / 2 + 2 + outage * (1 + max(0.0, math.log(max(odds, 1e-9)))))
        return t + (outage if down else 0), k["cloud_tokens"][a] * (1 + odds * work / e)

    def phone(self, x, a):
        s = self.c["kinds"][x.kind]["phone_s"][a]
        if a in "PSJ": return s * x.thermal + (self.c["cold_s"] if x.cold[a] else 0) if x.slm_ok else INF
        return s + (x.rtt if a == "W" else 0)

    def options(self, x, a, ph, down, retry):
        """down: count the wait for the link. retry: a phone specialist that reports failure is run again in the cloud."""
        t, tok = self.cloud(x, a, down); r = {"C": (t, tok, self.loss(x, a, "C", ph))}
        tl = self.phone(x, a)
        if tl == INF: return r
        ql = self.loss(x, a, "L", ph); share = 0.7 / (2 if x.kind == "B" else 1)
        if a == "W":                                   # an old forecast if the link is or goes down
            gone = 1.0 if down or not x.link_up else 1 - math.exp(-self.link(x)[0] * tl)
            ql += gone * (1 - 0.6 * self.c["cached_forecast_share"]) * share
        r["L"] = (tl, 0.0, ql)
        if a in "DW" and retry and x.link_up and not down:
            k = self.c["kinds"][x.kind]; L, C = k["q"][a]["L"], k["q"][a]["C"]; v, f = k["reports"][a], k["reports_false"][a]; w = (1 - ph, ph)
            again = sum(w[g] * ((1 - L[g]) * v[g] + L[g] * f[g]) for g in (0, 1))
            fixed = sum(w[g] * v[g] * max(0, C[g] - L[g]) for g in (0, 1))
            r["L"] = (tl + again * t, again * tok, ql - fixed * share)
        return r

    def rest(self, x, a):
        c = self.c["kinds"][x.kind]["cloud_s"]
        return {"P": max(c.get("D", 0), c.get("W", 0)) + c["S"] + c["J"], "D": c["S"] + c["J"], "W": c["S"] + c["J"], "S": c["J"], "J": 0.0}[a]

    def cost(self, x, a, o):
        return o[0] + self.lam * o[1] / 1000 + self.mu * o[2] + self.kappa * max(0.0, x.t + o[0] + self.rest(x, a) - 30)

    def best(self, x, a, retry):
        r = self.options(x, a, self.p_hard(x), not x.link_up, retry); return min(r, key=lambda s: self.cost(x, a, r[s]))

    def ending(self, x, mode, ph):
        """((cost, site) of the best pair, cost of checked facts only). The pair is never split."""
        S = self.options(x, "S", ph, not x.link_up, False); J = self.options(x, "J", ph, False, False); best = None
        for s in S:
            if mode == "mobile" and s != "L": continue
            t = S[s][0] + J[s][0]
            c = t + self.lam * (S[s][1] + J[s][1]) / 1000 + self.nu * self.text_loss(x, s, s, ph) + self.kappa * max(0.0, x.t + t - 30)
            if best is None or c < best[0]: best = (c, s)
        f = self.c["facts_s"]
        return best, f + self.nu * self.text_loss(x, "T", None, ph) + self.kappa * max(0.0, x.t + f - 30)

    # ---------------------------------------------------------------- decision 1, before planning
    def scores(self, x):
        """{(mode, planner site): cost}. The lowest wins."""
        c, k = self.c, self.c["kinds"][x.kind]; s, tok = k["cloud_s"], k["cloud_tokens"]; h, outage = self.link(x); down = not x.link_up; ph0 = self.p_hard(x)
        up = (x.photo_bytes + 2000) * 8 / (x.mbps * 1e6) + x.rtt; odds = math.expm1(min(h * up, 3))
        t = up + min(1, odds) * (up / 2 + outage) + s["P"] + max(s.get("D", 0), s.get("W", 0)) + s["S"] + s["J"]
        t += min(1, outage * h / (1 + outage * h)) * outage + (outage if down else 0)
        loss = self.mu * sum(self.loss(x, a, "C", ph0) for a in s if a in "PDW") + self.nu * self.text_loss(x, "C", "C", ph0)
        cloud = t + self.lam * sum(tok.values()) / 1000 + loss + self.kappa * max(0.0, t - 30); out = {("cloud", "C"): cloud}
        (e, d), (ve, vh) = k["q"]["P"]["L"], k["reports"]["P"]; fe, fh = (1 - e) * ve, (1 - d) * vh
        pf = (1 - ph0) * fe + ph0 * fh                 # chance that the phone planner visibly fails
        for mode, site in (("hybrid", "L"), ("mobile", "L"), ("hybrid", "C")):
            if site == "L" and not x.slm_ok: continue
            tp, tokp, _ = self.options(x, "P", ph0, down and site == "C", False)[site]
            fail, ph = (pf, ph0 * (1 - fh) / (1 - pf)) if site == "L" else (0.0, ph0)
            y = Turn(**{**x.__dict__, "t": c["phone_overhead_s"] + tp}); times = []; money = 0.0
            for a in "DW":
                if a not in s: continue
                r = self.options(y, a, ph, down, mode == "hybrid")
                if mode == "mobile": r = {"L": r["L"]}
                b = r[min(r, key=lambda z: r[z][0] + self.lam * r[z][1] / 1000 + self.mu * r[z][2])]
                times.append(b[0]); money += self.lam * b[1] / 1000 + self.mu * b[2]
            y.t += max(times); pair, facts = self.ending(y, mode, ph)
            silent = 0.65 * ((1 - ph0) * (1 - k["q"]["P"][site][0]) + ph0 * (1 - k["q"]["P"][site][1]) - fail)
            out[mode, site] = (c["phone_overhead_s"] + tp + self.lam * tokp / 1000 + self.mu * max(0.0, silent)
                               + fail * cloud + (1 - fail) * (max(times) + money + (facts if pair is None else min(pair[0], facts))))
        return out

    def start(self, x, cloud_turn=True, cloud_planner=True):
        """-> (mode, planner site), or None when nothing is left. Call it again only for a new question."""
        r = {k: v for k, v in self.scores(x).items() if (cloud_turn or k[0] != "cloud") and (cloud_planner or k != ("hybrid", "C"))}
        if not r: return None
        k = min(r, key=r.get)
        if k == ("hybrid", "L") and r.get(("mobile", "L"), INF) <= r[k] + 1e-9: k = ("mobile", "L")
        return k

    # ---------------------------------------------------------------- decisions 2 to 5, during a phone-owned turn
    def specialists(self, x):
        """-> {'D': site, 'W': site}. Both are chosen together because they run side by side."""
        need = [a for a in "DW" if a in self.c["kinds"][x.kind]["cloud_s"]]
        if x.mode == "mobile": return {a: "L" for a in need}
        if len(need) == 1: return {need[0]: self.best(x, need[0], True)}
        ph = self.p_hard(x); d, w = (self.options(x, a, ph, not x.link_up, True) for a in "DW")
        i, j = min(((i, j) for i in d for j in w), key=lambda k: self.cost(x, "D", (max(d[k[0]][0], w[k[1]][0]), d[k[0]][1] + w[k[1]][1], d[k[0]][2] + w[k[1]][2])))
        return {"D": i, "W": j}

    def run_again_in_cloud(self, x, a):
        """After a phone specialist ended. If the cloud also fails, keep the phone's result."""
        return x.mode == "hybrid" and x.link_up and bool(x.reported.get(a))

    def answer(self, x):
        """-> 'L' or 'C' for the Synthesizer and the Judge together, or 'T' for the checked facts alone."""
        b, facts = self.ending(x, x.mode, self.p_hard(x)); return "T" if b is None or facts < b[0] else b[1]

    def after_lost_call(self, x, a):
        """A cloud call was lost. a: P, D, W, or S for the answer step. -> 'WAIT' for the link and send again, or 'L' phone."""
        if a == "S": return "WAIT" if self.ending(x, x.mode, self.p_hard(x))[0][1] == "C" else "L"
        if x.reported.get(a): return "WAIT" if x.link_up else "L"
        if a == "P" and not x.slm_ok: return "WAIT"
        return "WAIT" if self.best(x, a, x.mode == "hybrid") == "C" else "L"
