#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Writes what StreamWatch recorded as cases for Scripts/virtual-dac.sh.

    python3 Scripts/virtual-dac-cases.py [database] > my-cases.jsonl
    sh Scripts/virtual-dac.sh replay my-cases.jsonl

Each line is a run of tracks as they followed one another: the rate and the bit depth of each, how long it is, and
when it was left for the next one, all counted from the start of the run. No title, no name, no identifier and no
date is read for it. The lengths are still those of the tracks, so the file is for this Mac: keep it off public
pages. The database is opened to read and nothing else.
"""
import json
import os
import sqlite3
import sys

PROFILES = ["A", "B", "Per-rate"]
LONGEST = 12  # tracks in one case
GAP = 5.0  # seconds without music after which a new case begins


def rows(path):
    database = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    return database.execute(
        "SELECT est_start, duration, decoder_rate_hz, decoder_bit_depth FROM track_formats"
        " WHERE decoder_rate_hz IS NOT NULL AND duration > 10 ORDER BY est_start"
    ).fetchall()


def runs(tracks):
    """The tracks that followed one another without a break, as (heard for, length, rate, depth)."""
    run = []
    for (start, length, rate, depth), following in zip(tracks, tracks[1:] + [None]):
        heard = following[0] - start if following else length
        goes_on = following is not None and 0.5 < heard < length + GAP
        run.append((min(heard, length) if goes_on else length, length, int(rate), int(depth) if depth else None))
        if not goes_on or len(run) == LONGEST:
            yield run
            run = []


def case(number, run, profile):
    tracks, acts, at = [], [], 0.0
    for index, (heard, length, rate, depth) in enumerate(run):
        # A long track is made shorter, so that a case takes no longer than it has to: what matters is its end.
        left_early = heard < length - 2
        kept = round(min(heard, 60.0) if left_early else min(length, 60.0), 1)
        stream = {"rate": rate} if depth is None else {"rate": rate, "depth": depth}
        tracks.append({"stream": stream, "length": round(kept + 30, 1) if left_early else kept})
        if left_early and index + 1 < len(run):
            acts.append({"at": round(at + kept, 3), "deed": "skip"})
        at += kept
    return {
        "name": f"run {number} on {profile}", "profile": profile, "startsAt": {"rate": 48000, "depth": 24},
        "options": {"switcher": True, "matchBitDepth": True, "atLeast24Bits": False, "hold": False, "lead": 300},
        "tracks": tracks, "acts": acts, "timing": {},
    }


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/streamwatch/streamwatch.db")
    for number, run in enumerate(runs(rows(path)), start=1):
        if len(run) > 1:
            print(json.dumps(case(number, run, PROFILES[number % len(PROFILES)]), sort_keys=True))


if __name__ == "__main__":
    main()
