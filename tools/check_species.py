#!/usr/bin/env python3
"""Checks that the game and the server agree on the collection journal's
species (ids, categories and how far out the rare ones live) and on which
pieces are interactive. Run from the repository root."""
import re
import sys

go = open("server/collect.go").read()
gd = open("client/scripts/world/wildlife.gd").read()
server = sorted(re.findall(r'\{"(\w+)", "[^"]+", "(\w+)", (\d+)\}', go))
game = []
for sid, cat, rest in re.findall(r'"id": "(\w+)".*?"cat": "(\w+)"(.*?)"col"', gd):
    m = re.search(r'"min": ([\d.]+)', rest)
    game.append((sid, cat, str(int(float(m.group(1)))) if m else "0"))
game.sort()
ok = True
if server != game:
    ok = False
    print("species differ:")
    print("  only in server:", sorted(set(server) - set(game)))
    print("  only in game:  ", sorted(set(game) - set(server)))

# interactive pieces: the server's useStates keys must be the game's "use" pieces
use = sorted(int(k) for k in re.findall(r"^\s*(\d+): \d+,", open("server/use.go").read(), re.M))
cat = open("client/scripts/world/pieces.gd").read()
start = cat.index("static var CATALOG := [")
entries = [l for l in cat[start:].splitlines() if l.lstrip().startswith('{"name"')]
game_use = [i for i, l in enumerate(entries) if '"use":' in l]
if use != game_use:
    ok = False
    print("interactive pieces differ: server", use, "game", game_use)
print("species and interactive pieces match" if ok else "MISMATCH")
sys.exit(0 if ok else 1)
