"""Smart Play forecast validation (docs/features/smart-play-validation.md). Read-only on the logs.

lune run tools/smartplay/export_tables.luau <ZenoProbe/src> <tables.json>
python tools/smartplay/validate.py <tables.json>

Model: peak enemy MaxHealth = K x wave_diff_scale x hp of the strongest listed enemy.
Infinite modes: K x g(wave) x hp of whichever roster enemy is drawn; g is one curve for every map.
"""
import json, math, os, sys
from collections import Counter, defaultdict
from pathlib import Path

LOGS = Path(os.environ["LOCALAPPDATA"]) / "Potassium/workspace/Zeno Hub/Data/smartlog"
TRAIN = 0.7  # earliest share of runs used to learn K, g and final-wave factors

def hp_of(cfg):
    ov = cfg.get("override_stats") or []
    ov = ov[0] if isinstance(ov, list) and ov else ov
    return ov.get("health") if isinstance(ov, dict) else None

def configs(W, key):
    e = W.get(key) or {}
    t = W.get(e.get("template")) or {}
    return {**(t.get("initial_unit_configs") or {}), **(e.get("initial_unit_configs") or {})}

def resolve(W, key, n, logged):
    """Until 2027-01-01 the logger read the template's waves; a stage's own override_waves or waves win."""
    e = W.get(key) or {}
    ws = e.get("override_waves") or e.get("template") and e.get("waves")
    if not ws:
        return logged
    if n > len(ws):
        return None
    cf, w = configs(W, key), ws[n - 1]
    return {"diff": w["wave_diff_scale"],
            "entries": [{"a": x["amount"], "hp": hp_of(cf.get(x["unit"], {}))} for x in w["wave"]]}

def peak(st):
    es = (st or {}).get("entries") or []
    return max(e["hp"] for e in es) * st["diff"] if es and st.get("diff") and all(e.get("hp") for e in es) else None

def load():
    out, bad = [], 0
    for path in sorted(LOGS.glob("*.jsonl")):
        cur = []
        for line in path.open(encoding="utf-8-sig"):
            try:
                r = json.loads(line)
            except ValueError:
                bad += 1
                if cur: out.append(cur)
                cur = []
                continue
            if r.get("type") != "wave":
                continue
            r["id"] = (r.get("level"), r.get("key"), r.get("name"))
            if cur and (cur[-1].get("final") or r["wave"] != cur[-1]["wave"] + 1 or r["id"] != cur[0]["id"]):
                out.append(cur)
                cur = []
            cur.append(r)
        if cur: out.append(cur)
    return [r for r in out if r[0]["wave"] == 1 and r[0]["max_hp"] > 0], bad

def is_infinite(W, r):
    return bool((r.get("static") or {}).get("inf")) or bool((W.get(r.get("key")) or {}).get("infinite")) or "infinite" in str(r.get("level"))

def fit_curve(W, rs):
    """Every (wave, roster enemy) pair votes for a g; a smooth path through the votes settles the ties."""
    votes = defaultdict(lambda: defaultdict(set))
    for i, run in enumerate(rs):
        H = {u: h for u, c in configs(W, run[0].get("key")).items() if (h := hp_of(c))}
        if "normal" not in H:
            continue
        K = run[0]["max_hp"] / H["normal"]
        for r in run[1:]:
            if not r.get("final") and r["max_hp"] > 0:
                for h in set(H.values()):
                    votes[r["wave"]][round(math.log(r["max_hp"] / K / h) * 1000)].add(i)
    # state = (this, previous) log step, so a change of growth rate can be charged for: real kinks are rare
    paths, n = {(0, -105): (0, [(1, 0)])}, 2
    while votes.get(n):
        b = votes[n]
        size = {k: len(b[k] | b.get(k - 1, set()) | b.get(k + 1, set())) for k in b}
        total, nxt = len(set().union(*b.values())), {}
        for k, s in size.items():
            if s < .1 * total: continue
            for (p, pp), (score, path) in paths.items():
                if 20 <= k - p <= 300:
                    v = score + s / total - min(1, abs((k - p) - (p - pp)) / 50)
                    if v > nxt.get((k, p), (-1e9,))[0]: nxt[(k, p)] = (v, path + [(n, k)])
        if not nxt: break
        paths, n = nxt, n + 1
    return {n: math.exp(k / 1000) for n, k in max(paths.values(), key=lambda v: v[0])[1]}

def infinite_k(H, g, seen):
    """Wave 1 can draw a stronger enemy than 'normal', so K is whichever reading puts most waves seen so far on the roster."""
    first = seen[0]["max_hp"]
    def fits(K):
        return sum(any(abs(r["max_hp"] / K / g[r["wave"]] / h - 1) < .01 for h in H.values()) for r in seen if r["wave"] in g)
    return max((first / h for h in sorted(set(H.values()), key=lambda h: h != H["normal"])), key=fits)

