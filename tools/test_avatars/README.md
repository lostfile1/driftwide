# Test avatars

IX, from the character model sheet: big head with an I eye and an X eye and
a wavy mouth, shaggy black hair, a black leather moto jacket (notch lapels
with snaps, zips, belt and buckle, cuff zips) over a dark gray tee, loose
blue jeans with back pockets, black and white canvas sneakers. Rigged (18 bones) with all
ten animations Driftwide looks for: idle (hands in pockets), walk, run, swim,
tread, jump, fly, wave, dance, sit.

| File | Triangles | Size | Server says |
|------|-----------|------|-------------|
| `IX.glb` | 5,528 | 415 KB | accepted: the everyday version |
| `IX_max.glb` | 11,971 | 632 KB | accepted: just under the default 12,000 limit, 512 px face |
| `IX_over_limit.glb` | 13,063 | 659 KB | rejected ("too many triangles"), to test the refusal |

All three are 2.05 m tall, inside the default height limit.

Rebuild or make other variants (needs Python with numpy and Pillow):

    python3 make_ix.py IX.glb                    # normal
    python3 make_ix.py big.glb --detail 1.7     # more triangles
    python3 make_ix.py big.glb --tex 512         # sharper face texture
    python3 preview.py IX.glb out.png idle:0 walk:0.25:60 sit:1:90   # anim:time:yaw

`preview.py` renders a .glb (skinning and all) without a game engine, handy
for checking a model before uploading it.
