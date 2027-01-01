"""Offline audit. One observation per account per wave, never pool calibration across runs."""
import os, json
from collections import Counter, defaultdict
from pathlib import Path

def basis(row):
    wave = row.get("static") or {}
    entries = wave.get("entries") or []
    if entries and all(e.get("hp") for e in entries):
        return max(e["hp"] for e in entries) * (wave.get("diff") or 0)
    return 0

def complete(row):
    entries = (row.get("static") or {}).get("entries") or []
    return bool(entries) and all(isinstance(e.get("a"), (int, float)) for e in entries) and sum(e["a"] for e in entries) == row.get("enemies")

def audit(folder):
    counts = Counter()
    groups = defaultdict(Counter)
    for path in folder.glob("*.jsonl"):
        previous = scale = None
        for line in path.open(encoding="utf-8-sig"):
            try:
                row = json.loads(line)
            except ValueError:
                counts["bad"] += 1
                previous = scale = None
                continue
            if row.get("type") != "wave":
                continue
            counts["rows"] += 1
            key = (row.get("level"), row.get("key"), row.get("name"))
            n = row["wave"]
            base, actual = basis(row), row.get("max_hp") or 0
            if n == 1:
                first_complete = complete(row)
                scale = actual / base if base and actual > 0 else None
                counts["starts"] += 1
                counts["calibrated"] += int(bool(scale))
            elif previous != (key, n - 1):
                scale = None
            elif scale and base and actual > 0:
                error = abs(scale * base / actual - 1)
                matched = first_complete and complete(row)
                for c in (counts, groups[key[0]]):
                    c["first"] += int(first_complete)
                    c["first5"] += int(first_complete and error <= .05)
                    c["matched"] += int(matched)
                    c["matched5"] += int(matched and error <= .05)
                    c["tested"] += 1
                    c["within5"] += int(error <= .05)
                    c["within20"] += int(error <= .20)
                    c["under20"] += int(scale * base < .8 * actual)
                    c["final"] += int(bool(row.get("final")))
                    c["nonfinal5"] += int(not row.get("final") and error <= .05)
            previous = None if row.get("final") else (key, n)
            if not previous:
                scale = None
    assert counts["within5"] <= counts["within20"] <= counts["tested"] <= counts["rows"]
    return counts, groups

if __name__ == "__main__":
    total, levels = audit(Path(os.environ["LOCALAPPDATA"]) / "Potassium/workspace/Zeno Hub/Data/smartlog")
    print(total, len(levels))
    for level, c in sorted(levels.items(), key=lambda pair: -pair[1]["tested"]):
        print(level, c["tested"], c["within5"], c["within20"], c["under20"], c["matched"], c["matched5"], c["first"], c["first5"])