def report(name, rows, total):
    """rows = (forecast, observed)"""
    if not rows:
        return print(f"{name:44} no rows")
    err = sorted(abs(f / a - 1) for f, a in rows)
    print(f"{name:44} n {len(rows):6} cover {len(rows) / total:6.1%}  within5 {sum(e <= .05 for e in err) / len(err):6.1%}"
          f"  median {err[len(err) // 2]:7.3%}  p90 {err[int(len(err) * .9)]:7.1%}"
          f"  under20 {sum(f < .8 * a for f, a in rows) / len(rows):5.1%}  over20 {sum(f > 1.2 * a for f, a in rows) / len(rows):5.1%}")

def main(tables):
    W = json.load(open(tables, encoding="utf-8"))["Waves"]
    # self-check: Namek Act 2 wave 2 is 2 normal + 1 strong, not Act 1's 5 normal
    assert peak(resolve(W, "namek_level_2", 2, None)) == 15 and peak(resolve(W, "namek_level_2", 15, None)) == 1800
    runs, bad = load()
    runs.sort(key=lambda r: r[0]["at"])
    cut = int(len(runs) * TRAIN)
    early, late = runs[:cut], runs[cut:]
    print(f"{len(runs)} runs from wave 1, {bad} bad lines; learn on {len(early)}, test on {len(late)} later runs\n")

    priorK, finals, shaky = defaultdict(Counter), defaultdict(Counter), set()
    for run in early:
        b = peak(resolve(W, run[0].get("key"), 1, run[0].get("static")))
        if is_infinite(W, run[0]) or not b: continue
        K = run[0]["max_hp"] / b
        priorK[run[0]["id"]][float(f"{K:.4g}")] += 1
        for r in run[1:]:
            b = peak(resolve(W, r.get("key"), r["wave"], r.get("static")))
            if b and r["max_hp"] > 0:
                q = r["max_hp"] / b / K
                if r.get("final") and r.get("victory"): finals[r["id"]][round(q, 2)] += 1
                elif q > 1.05: shaky.add(r["id"])
    factor = {k: c.most_common(1)[0][0] for k, c in finals.items() if c.most_common(1)[0][1] >= 3 and c.most_common(1)[0][0] > 1.05}

    M, causes, per = defaultdict(list), Counter(), defaultdict(list)
    total = Ktested = 0
    for run in late:
        if is_infinite(W, run[0]): continue
        lid, K, flagged = run[0]["id"], None, False
        known = priorK.get(lid)
        pk = next(iter(known)) if known and len(known) == 1 else None
        for i, r in enumerate(run):
            a, st = r["max_hp"], resolve(W, r.get("key"), r["wave"], r.get("static"))
            b, old = peak(st), peak(r.get("static"))
            if i == 0:
                K = a / b if b else None
                oldK = a / old if old else None
                if pk and b: M["before the match (K of earlier runs), wave 1"].append((pk * b, a)); Ktested += 1
                continue
            if a <= 0: continue
            total += 1
            M["baseline: previous wave's peak"].append((run[i - 1]["max_hp"], a)) if run[i - 1]["max_hp"] > 0 else None
            if old and oldK: M["old audit join"].append((oldK * old, a))
            if pk and b: M["before the match (K of earlier runs), waves 2+"].append((pk * b, a))
            if not (b and K): continue
            M["fixed join"].append((K * b, a))
            per[r.get("level")].append((K * b, a))
            if lid not in shaky and not flagged: M["fixed join, abstain on modifier stages"].append((K * b, a))
            if a > 1.05 * K * b: flagged = True
            q = a / (K * b)
            if q < .95:
                low = any(abs(a / (e["hp"] * st["diff"] * K) - 1) < .02 for e in st["entries"])
                causes["over: top enemy never seen, peak is exactly a weaker listed enemy" if low else "over: unexplained", "last wave" if r.get("final") else "mid"] += 1
            elif q > 1.05:
                causes["under: modifier stage" if lid in shaky or flagged else "under: other", "last wave" if r.get("final") else "mid"] += 1
    print("ALL STAGES EXCEPT KNOWN INFINITE ONES (later runs only; cover = share of waves with a usable table)")
    for k, v in M.items(): report(k, v, Ktested if "wave 1" in k else total)
    print("\nwhy the fixed join still misses:")
    for k, c in causes.most_common(): print("  ", c, *k)
    print("\nfinal-wave factor on wins, learned early:", Counter(factor.values()))
    print("\nworst later stages (share outside 5%):")
    for l, v in sorted(per.items(), key=lambda x: -sum(abs(f / a - 1) > .05 for f, a in x[1]))[:10]: report("  " + str(l), v, len(v))

    print("\nINFINITE MODES")
    inf_e, inf_l = ([r for r in x if is_infinite(W, r[0])] for x in (early, late))
    g = fit_curve(W, inf_e)
    print("g:", {n: round(v, 3) for n, v in g.items() if n <= 12 or n % 5 == 0})
    hit = Counter(); rows, prev, slack, maps = [], [], [], Counter()
    seen = {r[0].get("level") for r in inf_e}
    drawn = defaultdict(Counter)
    def parts(run):
        H = {u: h for u, c in configs(W, run[0].get("key")).items() if (h := hp_of(c))}
        return (sorted(set(H.values())), H) if "normal" in H else None
    for run in inf_e:
        if p := parts(run):
            K = infinite_k(p[1], g, run)
            for r in run[1:]:
                if r["wave"] in g and r["max_hp"] > 0: drawn[r["wave"]][round(r["max_hp"] / K / g[r["wave"]] / p[1]["normal"], 2)] += 1
    for run in inf_l:
        p = parts(run)
        if not p: hit["abstain: no roster"] += len(run) - 1; continue
        for i, r in enumerate(run[1:], 1):
            a, n = r["max_hp"], r["wave"]
            if n not in g: hit["abstain: past the curve"] += 1; continue
            if a <= 0: continue
            K = infinite_k(p[1], g, run[:i])  # only waves before this one
            u = a / K / g[n]
            on = any(abs(u / h - 1) < .01 for h in p[0])
            hit["rows"] += 1; hit["peak is exactly a roster enemy on the curve"] += on
            hit["after wave 5"] += i >= 5; hit["after wave 5, on"] += i >= 5 and on
            if run[0].get("level") not in seen: maps["rows"] += 1; maps["on"] += on
            cap = K * g[n] * p[0][-1]
            hit["inside cap"] += a <= cap * 1.05; slack.append(cap / a)
            prev.append((run[i - 1]["max_hp"] or 1, a))
            rows.append((K * g[n] * p[1]["normal"] * drawn[n].most_common(1)[0][0], a))
    print(dict(hit), "| maps not seen early:", dict(maps))
    slack.sort(); print(f"cap / observed: median {slack[len(slack) // 2]:.1f}x, p90 {slack[int(len(slack) * .9)]:.1f}x")
    report("most common draw so far", rows, len(rows)); report("baseline: previous wave's peak", prev, len(prev))

    print("\nRECORDER (two accounts, same match, same wave)")
    byk = defaultdict(list)
    for run in runs: byk[(run[0]["id"], round(run[0]["max_hp"], 3))].append(run)
    D = Counter()
    for v in byk.values():
        v.sort(key=lambda r: r[0]["at"])
        for x, y in zip(v, v[1:]):
            if y[0]["at"] - x[0]["at"] <= 8 and x[0]["user"] != y[0]["user"]:
                D["matches"] += 1
                for p, q in zip(x, y):
                    if p.get("final") or q.get("final"): continue
                    st = resolve(W, p.get("key"), p["wave"], p.get("static"))
                    listed = sum(e["a"] for e in (st or {}).get("entries") or [])
                    D["waves"] += 1; D["same count"] += p["enemies"] == q["enemies"]; D["same peak"] += abs(p["max_hp"] - q["max_hp"]) <= 1e-3 * max(p["max_hp"], 1)
                    if not is_infinite(W, p) and listed:
                        lo, hi = sorted((p["enemies"], q["enemies"]))
                        D["finite"] += 1; D["one saw fewer, other saw all listed"] += lo < listed == hi; D["both saw fewer"] += hi < listed
    print(dict(D))
    Z = Counter()
    for run in runs:
        if is_infinite(W, run[0]): continue
        b = peak(resolve(W, run[0].get("key"), 1, run[0].get("static")))
        if not b: continue
        K = run[0]["max_hp"] / b
        for r in run[1:]:
            st = resolve(W, r.get("key"), r["wave"], r.get("static"))
            if r.get("final") or not peak(st) or sum(e["a"] for e in st["entries"]) != r["enemies"]: continue
            gap = 1 - r["sum_hp"] / (K * st["diff"] * sum(e["a"] * e["hp"] for e in st["entries"]))
            Z["counts match"] += 1; Z["total HP within 1%"] += abs(gap) <= .01; Z["total HP short by more"] += gap > .01
            if gap > .01:
                miss = gap * sum(e["a"] * e["hp"] for e in st["entries"])
                Z["short by exactly one listed enemy (read as 0 HP)"] += any(abs(miss / e["hp"] - 1) < .01 for e in st["entries"])
    print(dict(Z))

if __name__ == "__main__":
    main(sys.argv[1])
