# Test avatars

IX, from the character model sheet: big head with an I eye and an X eye and
a wavy mouth, shaggy black hair, a black leather moto jacket (notch lapels
with snaps, zips, belt and buckle, cuff zips) over a dark gray tee, loose
blue jeans with back pockets, black and white canvas sneakers. Rigged (18 bones) with all
eleven animations Driftwide looks for: idle (hands in pockets), walk, run,
swim, tread, jump, fly, wave, dance, sit and fish. His face has the sheet's
expressions as shape keys named happy, angry, surprised and blink, which
Driftwide plays for faces (4 / 5 / 6, waving, dancing, blinking): a working
example for anyone adding faces to their own model.

| File | Triangles | Size | Server says |
|------|-----------|------|-------------|
| `IX.glb` | 5,706 | 464 KB | accepted: the everyday version |
| `IX_max.glb` | 11,888 | 667 KB | accepted: just under the default 12,000 limit, 512 px face |
| `IX_over_limit.glb` | 13,085 | 702 KB | rejected ("too many triangles"), to test the refusal |

All three are 2.05 m tall, inside the default height limit.

Rebuild or make other variants (needs Python with numpy and Pillow):

    python3 make_ix.py IX.glb                    # normal
    python3 make_ix.py big.glb --detail 1.66    # more triangles
    python3 make_ix.py big.glb --tex 512         # sharper face texture
    python3 preview.py IX.glb out.png idle:0 walk:0.25:60 sit:1:90   # anim:time:yaw

`preview.py` renders a .glb (skinning, shape keys and all) without a game
engine, handy for checking a model before uploading it.

## Making your own avatar work well

- **Animations:** name them (or include in the name) idle, walk, run, swim,
  tread, jump, fly, wave, dance, sit, fish. Missing ones fall back sensibly
  (no fly: jump; no fish: idle).
- **Swimming and flying:** animate them the way they should look. Models with
  animations are shown exactly as animated (lie flat in the swim yourself);
  only models with no animations at all are tilted by the game.
- **Faces:** shape keys named happy, angry, surprised and blink (or names
  containing joy, smile, mad, surprise, shock, eyes_closed...). Without them
  your face just stays as it is.
- **Fishing:** the rod goes in a bone named like hand_r, RightHand or hand.R;
  without one it floats where the hands would be.
