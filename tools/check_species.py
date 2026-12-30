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
# (pieces the server keeps an on/off state for; ziplines, guestbooks, portals
# and gardens are "use" pieces too, but work differently: checked below)
game_use = [i for i, l in enumerate(entries) if re.search(r'"use": "(door|light|fire|jukebox)"', l)]
if use != game_use:
    ok = False
    print("interactive pieces differ: server", use, "game", game_use)

# the piece numbers the server knows by name (server/garden.go) must be the
# right pieces in the game's catalog
names = {"kindZipline": "Zipline Post", "kindSapling": "Palm Sapling", "kindSeeds": "Flower Seeds",
         "kindVeggies": "Veggie Patch", "kindGuestbook": "Guestbook", "kindPortal": "Portal",
         "kindSteelDrum": "Steel Drum", "kindUkulele": "Ukulele", "kindBongos": "Bongos"}
consts = dict(re.findall(r"(kind\w+)\s*=\s*(\d+)", open("server/garden.go").read() + open("server/music.go").read()))
for const, name in names.items():
    i = int(consts.get(const, -1))
    if not (0 <= i < len(entries)) or f'"name": "{name}"' not in entries[i]:
        ok = False
        print(f"server's {const} = {i} isn't the game's {name}")
cfg = open("server/config.go").read()
types = int(re.search(r"PieceTypes:\s*(\d+)", cfg).group(1))
if types != len(entries):
    ok = False
    print(f"server allows {types} piece types, the game has {len(entries)}")
text = sorted(int(x) for x in re.search(r"TextPieces:\s*\[\]int\{([\d, ]+)\}", cfg).group(1).split(","))
game_text = sorted(int(x) for x in re.search(r"const TEXT_KINDS := \[([\d, ]+)\]", cat).group(1).split(","))
if text != game_text:
    ok = False
    print("text pieces differ: server", text, "game", game_text)
print("species and pieces match" if ok else "MISMATCH")
sys.exit(0 if ok else 1)
