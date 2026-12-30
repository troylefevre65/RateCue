#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""How often a second deed, soon after the first, leaves RateCue's made-up device at another format than the track's.

    python3 Scripts/moments/count-the-moments.py <checkout>            every count, such as `.` in the repository's folder
    python3 Scripts/moments/count-the-moments.py <checkout> <name>...  only these
    python3 Scripts/moments/count-the-moments.py names                 the names, with what they are

The sweep (Scripts/virtual-dac.sh) makes its cases from seeds, and hardly ever has two deeds within a second: a skip in
a track's first half second, a skip that Music ignores, a pause as a track begins. Three faults of the switcher were there, and
the sweep found none of them. These counts go through such moments one by one, some 26,000 in all, and must all be 0.

Nothing of the checkout is changed: a small package with copies of RateCue's sources, of its made-up device and of
MomentCounts.swift is built in `.build/count-the-moments` of the checkout. The counts run four at a time, each from a clone of it:
about four minutes with the build. While Music plays they run one at a time and in the background (GENTLE=1 does that always).
Ends with 1 when a count is not 0. The moments that go wrong are printed, and all the words stay in that folder.
Written on Dec 29, 2026 for pull requests 141 and 142.
"""
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

# Name, the test in MomentCounts.swift, what it is. The longest first, so that they end at about the same time.
COUNTS = [
    ('early-skips', 'earlySkips', 'a skip in a track\'s first 0.6 s, by 5 ms (pull request 141)'),
    ('early-pauses', 'earlyPauses', 'a pause or a move in a track\'s first second, by 20 ms (142)'),
    ('pauses-after-skips', 'pausesAfterSkips', 'a skip in the middle of a track, and a pause soon after it (142)'),
    ('moves-back', 'movesBack', 'a move back or a pause in a track\'s last 0.4 s, Switch Ahead on (141)'),
    ('pauses-at-another-stream', 'pausesAtAnotherStream', 'a pause about the moment at which Music goes on to another stream (142)'),
    ('pauses-after-early-skips', 'pausesAfterEarlySkips', 'a skip in a track\'s first 0.4 s, and a pause soon after it (142)'),
    ('two-pauses', 'twoPauses', 'two pauses, one soon after the other, in a track\'s first moments (142)'),
    ('ignored-skips', 'ignoredSkips', 'a skip that Music ignores, Switch Ahead on (141)'),
    ('openings', 'openings', 'RateCue opened in the middle of a track or in a pause: the device is left (142)'),
]
PACKAGE = '''// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "CountTheMoments", platforms: [.macOS(.v15)],
    targets: [
        .target(name: "RateCuePolicy"),
        .target(name: "RateCuePlatform", dependencies: ["RateCuePolicy"]),
        .testTarget(name: "MomentTests", dependencies: ["RateCuePolicy", "RateCuePlatform"])
    ]
)
'''


def plays():
    said = subprocess.run(['/usr/bin/pmset', '-g', 'assertions'], capture_output=True, text=True).stdout
    return bool(os.environ.get('GENTLE')) or 'com.apple.Music.playback' in said


def politely():
    return ['/usr/sbin/taskpolicy', '-b', '/usr/bin/nice', '-n', '20'] if plays() else ['/usr/sbin/taskpolicy', '-c', 'utility']


def lay_out(checkout, package):
    """The package beside what an earlier run built, so that only what has changed is built again."""
    sources = os.path.join(checkout, 'Sources')
    wanted = {'Package.swift': PACKAGE}
    for target in ('RateCuePolicy', 'RateCuePlatform'):
        for folder, _, files in os.walk(os.path.join(sources, target)):
            for name in files:
                path = os.path.join(folder, name)
                wanted[os.path.relpath(path, checkout)] = open(path, encoding='utf-8').read()
    bench = os.path.join(checkout, 'Tests', 'RateCueTests', 'VirtualDAC')
    if not os.path.isdir(bench):
        sys.exit('This checkout has no made-up device: ' + bench)
    for name in os.listdir(bench):
        if name.endswith('.swift') and not name.endswith('Tests.swift'):
            wanted['Tests/MomentTests/' + name] = open(os.path.join(bench, name), encoding='utf-8').read()
    here = os.path.dirname(os.path.abspath(__file__))
    wanted['Tests/MomentTests/MomentCounts.swift'] = open(os.path.join(here, 'MomentCounts.swift'), encoding='utf-8').read()
    for top in ('Sources', 'Tests'):
        for folder, _, files in os.walk(os.path.join(package, top)):
            for name in files:
                path = os.path.join(folder, name)
                if os.path.relpath(path, package) not in wanted:
                    os.remove(path)
    for name, words in wanted.items():
        path = os.path.join(package, name)
        if os.path.exists(path) and open(path, encoding='utf-8').read() == words:
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as out:
            out.write(words)


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ('-h', '--help'):
        sys.exit(__doc__)
    if sys.argv[1] == 'names':
        for name, _, words in COUNTS:
            print(f'{name}: {words}')
        return
    checkout, names = os.path.abspath(sys.argv[1]), sys.argv[2:]
    unknown = set(names) - {name for name, _, _ in COUNTS}
    if unknown:
        sys.exit('No such count: ' + ', '.join(sorted(unknown)))
    chosen = [count for count in COUNTS if not names or count[0] in names]
    root = os.path.join(checkout, '.build', 'count-the-moments')
    package = os.path.join(root, 'package')
    os.makedirs(package, exist_ok=True)
    lay_out(checkout, package)
    began = time.time()
    built = subprocess.run(politely() + ['swift', 'build', '--build-tests', '-j', '2' if plays() else '4'],
                           cwd=package, capture_output=True, text=True)
    if built.returncode:
        lines = [line for line in (built.stdout + built.stderr).split('\n') if 'error:' in line]
        sys.exit('The build failed:\n' + '\n'.join(dict.fromkeys(lines)))
    revision = subprocess.run(['git', '-C', checkout, 'describe', '--always', '--dirty', '--abbrev=7', '--exclude', '*'],
                              capture_output=True, text=True).stdout.strip()
    print(f'{revision}, built in {time.time() - began:.0f} s', flush=True)

    def run(count):
        name, test, _ = count
        clone = os.path.join(root, 'run-' + name)
        shutil.rmtree(clone, ignore_errors=True)
        subprocess.run(['/bin/cp', '-Rc', package, clone], check=True)
        since = time.time()
        try:
            said = subprocess.run(politely() + ['swift', 'test', '--skip-build', '--filter', 'MomentCounts/' + test + r'\('],
                                  cwd=clone, capture_output=True, text=True, timeout=1_500, env={**os.environ, 'COUNT': name}).stdout
        except subprocess.TimeoutExpired:
            said = ''
        finally:
            shutil.rmtree(clone, ignore_errors=True)
        with open(os.path.join(root, name + '.txt'), 'w', encoding='utf-8') as out:
            out.write(said)
        found = re.search(r'COUNTED (\d+) of (\d+)', said)
        rows = [line for line in said.split('\n') if re.match(r'  .*: \[', line)]
        words = f'{found.group(1)} of {int(found.group(2)):,} wrong' if found else 'DID NOT END, see ' + name + '.txt'
        print(f'{name}: {words} ({time.time() - since:.0f} s)', flush=True)
        for row in rows[:6]:
            print('    ' + row.strip()[:220], flush=True)
        if len(rows) > 6:
            print(f'    and {len(rows) - 6} more rows in {name}.txt', flush=True)
        return (int(found.group(1)), int(found.group(2))) if found else None

    with ThreadPoolExecutor(1 if plays() else 4) as pool:
        results = list(pool.map(run, chosen))
    if None in results:
        sys.exit(1)
    wrong, total = (sum(result[i] for result in results) for i in (0, 1))
    print(f'{wrong:,} of {total:,} moments leave the device wrong, in {time.time() - began:.0f} s')
    sys.exit(1 if wrong else 0)


main()
