#!/usr/bin/env python3
"""Prints how each variant of the web experiments is doing, from GoatCounter's counts.

    tools/experiments.py                       # the last 30 days
    tools/experiments.py --start 2027-01-02    # since an experiment began
    tools/experiments.py --test                # check the sums, without a key

It needs an API key with "Read statistics", from GOATCOUNTER_TOKEN or
~/.config/goatcounter/token, like tools/stats.sh. What each experiment tries is in
sidlakkoju.github.io's site/ANALYTICS.md.
"""
import argparse
import datetime
import json
import os
import pathlib
import random
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = os.environ.get("GOATCOUNTER_URL", "https://sidlakkoju.goatcounter.com") + "/api/v0/"
# Each experiment's variants, and the steps its visitors can take. The last step decides.
EXPERIMENTS = {
    "start": (("a", "menu"), ("b", "straight to a race"), ("race", "drove")),
    "hero": (("a", "the car alone"), ("b", "name and Play at once"), ("play", "race", "drove")),
}
STEPS = {"play": "clicked Play", "race": "started a race", "drove": "still driving at 15 s"}
# Fewer than this in either variant says nothing, however large the gap looks.
ENOUGH = 50
SURE = 0.95


def events():
    return [f"exp-{name}-{letter}{step}" for name, (a, b, steps) in EXPERIMENTS.items()
            for letter in (a[0], b[0]) for step in ("", *("-" + s for s in steps))]


def fetch(start, token):
    """Visitors per event since start."""
    query = [("start", start + "T00:00:00Z"), ("limit", "100"), ("path_by_name", "true")]
    query += [("include_paths", event) for event in events()]
    request = urllib.request.Request(API + "stats/hits?" + urllib.parse.urlencode(query),
                                     headers={"Authorization": "Bearer " + token})
    # GoatCounter answers a key's first request of the day with a 404.
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=30) as answer:
                return {hit["path"]: hit["count"] for hit in json.load(answer)["hits"] or []}
        except urllib.error.HTTPError as error:
            if error.code != 404 or attempt == 2:
                sys.exit(f"GoatCounter answered {error.code}: {error.read().decode(errors='replace')[:200]}")
            time.sleep(1)


def chance_b_wins(a, b, draws=40000):
    """The chance that b's true rate is higher, for (visitors, successes) and a flat prior."""
    dice = random.Random(1)
    draw = lambda n, hits: dice.betavariate(1 + hits, 1 + max(n - hits, 0))
    return sum(draw(*b) > draw(*a) for _ in range(draws)) / draws


def report(name, counts):
    a, b, steps = EXPERIMENTS[name]
    visitors = {v[0]: counts.get(f"exp-{name}-{v[0]}", 0) for v in (a, b)}
    lines = [f"{name}: {a[1]} (a) or {b[1]} (b)",
             f"  {'':24}{'a':>14}{'b':>14}", f"  {'visitors':24}{visitors['a']:>14}{visitors['b']:>14}"]
    for step in steps:
        row = f"  {STEPS[step]:24}"
        for letter in "ab":
            n, hits = visitors[letter], counts.get(f"exp-{name}-{letter}-{step}", 0)
            row += f"{hits} ({hits / n:.0%})".rjust(14) if n else "-".rjust(14)
        lines.append(row)
    if not any(visitors.values()):
        return lines + ["  No visitors yet."]
    fewest = min(visitors.values())
    if fewest < ENOUGH:
        return lines + [f"  Too early to say: {fewest} visitors in the smaller variant, wait for {ENOUGH}."]
    chance = chance_b_wins(*((visitors[v], counts.get(f"exp-{name}-{v}-{steps[-1]}", 0)) for v in "ab"))
    lines.append(f"  Chance that b is better at \"{STEPS[steps[-1]]}\": {chance:.0%}")
    winner = b if chance >= SURE else a if chance <= 1 - SURE else None
    return lines + [f"  Keep {winner[0]}: {winner[1]}." if winner else f"  No clear winner yet ({SURE:.0%} either way decides)."]


def test():
    assert 0.45 < chance_b_wins((100, 20), (100, 20)) < 0.55
    assert chance_b_wins((100, 10), (100, 40)) > 0.99
    assert chance_b_wins((100, 40), (100, 10)) < 0.01
    # Visitors are counted afresh every 8 hours, so a step can outnumber them.
    assert chance_b_wins((50, 60), (50, 10)) < 0.01
    counts = {"exp-start-a": 60, "exp-start-a-drove": 6, "exp-start-b": 60, "exp-start-b-drove": 30}
    assert report("start", counts)[-1] == "  Keep b: straight to a race."
    assert report("start", {**counts, "exp-start-b-drove": 7})[-1].startswith("  No clear winner")
    assert report("start", {**counts, "exp-start-b": 20})[-1].startswith("  Too early")
    assert report("hero", counts)[-1] == "  No visitors yet."
    assert len(events()) == 14 and "exp-hero-b-play" in events()
    print("PASS  experiments.py")


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    month_ago = datetime.date.today() - datetime.timedelta(days=30)
    options.add_argument("--start", type=datetime.date.fromisoformat, default=month_ago, help="first day, YYYY-MM-DD")
    options.add_argument("--test", action="store_true")
    chosen = options.parse_args()
    if chosen.test:
        return test()
    saved = pathlib.Path("~/.config/goatcounter/token").expanduser()
    token = os.environ.get("GOATCOUNTER_TOKEN") or (saved.read_text().strip() if saved.exists() else "")
    if not token:
        sys.exit(f"No GoatCounter key: set GOATCOUNTER_TOKEN or write it to {saved}.")
    counts = fetch(chosen.start.isoformat(), token)
    print(f"Visitors since {chosen.start}\n")
    print("\n\n".join("\n".join(report(name, counts)) for name in EXPERIMENTS))


if __name__ == "__main__":
    main()
