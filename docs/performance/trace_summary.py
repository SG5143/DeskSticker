"""python3 docs/performance/trace_summary.py trace.log > samples.csv"""
import csv
from collections import Counter
from pathlib import Path
import sys

# 프로세스 실행 전에 누적된 시간을 제거하고 모든 이벤트와 표본을 같은 축에 저장한다
lines = [s.split() for s in Path(sys.argv[1]).read_text().splitlines()
         if s.startswith(("sample ", "event "))]
lines.sort(key=lambda r: float(r[1]))
if not any(r[2] == "done" for r in lines):
    sys.exit("측정이 끝나지 않았습니다")
base = next(float(r[1]) for r in lines if r[2] == "normal")
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow("seconds,phase,event,value,cpu_seconds,rss_bytes,footprint_bytes,frames,active".split(","))
phase = "startup"
phases = ["warmup", "normal", "partial", "limited", "recovery"]
samples = {p: [] for p in phases}
counts = {p: Counter() for p in phases}
clearing = False
for kind, ts, name, *values in lines:
    t = float(ts) - base
    if kind == "event":
        if name == "done":
            break
        if name in phases:
            phase = name
        if name in ("clear_start", "clear_end"):
            clearing = name == "clear_start"
        if clearing and name == "release":
            name = "explicit_release"
        if phase in counts:
            counts[phase][name] += 1
        writer.writerow([f"{t:.6f}", phase, name, *values, "", "", "", "", ""])
    else:
        assert name == phase
        writer.writerow([f"{t:.6f}", phase, "sample", "", *values])
        samples[phase].append((t, *map(float, values)))


def cpu(a, b):
    return (b[1] - a[1]) * 100 / (b[0] - a[0])


for phase, rows in samples.items():
    a, b = rows[0], rows[-1]
    # 비교 구간의 양쪽 표본이 모두 같은 단계에 속할 때만 사용
    peaks = []
    i = 0
    for end in rows:
        while end[0] - rows[i+1][0] >= 10:
            i += 1
        if end[0] - rows[i][0] >= 10:
            peaks.append((cpu(rows[i], end), rows[i][0], end[0]))
    print(phase, len(rows), "duration", round(b[0]-a[0], 3),
          "CPU", round(cpu(a,b), 3), "peak10s", max(peaks, default=None),
          "RSS/footprint MiB (first, max, last)",
          *[[round(x / 1048576, 2) for x in (a[k], max(r[k] for r in rows), b[k])]
            for k in (2, 3)], "fps", round((b[4]-a[4]) / (b[0]-a[0]) / 4, 3),
          "min_active", min(r[5] for r in rows), dict(counts[phase]), file=sys.stderr)
