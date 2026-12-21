"""Line-by-line port of client/scripts/core/{hnoise,landmarks}.gd, compared
against the Go server's output (go test -run TestPrintLandmarks -v).
GDScript ints are 64-bit; every product here stays below 2**63, so Python's
big ints give identical results."""
import subprocess, sys
M = 0xFFFFFFFF
def mix32(h):
    h ^= h >> 16; h = (h * 0x7feb352d) & M
    h ^= h >> 15; h = (h * 0x5bd1e995) & M
    h ^= h >> 16; return h
def hash32(x, y, seed):
    h = seed & M
    h = mix32(h ^ (x & M)); h = mix32(h ^ (y & M) ^ 0x9e3779b9); return h
SYL = ["ka","lo","ma","nu","pe","ri","sa","ta","va","wi","ho","le","mo","na","ke","lu"]
TYPES = ["Monolith","Stone Circle","Great Banyan","Sunken Shrine"]
def lm(rx, ry, seed):
    assert max(abs(rx), abs(ry)) * 2**32 < 2**63
    if hash32(rx, ry, seed ^ 0x51ED27) % 100 >= 45: return None
    h1 = hash32(rx, ry, (seed + 1) & M)
    cx = rx*8 + h1 % 8; cy = ry*8 + (h1 >> 8) % 8
    lx = 4 + (h1 >> 16) % 24; lz = 4 + (h1 >> 24) % 24
    t = hash32(rx, ry, (seed + 2) & M) % 4
    hn = hash32(rx, ry, (seed + 3) & M)
    s = "".join(SYL[(hn >> (4*i+1)) & 15] for i in range(2 + hn % 2))
    return cx, cy, lx, lz, t, s[0].upper() + s[1:] + " " + TYPES[t]
out = subprocess.run(["go","test","-run","TestPrintLandmarks","-v","."], cwd=sys.argv[1], capture_output=True, text=True).stdout
n = bad = 0
for line in out.splitlines():
    p = line.split(" ")
    if p[0] == "LM":
        seed, rx, ry = int(p[1]), int(p[2]), int(p[3]); r = lm(rx, ry, seed)
        exp = "false 0 0 0 0 0 " if r is None else "true %d %d %d %d %d %s" % r
        got = " ".join(p[4:])
        n += 1
        if got.strip() != exp.strip(): bad += 1; print("MISMATCH", line, "| py:", exp)
    elif p[0] == "H":
        n += 1
        if hash32(-5, 123456789, int(p[1])) != int(p[2]): bad += 1; print("HASH MISMATCH", line)
print(f"{n} checks, {bad} mismatches")
sys.exit(1 if bad or n == 0 else 0)
