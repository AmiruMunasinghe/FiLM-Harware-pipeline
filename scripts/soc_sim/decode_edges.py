"""Decode UART characters from UEDGE lines in an xsim log.

Usage: python decode_edges.py <xsim_log> [bit_ns]
Without bit_ns, tries to auto-detect the bit time from the shortest
gap between edges (a lone 1-bit-wide pulse), then decodes 8N1 LSB-first.
"""
import re
import sys

log = sys.argv[1]
edges = []  # (time_ns, value)
pat = re.compile(r"UEDGE (\S) t=(\d+) (\w+)")
scale = {"fs": 1e-6, "ps": 1e-3, "ns": 1.0, "us": 1e3, "ms": 1e6}
with open(log, errors="replace") as f:
    for line in f:
        m = pat.search(line)
        if m:
            val = 1 if m.group(1) == "1" else 0
            t = float(m.group(2)) * scale.get(m.group(3), 1e-3)
            edges.append((t, val))

if not edges:
    print("no edges found")
    sys.exit(0)

print(f"{len(edges)} edges, t = {edges[0][0]:.0f} .. {edges[-1][0]:.0f} ns")

gaps = sorted(edges[i + 1][0] - edges[i][0] for i in range(len(edges) - 1))
if len(sys.argv) > 2:
    bit = float(sys.argv[2])
else:
    # shortest gap >= 1000 ns is one bit period (ignore glitches)
    bit = next((g for g in gaps if g >= 1000), 8640)
print(f"using bit time {bit:.0f} ns  ({1e9 / bit / 1:.0f} baud x1)")

# Reconstruct level as a function of time, decode 8N1 frames.
out = []
i = 0
n = len(edges)


def level_at(t):
    # level after the last edge with time <= t; before first edge: idle high
    lo, hi = 0, n - 1
    if t < edges[0][0]:
        return 1
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if edges[mid][0] <= t:
            lo = mid
        else:
            hi = mid - 1
    return edges[lo][1]


k = 0
while k < n:
    t0, v0 = edges[k]
    if v0 == 0:  # falling edge -> candidate start bit
        val = 0
        for b in range(8):
            ts = t0 + bit * (1.5 + b)
            if level_at(ts):
                val |= 1 << b
        stop_ok = level_at(t0 + bit * 9.5) == 1
        if stop_ok:
            out.append(val)
            # skip edges inside this frame
            k += 1
            while k < n and edges[k][0] < t0 + bit * 9.5:
                k += 1
            continue
    k += 1

txt = "".join(chr(v) if 32 <= v <= 126 else ("\n" if v == 10 else f"<{v:02x}>") for v in out)
print("decoded:")
print(txt)
