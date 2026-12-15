#!/usr/bin/env python3
"""Per-phase CPU from one scripts/ho-run.sh output directory: cumulative `ps` CPU time of the app and its WebKit helpers,
interpolated at the phase boundaries the harness logs. Usage: scripts/ho-cpu.py <out-dir>"""
import re, sys, collections

out = sys.argv[1]
phases, own = [], set()
for line in open(f"{out}/log.txt"):
    m = re.search(r"PIDS (.*) epoch=([\d.]+) next=(.*)$", line)
    if m:
        # Only the pids the harness names: other apps start WebKit helpers of their own while a run is going.
        own.update(re.findall(r"=(\d+)", m.group(1)))
        phases.append((float(m.group(2)), m.group(3).strip()))

series = collections.defaultdict(list)
names = {}
for line in open(f"{out}/ps.txt"):
    parts = line.split(None, 3)
    if len(parts) < 4 or parts[1] not in own:
        continue
    minutes, seconds = parts[2].split(":")
    series[parts[1]].append((float(parts[0]), int(minutes) * 60 + float(seconds)))
    name = parts[3].strip().rsplit("/", 1)[-1]
    names.setdefault(parts[1], {"YTPlayer": "app"}.get(name, name.replace("com.apple.WebKit.", "").lower()))

def at(samples, t):
    """Cumulative CPU seconds at time t; a helper that did not exist yet counts as 0."""
    if t <= samples[0][0]:
        return samples[0][1] if t == samples[0][0] else 0.0
    for (t0, c0), (t1, c1) in zip(samples, samples[1:]):
        if t0 <= t <= t1:
            return c0 + (c1 - c0) * (t - t0) / (t1 - t0)
    return samples[-1][1]

for (start, label), (end, _) in zip(phases, phases[1:]):
    cells, total = [], 0.0
    for pid, samples in series.items():
        percent = (at(samples, end) - at(samples, start)) / (end - start) * 100
        total += percent
        cells.append(f"{names[pid]}={percent:.0f}%")
    print(f"{label:<52} {end - start:5.2f}s  {' '.join(sorted(cells))}  sum={total:.0f}%")
