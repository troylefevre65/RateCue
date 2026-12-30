#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Runs RateCue's MIDI Setup Switcher against made-up devices and a made-up Music (issue #132). It reaches no
# Core Audio, no Music and no device, and changes nothing on this Mac but the build folder.
#
#   sh Scripts/virtual-dac.sh [changes] [first seed]   cases made from seeds, until so many changes of streams
#                                                      were heard: 2,000 from seed 1, unless it is told otherwise
#   sh Scripts/virtual-dac.sh quick <kind> [cases] [first seed]
#                                                      cases in which one thing comes on the heels of another: 200 from
#                                                      seed 1, unless it is told otherwise. The kinds are plain, labels,
#                                                      options, device and ignored: VirtualQuickDeeds.swift has them
#   sh Scripts/virtual-dac.sh replay <file> [strict]   the cases of a file, one JSON object on a line. One of the quick
#                                                      deeds is judged with "strict" as it is there
#
# The report goes to the terminal, and as text and JSON to .build/virtual-dac. What RateCue said of each change, beside
# what was so, is in report-states.jsonl there, one JSON object on a line. The exit code is 0 only when all held that
# must hold.
set -eu

cd "$(dirname "$0")/.."
out=".build/virtual-dac"
mkdir -p "$out"
rm -f "$out/report.txt" "$out/report.json" "$out/report-states.jsonl"

revision="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
[ -z "$(git status --porcelain 2>/dev/null)" ] || revision="$revision, with changes that are not committed"

if [ "${1:-}" = replay ]; then
    [ -f "${2:-}" ] || { echo "usage: sh Scripts/virtual-dac.sh replay <file> [strict]" >&2; exit 2; }
    RATECUE_VIRTUAL_DAC_REPLAY="$2"
    export RATECUE_VIRTUAL_DAC_REPLAY
    if [ "${3:-}" = strict ]; then RATECUE_VIRTUAL_DAC_STRICT=1; export RATECUE_VIRTUAL_DAC_STRICT; fi
elif [ "${1:-}" = quick ]; then
    usage="usage: sh Scripts/virtual-dac.sh quick plain|labels|options|device|ignored [cases] [first seed]"
    case "${2:-}" in plain | labels | options | device | ignored) ;; *) echo "$usage" >&2; exit 2;; esac
    case "${3:-200}${4:-1}" in *[!0-9]*) echo "$usage" >&2; exit 2;; esac
    RATECUE_VIRTUAL_DAC_QUICK="$2"
    RATECUE_VIRTUAL_DAC_CASES="${3:-200}"
    RATECUE_VIRTUAL_DAC_SEED="${4:-1}"
    export RATECUE_VIRTUAL_DAC_QUICK RATECUE_VIRTUAL_DAC_CASES RATECUE_VIRTUAL_DAC_SEED
else
    case "${1:-2000}${2:-1}" in *[!0-9]*) echo "usage: sh Scripts/virtual-dac.sh [changes] [first seed]" >&2; exit 2;; esac
    RATECUE_VIRTUAL_DAC_CHANGES="${1:-2000}"
    RATECUE_VIRTUAL_DAC_SEED="${2:-1}"
    export RATECUE_VIRTUAL_DAC_CHANGES RATECUE_VIRTUAL_DAC_SEED
fi
RATECUE_VIRTUAL_DAC_REPORT="$PWD/$out/report"
RATECUE_VIRTUAL_DAC_REVISION="$revision"
export RATECUE_VIRTUAL_DAC_REPORT RATECUE_VIRTUAL_DAC_REVISION

status=0
swift test --filter 'VirtualDACSweepTests/theSweepThatWasAskedFor' > "$out/tests.txt" 2>&1 || status=$?
if [ ! -f "$out/report.txt" ]; then
    tail -40 "$out/tests.txt" >&2
    exit 1
fi
cat "$out/report.txt"
exit "$status"
