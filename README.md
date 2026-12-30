# Driftwide

**The only limit is you. And your hard drive.**

An endless tropical world of wide lands, winding rivers, lakes and coastlines, for exploring, building and hanging out with friends. It has a PS2 / mid-2000s look, runs on a Godot 4 client and a Go server, and has no central authority.

> **AI-assisted project.** Driftwide's ideas, design, direction, playtesting and feedback come from its human creator. Most of the code and this README were written by Claude, Anthropic's AI assistant, working from that direction. The server has an automated test suite that runs on every push. Even so, read and test it as you would any code you didn't write yourself, especially before running a public server.

```
driftwide/
  server/             Go server (standard library only) + cmd/dwbot test client
  client/             Godot 4.3+ project (open client/project.godot)
  tools/              check_hash.py: proves client and server compute identical worlds
                      check_species.py: game and server agree on critters and usable pieces
                      soak.sh: bots fly outward for a while to test far travel and memory
  .github/workflows/  tests the server on every push; builds server downloads for releases
```

**Ready-made server downloads** for Windows, macOS and Linux are attached to each [release](../../releases), so you don't need Go installed just to host. Unzip one, run `driftwide-server`, and it creates its settings files next to itself.

## Quick start

**Server** (Go 1.22+):

```bash
cd server
go build -o driftwide-server .
./driftwide-server                  # writes server.json and permissions.json with defaults on first run
```

**Just want to play?** Open the game and click **Play locally**. You get your own private island on this computer, no setup needed.
- The game starts its own server in the background and stops it when you quit.
- The world is saved in your Driftwide user folder under `local_server/`, and you're its admin.
- **Where it gets the server program from:** a `driftwide-server` file next to the game, or `server/` when you play from the editor. If neither is there and Go is installed, the game builds it once by itself, which takes about a minute.
- The local island only accepts connections from your own computer. To play with friends, run the server program as described below and share an invite code.

**Client:** open `client/project.godot` in Godot 4.3 or newer (4.4+ recommended) and press Play. Enter `127.0.0.1:7777`, pick a name, and optionally pick a `.glb` avatar. Then click **Set Sail**. To test multiplayer on one machine, run a second copy (Debug → Run Multiple Instances), or run `go run ./cmd/dwbot -name Bot1` from `server/`.

### Server settings files

A server keeps its settings in two files next to it. Both are created with defaults on first start.

**`server.json`**: how the server runs, in sections.

| Section | What's in it |
|---|---|
| `server` | name, message of the day, address, `public_address`, local network discovery, `max_players` |
| `world` | seed, storage limits, world radius, day length, `generation` (new worlds only) |
| `players` | flight, plot radio, per-player plot/piece/Spot caps, chat radius |
| `building` | build and terrain-editing reach, brush size, dig and raise limits, pieces per chunk |
| `avatars` | custom avatar file size, triangle count and size limits |
| `backups` | how often, how many to keep, which folder |
| `permissions_file` | which file holds permissions (default `permissions.json`) |
| `advanced` | data folder, encryption files, anti-spam tuning, view distance; rarely needs changing |

**`permissions.json`**: who can do what.
- `admins` and `first_player_admin`
- `mode` (`open` or `allowlist`) and `allowlist`
- `default_role`
- `roles`, each with its chat tag, colour and permissions (see Roles and permissions below)

Anything you leave out keeps its default. A server.json from an older version (one long flat list) is converted automatically on start-up: admins, roles and prefixes move to `permissions.json`, and the original is kept as `server.json.old`. `server.example.json` and `permissions.example.json` show the defaults.

### Inviting friends and finding servers

- **Invite codes.** In game, press Esc and then **Copy invite code**, or type `/invite`. The server also prints its codes when it starts. A code looks like `driftwide://203.0.113.5:7777/5aa25845…?n=Coral+Bay`. Friends paste it into the address box on the title screen.
  - The code holds the server's certificate fingerprint, so the game checks that it's really your server before signing in, even on the first connection.
  - A new code also replaces an old saved certificate, so after a server is reset, handing out a new code fixes the "identity changed" warning safely.
- **Your servers.** Every server you join is saved in a list on the title screen, newest first, with **Join** and remove (**x**) buttons.
- **On your network.** Servers on the same home network show up by themselves on the title screen with their player counts. The game asks over UDP on port 7777, and servers answer only to local-network addresses. Turn this off with `"lan_discovery": false` in the `server` section.
- **Playing over the internet.** Set `"public_address"` (in the `server` section of `server.json`) to your public IP or domain (for example `"isle.example.org"` or `"203.0.113.5:7777"`), so invite codes carry that address instead of your local network one. Forward TCP port 7777 on your router. UDP 7777 is only needed for local network discovery.

### Updating

When you update Driftwide, **keep your server's `data` folder, `server.json` and `permissions.json`**. Copy them into the new version, or unzip the update over your existing folder. The `data` folder is your world: accounts, builds, terrain edits, plots and the server's certificate. Starting a server from a fresh copy without it creates a brand-new world and certificate. For servers on your own computer (`127.0.0.1` / `localhost`), the game accepts the new certificate automatically. For remote servers it warns you that the server's identity changed. A fresh invite code from the owner fixes that safely.

### Backups

The server backs up its world automatically every `backup_interval_min` minutes (default 60, 0 turns it off). Backups are `.tar.gz` archives in `backup_dir` (default `backups/`, outside the world's storage limit), and it keeps the newest `backup_keep` (default 6). Admins can run `/backup` any time. Backups take a consistent snapshot almost instantly, then archive it in the background, so play isn't interrupted. To restore one, stop the server and unpack the archive into an empty `data` folder.

## Map size: limited only by storage

- Terrain is generated on every client from the server's seed, so it costs the server no storage.
- The server stores only what players change. Each chunk (32 × 32 m) becomes part of the world the first time someone sails near it. On top of that, there's a small file for any chunk with buildings or terrain edits.
- **Charted land costs almost nothing:**
  - It's stored as one bit per chunk, in tiles of 256 × 256 chunks (about 8 km across), packed into compressed group files of 16 × 16 tiles (about 131 km across).
  - Ordinary contiguous exploration compresses to a tiny fraction of a bit per chunk: in testing, 4 million charted chunks took 5 KB.
  - Even the worst case, chunks scattered at random, never costs more than 2 bytes a chunk, because sparse tiles are stored as short lists of positions. So **1 GB always holds at least 537 million chunks (about 550,000 km²)**, and usually vastly more. In practice, buildings fill a disk long before charted land does.
- **Memory doesn't grow with the world:**
  - Only the groups players are in are kept in memory, and the next group is read in the background before anyone reaches it.
  - Groups nobody has used for a minute are dropped once the cache passes 64 MB (`advanced.charted_cache_mb`).
  - Start-up is instant whatever the world's size.
  - Compared with the previous format on a 4-million-chunk world: memory went from 151 MB to 0.13 MB, start-up from about a second to under a millisecond, chunk lookups are about 7 times faster, and minimap requests about 4 times faster.
- **Older worlds convert on their first start.** The old `world/explored.bin` (8 bytes per chunk, all of it held in memory) is converted and kept as `explored.bin.old`. Delete that file once you're happy, to free its space.
- When storage runs out, the world stops growing. Places already charted stay.
- `max_storage_mb: 0` means "use the whole disk except `min_free_mb`". You can also set a megabyte cap or a `max_radius_chunks` limit.
- The coordinate space spans about **±34 million km**, roughly 1,100 times wider than Minecraft's world border.
- **Health line in the log:** every 10 minutes (`advanced.stats_log_sec`, 0 turns it off) the server logs players online, charted chunks, cached groups, memory and disk use, so you can see at a glance that nothing is creeping up.
- **Testing far travel:** admins can jump anywhere with `/goto x z` (metres), `/goto x y z` or `/goto chunk cx cy`, for example `/goto 30000000 0` to visit the 30,000 km mark. To test a server under load, `tools/soak.sh 16 10` starts a throwaway server and sends 16 bots flying outward in a star for 10 minutes, printing memory and storage as they go. In testing, 16 bots charted 321,000 chunks in 6 minutes with the server's memory flat at 6–11 MB and 0.05 MB of disk used.

## The land

- **The world is mostly land:** about 65–85% depending on the seed.
- **Winding rivers** with sandy banks and palm-lined valleys. Big rivers branch into smaller creeks, and valleys widen through hills, so rivers never cut sheer slots.
- **Lakes** in the lowlands.
- **Rolling jungle hills** and the occasional mountain.
- **Seas and island-dotted coasts** appear now and then, rather than everywhere.

Rivers and lakes are carved down to sea level, so all water shares one surface you can swim in. Rivers follow the contour lines of warped noise, so they always connect and never stop abruptly. Every calculation still uses whole-number grid positions, so there are no Far Lands.

All players on a server must run the same client version, because terrain is generated on each player's machine.

### World generation settings

`"generation"`, in the `world` section of `server.json`, chooses what kind of world a **new** server makes:

```json
"generation": {
  "terrain": "flat",
  "hills": 1.0,
  "flat_height": 3,
  "rivers": true,
  "plants": 0,
  "landmarks": true
}
```

- `terrain`: `normal`, `flat`, `islands` or `mountains` (described below).
- `hills`: land height, from 0.2 (gentle) to 3 (dramatic).
- `flat_height`: ground height in metres on flat worlds.
- `rivers`: rivers and lakes on or off.
- `plants`: 0 for none (rocks go too), 1 for normal, up to 3 for jungle.
- `landmarks`: discoverable landmarks and their raised islands.

The example above is a flat world with no plants.

- **normal:** big continents with rivers, lakes and some mountains, about three-quarters land.
- **islands:** mostly sea, with an archipelago of about a third land.
- **mountains:** peaks up to about 170 m.
- **flat:** perfectly level ground at `flat_height`, ideal for building servers. Turn plants to 0 for an empty canvas.

The settings are saved with the world (in `data/meta.json`) when it's first created, and they can't change afterwards, because everyone's game builds the terrain from them. Changing them would leave existing builds floating or buried. To try new settings, start the server with a fresh data folder (or a different `"data_dir"` under `advanced`). Worlds made before these settings existed stay "normal". Players' games get the settings automatically when they join. The terrain editor still works the same on every kind of world.

### Performance

- **Chunks are generated on worker threads** (up to 6, one fewer than your CPU cores). The main thread only turns finished data into meshes, within a 4 ms budget per frame, so new land streams in without stutter.
- **Smooth noise layers are computed once per chunk:** continents, hills, rivers, lakes and moisture are evaluated on a coarse 8 m grid and interpolated. Only the fine detail is computed per point. That's about 4.7× less noise work per chunk and visually identical: median difference 2 mm, 95% within 2 cm, and no point flipped between land and water in a 4,000-point check. The coarse grid is global, so chunk edges still match exactly.
- **No wasted plant calculations:** plants skip the height calculation entirely when no plant could spawn at that spot.
- **Unedited land skips all terrain-edit lookups,** and sculpting rebuilds a chunk from cached data without recomputing any noise.
- **All chunks share one water mesh.**

## Swim at your own risk: Uncharted Waters

There is no invisible wall. Past the charted world (storage full, radius limit, or the coordinate edge) lies **Uncharted Waters**: a dark, stormy abyss of open sea in thick fog.

- You can swim out as far as you like.
- Nothing out there is saved, and you can't build there.
- Your stamina drains: about 75 seconds, faster if you sprint.
- If it hits zero, the current pulls you under and you wash up at your last charted spot. Logging out there does the same.

## Why there are no Far Lands

Minecraft's Far Lands came from noise evaluated at huge floating-point coordinates. Driftwide avoids every source of that:

1. **Noise uses integer lattices.** Each sample is split into an exact 64-bit integer metre plus a fraction in [0, 1). Lattice cells are found with integer maths, so terrain at chunk 1,000,000,000 is exactly as detailed as at spawn (`client/scripts/core/hnoise.gd`).
2. **Floating origin.** Chunk coordinates are integers. The 3D scene is re-centred on the player every 256 m, so floats never hold large numbers. Physics, rendering and vertex precision stay the same everywhere (`client/scripts/world/world.gd`).
3. **Positions on the wire are (integer chunk, small local offset)**, never raw world floats.
4. **Integer hashing that both sides compute identically.** The hash uses only 32-bit unsigned maths, so Go and GDScript produce the same values bit for bit. `tools/check_hash.py` verifies this at normal and extreme coordinates.

## No central authority

- **Your identity is a key pair on your own machine** (`user://identity_key.pem`), not an account. Every server knows you by your public key's fingerprint, shown on the title screen. **Back it up:** losing it means losing your name, home and builds on every server.
  - **Save my key...** on the title screen saves a copy wherever you like (a USB stick, say). Keep it private: anyone with that file can play as you.
  - **Use a saved key...** loads one, to move to a new computer or play as yourself on a second one. The key it replaces is kept as `identity_key.backup-<time>.pem` in your Driftwide user folder, just in case.
- **Login** works like this:
  1. The server sends a random nonce.
  2. The client solves a hashcash **proof of work**, SHA-256 bound to the nonce and your key.
  3. The client signs it with the key (RSA-2048, PKCS#1 v1.5). The signature also covers the server's own certificate.
  4. The server checks both.
- **Logins can't be relayed.** Because each signature names the server it's for, a malicious server can't pass your login on to another server and get in as you there. Servers from before this change still work with new games, but new servers turn away games from before it, with a message asking the player to update.
- Difficulty rises automatically when many clients connect at once, so bot floods get expensive.
- **Spawn point:** admins stand where new players should arrive and type `/setspawn`. It's saved with the world. New players start there, and `/spawn` takes anyone there. `/setspawn reset` returns it to the spawn island at the centre of the world.
- **Player limit:** `max_players` in the `server` section (default 64). Admins can change it live with `/maxplayers <n>`, which also saves it to `server.json`. Lowering it never kicks anyone; it just stops new joins until there's room. The player list (Tab) and `/who` show how full the server is, for example "3/64 online".
- **Time and weather:** anyone can type `/time` or `/weather` to check them. Admins can change them for everyone; the server saves the changes and announces them in chat.
  - `/time set <when>` sets the time of day. Use a time like `14:30` or `2pm`, or a word: `morning`, `noon`, `sunset`, `night` or `midnight`. `/time noon` works too.
  - The clock only ever moves forward, so setting an earlier hour jumps to that hour tomorrow. Everyone's sky glides to the new time over a few seconds.
  - `/time freeze` stops the clock (an endless sunset, say), and `/time unfreeze` lets it run again from the same moment.
  - `/weather clear` stops rain, `/weather rain` makes it rain, and `/weather auto` goes back to rain now and then. Rain fades in and out over about 20 seconds.
  - These use the `time` and `weather` permissions, which only admins have by default. Add them to a role in `permissions.json` to share them, for example with moderators.
  - A plot's own time-of-day setting still applies while you're standing in it.
- **Each server governs itself.** It can run open or allowlist mode. Admins are listed by fingerprint in `permissions.json` and can use `/kick`, `/ban`, `/unban` and `/announce`.
- **Staff log:** every staff action (kicks, bans, mutes, role changes, announcements, spawn and time changes, backups, `/goto`, rollbacks, and changes to other people's plots or Spots) is written to `data/admin.log`, one line each with who, what and when. `/log` (or `/log 50`) shows the latest in game.
- **Griefing cleanup:** the server keeps a history of every build, removal, repaint and terrain edit for 30 days (`advanced.history_days`), in daily files under `data/history`.
  - `/inspect` (or `/inspect 4` for a 4-chunk radius) shows who built what around you and who changed things in the last week, with the latest changes listed.
  - `/rollback <name> <time>` undoes everything one player did in that time, anywhere in the world: `/rollback Kai#3fa91c 2h`, or `30m`, `3d`. Add a radius in chunks to only undo what's around you (`/rollback Kai 1d 4`). Their pieces go, what they removed comes back, repaints and terrain edits are reversed.
  - Anything someone else changed afterwards is left alone, so a rollback never wipes out a friend's repair. You also can't roll back someone who outranks you.
  - Moderators have `inspect`, `rollback` and `audit` (the staff log) by default.
- **Names are `nickname#tag`.** The tag is the first 6 characters of your key's fingerprint, so you always look like, for example, `Kai#3fa91c`.
  - Nicknames don't have to be unique, and you can change yours any time with `/name`.
  - Nobody can copy someone else's tag, because `#` isn't allowed in nicknames.
  - Commands accept `Kai`, `Kai#3fa91c` or just `#3fa91c`. If two people share a nickname, the server asks you to add the tag.
- Pieces you build are tagged with your key, so only you (or that server's admins) can remove them.
- **Everything is encrypted (TLS).** Each server creates its own certificate on first run, so no certificate authority is needed. Your game pins that certificate the first time you join, like SSH does. If it ever changes, the game refuses to connect and explains why. **Forget server** re-trusts it, which is for when the owner genuinely replaced it. Owners can also use a real certificate via `tls_cert_file` / `tls_key_file`.

**Becoming admin:** the first player to join a server that has no admins becomes its admin automatically. It's saved to `"admins"` in `permissions.json` and only ever happens once per world. So start your server and join straight away, before sharing its address. To add more admins, or if you'd rather not rely on this (`"first_player_admin": false`), click **Copy my key fingerprint** on the title screen, paste it into `"admins"`, and restart the server.

### Roles and permissions

Every player has a role, and each role is a list of things it's allowed to do. Out of the box:

| Role | Can |
|---|---|
| `visitor` | chat, change nickname, use a custom avatar, travel (/spot go, /home, /spawn, /tp) |
| `member` (default for new players) | everything a visitor can, plus shout, fly, build, edit terrain, claim plots, share Spots |
| `moderator` | everything a member can, plus /kick, /mute, /announce, /log, /inspect, /rollback, build and manage plots anywhere, remove anyone's Spots |
| `admin` | everything. Anyone listed in `"admins"` is always an admin. |

In game:
- `/role <name> <role>` sets someone's role, even when they're offline. Admins have this by default.
- `/roles` lists every role and what it allows. `/perms` shows what your own role allows.
- `/mute <name>` and `/unmute <name>`. `/help` lists only the powers you have.

Safety rules:
- You can't change your own role.
- You can't give a role with powers you don't have yourself.
- Moderation powers (kick, mute, ban, role changes) never work on admins from `permissions.json`, or on someone who holds the same power, unless you're an admin.
- Admin roles given in game answer only to the admins listed in `permissions.json`.

**Editing roles:** roles live in `permissions.json`. Edit it and restart the server. Each role has its chat tag, the tag's colour and its permissions together, so renaming a role takes its tag with it:

```json
"roles": {
  "visitor":   {"tag": "Visitor", "color": "#b8b8b8", "permissions": ["chat", "nick", "avatar", "travel"]},
  "member":    {"tag": "", "permissions": ["@visitor", "shout", "fly", "build", "terrain", "claim", "spot"]},
  "builder":   {"tag": "Builder", "color": "#ffb060", "permissions": ["@member", "no_limits"]},
  "staff":     {"tag": "Staff", "color": "#5cc8ff", "permissions": ["@member", "kick", "mute", "announce"], "old_names": ["moderator"]},
  "admin":     {"tag": "Admin", "color": "#ff6a5c", "permissions": ["*"]}
}
```

- **Permissions:** an entry like `"@member"` includes another role's permissions, and `"*"` means everything. The names are `chat shout nick avatar travel fly build terrain claim spot kick mute ban announce build_anywhere manage_spots no_limits setspawn maxplayers backup roles time weather critters goto audit inspect rollback`.
- **`"default_role"`** chooses what new players get. For example, `"visitor"` makes a look-but-don't-touch server where you promote builders by hand.
- **Chat tags:** everyone's role shows in front of their name in chat, the Tab player list and `/who`, for example `[Admin] Kai#1a2b3c: welcome!`.
  - Leave `"tag"` out to show the role's own name, or set it to `""` to show none (like `member` above).
  - Tags are capped at 12 characters, and the brackets are added for you.
  - Role changes in game update someone's tag straight away.
- **Renaming a role:**
  - Change its name and its tag and restart. Players who had it keep it under the new name, as long as you list the old name in `"old_names"`, like `staff` above.
  - The server moves them over at start-up and logs how many.
  - If players have a role that no longer exists and isn't anyone's old name, the log warns you, and they're treated as the default role until you fix it.
- **Older permissions files** (a plain list per role, plus a separate `role_prefixes` table) still load. They're rewritten in this layout, with the original kept as `permissions.json.old`.

Roles are stored with each player's account in `data/accounts.json`, so they survive restarts. Flying is switched off in the game for roles without `fly`, and the server caps those players at about sprinting speed (13 m/s), so nobody can fly-travel across the map. Hovering in place can't be detected yet because the server doesn't calculate terrain height. Everything else is enforced by the server.

## The PS2 look

- 3D renders at 240 lines and is scaled up with nearest filtering.
- **Vertex snapping** (the wobble), **affine texture warping**, per-vertex lighting and per-vertex fog.
- 15-bit colour with **ordered dithering**, a soft era-typical bloom, and a gentle vignette.
- Low-poly vertex-painted islands with palms, banana plants, jungle trees, bamboo, hibiscus, ferns, monstera and flowers. Lagoon water has vertex waves.
- Custom avatars get re-skinned with the same shader, and their textures are shrunk to 128 px.

## Day, night, weather and sound

- **A shared clock:** the server keeps the world time, so everyone on a server sees the same sunrise, golden hour and starry night. One day lasts 40 real minutes by default (set by `day_length_min` in the `world` section of `server.json`). Tiki torches and landmark glows come into their own after dark.
- **Tropical rain showers** roll in about 22% of the time in 15-minute windows. The weather is decided by the seed and the clock, so everyone gets the same rain with no extra network traffic.
- **Ambient sound is generated in code**, at a lo-fi 22 kHz:
  - ocean swell and surf near the coast
  - wind that picks up on peaks and in storms
  - rain
  - bird chirps by day and crickets at night
  - a muffled underwater mix when your camera dips below the waves
  - a steel-drum chime when you discover a landmark
  There are no audio files to license.

## Social and exploration

- **Chat:** typing talks to people within 48 m. Also `/shout`, `/w name`, `/me`, and speech bubbles over heads.
- **Getting around:** `/sethome` and `/home`, `/spawn`, and `/tp name` + `/accept` to visit friends across a huge world.
- **Emotes:** `1` wave, `2` dance, `3` sit.
- **Press F to use things:** sit on benches, chairs, hammocks and beds (move to get up); open and close doors; switch lamps and fires off and on; play the jukebox. Everyone nearby sees doors swing and lamps change, and hears the same tune.
- **Landmarks:** monoliths, stone circles, great banyans and sunken shrines appear in about 45% of 8 × 8-chunk regions. They glow, and the server verifies you're actually standing at one. The first discoverer's name goes into everyone's journal (`J`).
- **Faces:** press **4** for happy, **5** angry, **6** surprised (a few seconds; the same key again stops). Waving and dancing look happy by themselves, and everyone blinks. Other players see your face.
  - The default islander has these built in.
  - Custom avatars use shape keys (blend shapes) named `happy`, `angry`, `surprised` and `blink`, or names containing `joy`, `smile`, `mad`, `surprise`, `shock` or `eyes_closed`. Most avatar tools (Blender, VRoid, Ready Player Me) export shape keys. Models without them keep their face. The IX test avatar in `tools/test_avatars` is a working example.
- **Postcards:** in photo mode (F2), take a picture, then press **P**. Type who it's for and a note on the back, and send it. It arrives even if they're offline: they get a notice, and their postcards are under **Esc → Postcards** (the tab shows how many are new).
  - Pictures are made small (360 px JPEGs) and kept on the server in your album: 30 per player by default (`players.max_photos`, 0 turns photos off). `/photos` shows how full it is, and `/photos delete 5` removes your 5 oldest.
  - **Photo Frames** (a new piece under Signs) show one of your photos: build one, look at it and press **F** to choose. Anyone who can build on the plot can change it, and everyone sees it.
- **Fishing:** stand at the water's edge (on land or a dock), look out over the water and press **F** to cast. When the bobber ducks under, press **F** again quickly to reel it in.
  - Catches are the collection journal's fish, the far-out ones only far out, and new ones go into your journal. Moving, jumping or swimming packs up.
  - You hold each catch up for a moment before letting it go, and the journal counts how many of each fish you've caught (Clownfish ×3).
  - Everyone sees your rod, line and bobber. The rod goes in your right hand: for custom avatars, a bone named like `hand_r`, `RightHand` or `hand.R`, or where the hands would be without one. A `fish` animation plays if the model has one, or its idle.
- **Plot hearts and the showcase:** stand on a plot you like and type `/heart`. You can't heart your own, and each person gives a build one heart (`/heart` again takes it back). A named plot counts as one build across all its chunks. `/showcase` lists the most-loved builds and `/showcase go 2` takes you to one. The owner gets a note when someone hearts their plot.
- **Pets:** `/pet parrot` brings a critter from your collection journal along. Birds flutter beside your head and perch on your shoulder when you stand still. A hermit crab or sea turtle waddles along behind you. Any bird, the hermit crab or the sea turtle can be a pet, once you've found one. `/pet` lists yours, and `/pet off` leaves it at home. Everyone sees your pet.
- **Voice chat:** hold **Y** to talk, and players within 40 m hear you, quieter the further away they are. Your microphone only runs while you hold the key, and a sign shows over the head of whoever's talking.
  - It's compressed to phone-call quality: about 6 KB a second while someone talks. The server passes it to nearby players and keeps nothing.
  - Muted players and anyone without the `chat` permission can't use it. Server owners can turn it off with `players.voice`, and players can set its volume, or turn it off, in Settings.
- **Events:** `/event 30 Beach party` posts an event at the place you're standing, starting in 30 minutes. You can also write `90m`, `2h`, `1d` or `now`, up to a week ahead. Everyone online sees a countdown to the next one under the server name, and the server announces it ten minutes before and again when it starts. `/event list` shows what's coming up, `/event go 3` takes you there, and `/event cancel 3` cancels one of yours. Events disappear two hours after they start. Posting one needs the `spot` permission. Each player can have two coming up at once (`players.max_events`), and staff with `manage_spots` can cancel anyone's.
- **Night life:** after dusk, fireflies drift over the land around you, a metre or two above the ground. They stay off the sea and the mountaintops, hide from the rain and fade out at dawn. Swimming at night stirs up blue-green sparkles in the water, for every swimmer. It's all in the game, with nothing sent to the server.
- **Custom avatar swimming and flying:** models with animations are shown exactly as animated, so lie flat in your swim animation. Only models with no animations at all are tipped over by the game.
- **Hidden landmarks made by players:** stand on your own plot and type `/landmark make Old Lighthouse`.
  - There's no glow, no marker and nothing on the map. The server notices when someone walks within a few metres of it, and it goes into their journal with its name and who made it.
  - From then on, `/landmark go Old Lighthouse` (or just `/landmark go old`) takes them back.
  - Until a landmark is found, nothing about it is sent to anyone's game, not even its name, so it can't be found by digging through game files or guessing names.
  - Anyone who can make Spots can make 3 (`players.max_landmarks` in `server.json`; 0 turns them off). `/landmark list` shows yours and the ones you've found, and `/landmark remove <name>` deletes one of yours. Staff with `manage_spots` can see every landmark with `/landmark all` and remove any of them (logged).
- **Collection journal (`J`):** 25 birds, fish, shells and flowers live around the world: shells and crabs on the wet sand, fish in the shallows, flowers inland, birds wheeling overhead. Look at one and press **F** to note it down.
  - Everybody finds the same critter in the same place, because where they live comes from the world seed.
  - A couple only come out after dark.
  - **The rarest ones only live far from the middle of the world:** past 3 km, past 30 km, and one past 300 km. They shimmer a little so you can spot them. Finding a 30 km one, or filling the journal, is announced to the server.
  - Your journal is kept per server with your account. The server checks you were really there, and really that far out.
  - **Server owners can turn critters off:** set `"critters": false` in the `world` section of `server.json`, or type `/critters off` in game (admins only by default; it's the `critters` permission). Unlike the generation settings, this can be changed any time, and `/critters on` brings them back. Players' journals are kept either way.
- **Building:** see the Building section below.

## Building

Press **B** for build mode and **G** for the catalog.

- **64 pieces in 7 categories:**
  - Structure: floors, walls, windows, door frames and doors that open, arches, pillars, beams, fences, railings, stairs, ramps, ladders
  - Roofs: slope, steep, peak, flat, thatch hut, thatch slope
  - Docks & beach: dock planks and posts, rope bridges, umbrellas, surfboards, hammocks, fire pits, campfires (fires flicker and crackle), zipline posts
  - Lights: tiki torches, lantern posts, hanging lanterns (lamps come on by themselves at dusk)
  - Furniture: benches, chairs, tables, beds, shelves, rugs, counters, crates, barrels, potted plants, a jukebox with five tunes, a guestbook, a steel drum, a ukulele and bongos
  - Nature: palm trees, flower beds, hedges, boulders, garden pieces that grow (palm saplings, flower seeds, veggie patches), and water: deep and shallow water blocks, waterfalls and fountains
  - Signs: post and wall signs with your own text, photo frames, portals to other servers
- **16 colours** and **rotation in 15° steps.**
- **Smart snapping:** aim at an existing piece and the new one locks flush against the face you're pointing at, in that piece's rotation. Floors tile edge to edge, walls stack, lanterns hang under beams. On open ground it snaps to the grid. **N** cycles the grid through 1 m, 0.5 m, 0.25 m and free placement. **Shift+wheel** (or PgUp/PgDn) raises or lowers a piece.
- **Tools:**
  - **P** paint: recolours existing pieces.
  - **Middle mouse** eyedropper: picks up a piece's type and colour.
  - **Z** undo: covers placements, removals and whole pastes, 100 steps deep.
- **Copy and paste:** press **K** and click two corners to copy everything in that area, up to 1,024 pieces. Press **L** to paste and **R** to turn the copy.
- **Blueprints:** `/bp save NAME`, `/bp load NAME`, `/bp list` and `/bp delete NAME`. They're saved as small JSON files in your Driftwide user folder, so you can trade them with friends and use them on any server.
  - `/bp send NAME PLAYER` hands one straight to someone who's online. It lands in their blueprints folder (renamed if they already have one by that name), ready for `/bp load`. The server only passes it along, and the receiving game checks every piece.
  - `/bp folder` opens the folder, for sharing the files some other way.
- **Gardens:** Palm Saplings, Flower Seeds and Veggie Patches grow over real time, through four stages: seed, sprout, growing and fully grown. A sapling ends up as a full palm, seeds become a flower bed in the colour you painted them, and veggie patches fill out with pumpkins and melons. Full growth takes a day by default (`world.garden_hours`). Nothing wilts or needs looking after. Anyone allowed to use things on the plot can water a plant with **F**, which moves it on by a twelfth of the growing time, once an hour per plant. Aim at one to see how long it has left.
- **Guestbooks:** visitors press **F** to read the book and sign it, up to 140 letters. Each person can sign a given book once every ten minutes. The book keeps its newest 100 signatures. Its owner gets a note when someone signs while they're online, and can clear it.
- **Zipline posts:** each post links to the nearest post painted the **same colour** within 120 m, and a sagging cable appears between them. Press **F** at a post to ride to the other one: faster downhill, but it never stalls uphill. **Space** lets go mid-ride. Paint a post a different colour to re-route it.
- **Water:** Deep Water (2 m) and Shallow Water (0.5 m) are see-through, rippling blocks that you walk and swim through. Stack them, or put them in a hole you've dug, to make pools, ponds and moats. Deep Water is deep enough to swim in, and swimming works just like in the sea. Waterfalls stream down and spray at the bottom. Fountains are solid stone basins with a spout. Both make a rushing sound up close. Paint tints the water slightly.
- **Instruments:** the Steel Drum, Ukulele and Bongos. Press **F** at one to play, then the number keys **1-8** play its notes. They're on a pentatonic scale, so whatever you play sounds right together. Everyone within about 48 m hears you, so several people can jam. Walk away, or press F or Esc, to stop. All the sounds are made by the game itself; there are no audio files.
- **Portals:** a stone arch that links to another Driftwide server. When you place one you type the server's address, like `example.com:7777`, and it shows above the arch. Press **F** and the game asks first, then you leave this server and join that one with the same key, name and avatar. `/back` takes you back to where you came from. The login stays safe on servers you don't know: your signature is tied to each server's own certificate, so one server can't use it to log in as you somewhere else. Server owners can turn portals off with `players.allow_portals`.
- **Plots:**
  - `/claim` makes the chunk you're standing in your plot. Plot borders glow in build mode: green where you can build, orange where you can't.
  - `/trust name` lets a friend build on all your plots, and `/untrust name` takes that back.
  - `/plot` shows who owns a chunk, and `/unclaim` releases yours.
  - `/plot welcome <message>` greets visitors to the plot you're standing on, and `/plot welcome all <message>` sets it for all your plots. Visitors see it as a banner when they walk in. An empty message removes it.
  - **Plot settings:** stand on your plot and use `/plot set`, or add `all` to change every plot you own (`/plot set all radio off`). Type `/plot set` on its own to see the options, and `/plot` shows a plot's current settings.
    - `name <text>`: a name shown in big letters when people walk in, such as "Kai's Tiki Bar".
    - `build owner|friends|everyone`: who can build. On "everyone" plots visitors can add pieces, but they can't remove yours.
    - `terrain owner|friends|everyone`: who can reshape the land, separately from building.
    - `use owner|friends|everyone`: who can open doors, switch lamps and fires and play the jukebox (everyone, unless you change it).
    - `time auto|morning|noon|sunset|night`: a fixed time of day while people are inside. The sky eases over in a couple of seconds and goes back when they leave.
    - `radio <stream URL>|off`: an internet radio station. It fades in when people walk into your plot and stops when they leave. Walking between your plots keeps it playing.
  - **Plot radio, for listeners:** Esc → **Plot radio** has three settings:
    - **Off**
    - **Ask first** (the default): the game tells you which site the station comes from, and `/radio` starts it. That site is then trusted from then on.
    - **Always play**
    - `/radio` toggles the station you're standing in, and Esc → **Radio volume** sets its loudness.
    - Listening connects your game straight to the station's website, which sees your IP address like any web radio would. That's why it asks first.
    - Radio never connects to addresses on your own network.
    - It plays MP3 streams only, which covers most internet radio. `.m3u` and `.pls` playlist links work too. Server owners can turn it off with `"allow_plot_radio": false` in the `players` section.
  - On unclaimed land anyone can build, but only you (or that server's admins) can remove or repaint your pieces.
- **Server limits** (in `server.json`):
  - `players.max_plots` (default 64)
  - `players.max_pieces` (default 20,000)
  - `building.max_pieces_per_chunk` (default 400)
  - Every placement is checked by the server: piece, rotation, colour, reach, plot permission, storage and rate limits.

## Terrain editing

Press **H** for terrain mode. A ring on the ground shows your brush: teal where you can edit, red where you can't.

| Key | Tool | What it does |
|---|---|---|
| 1 | Raise | Pushes the ground up. |
| 2 | Lower | Pushes the ground down. |
| 3 | Smooth | Evens out bumps. |
| 4 | Flatten | Levels the ground to the height where your stroke started. Middle mouse samples a height. |
| 5 | Paint | Ground materials: sand, grass, lush grass, dirt path, rock, stone path, black sand, clay. Painted ground clears wild plants; painting **Natural** brings them back. |
| 6 | Dig Water | Carves down to river-bed depth. Water fills anything below sea level, so ponds, canals, moats and harbours just work. |
| 7 | Restore | Eases the ground back to how the world generated it. |
| 8 | Clear Plants | Removes wild plants but keeps the ground's natural colours. Perfect for clearing a building spot. Right mouse lets them grow back. **Shortcut: press X** to jump straight to this brush from anywhere, then sweep with the mouse. |

- **Hold left mouse** to sculpt. **Right mouse** does the opposite: lower instead of raise, fill instead of dig.
- **Brush size** 2–16 m with `[` `]` or Shift+wheel. **Strength** with `-` `=` or Ctrl+wheel. **C** cycles paints. **Z** undoes whole strokes, 30 steps deep.
- **Fast clearing:** the plant brush and the paint brush apply 20 times a second and fill in along your mouse path, so quick sweeps leave no gaps. Clearing only rebuilds the plants, not the ground, so they vanish as the brush passes.
- **Plants and water follow your edits:** wild plants move with the ground and disappear where you dig or flood.
- **How it's stored:**
  - The server keeps only your changes: a height offset and a paint value for each terrain point, 2 m apart. That's about 1 KB per edited chunk, and it counts toward the storage limit.
  - Points on a chunk edge are shared, and every copy is kept identical, so seams never open.
  - Edits respect plots (you can't reshape someone else's), plus reach, range and rate limits.
- **Server limits:** `limits.terrain_reach` (default 30 m), `limits.brush_max` (16 m), and `limits.terrain_min_cm` / `limits.terrain_max_cm`. By default you can dig up to 40 m below or raise up to 60 m above natural ground.

## Getting around

- **Gliding:** jump off something high, then press and **hold Space** while you're falling to open a hang glider. You glide where you're looking: W speeds up, S slows down, A/D drift sideways, Ctrl dives. Let go of Space to fold it. Everyone can glide, even on servers without flight, and other players see your glider.
- **Flight:** double-tap Space to fly. Space rises, Ctrl descends, and Shift flies fast. Touching the ground ends flight. Server owners can turn it off with `limits.allow_flight`. Flying over Uncharted Waters still drains your stamina.
- **Mini map (top right):** north is up, you're the red arrow in the middle and it turns with your camera. The land is drawn on your machine from the world seed. The server adds which land is charted (uncharted land is fogged) and where the plots are: green for yours, teal where you're trusted, orange for others. It also shows what people have changed, for about 500 m around you: buildings in their colours, and land that's been raised, dug or painted. Building or digging nearby updates it within a couple of seconds. You'll also see other players (white dots), landmarks you've discovered, and Spots (gold stars). Spots just off the edge are pinned to the border so you can head for them. Press **M** to cycle 192 m → 384 m → 768 m across → hidden; your choice is remembered.
- **Coordinates (F4):** shows where you are in metres from the middle of the world (the same X, Y and Z that `/goto` takes), which way you're facing, your chunk and how far out you are. **Ctrl+F4** copies a `/goto` line for the spot you're standing on, to paste to a friend or keep. The game remembers whether it's shown.
- **Spots:** `/spot add <name>` shares the place you're standing, as a floating golden star with its name in the world and a star on everyone's mini map. `/spot go <name>` travels there; the start of a name is enough if it's unique. `/spot list` shows them all, `/spot remove <name>` removes one, and `players.max_spots` (default 10) limits how many each player can share.

## Menu, settings and photos

- **Esc** opens the menu, with three tabs:
  - **Settings:**
    - Mouse sensitivity, invert Y and field of view.
    - Resolution (180/240/360/480 lines), vertex wobble (Off / Subtle / Classic PS2) and colour dithering.
    - Master, ambience, effects and radio volume, and the plot radio mode.
    - **View distance** and **Plants drawn**, for slower computers.
    - **Copy invite code.**
    - They're saved between sessions.
  - **Spots:** every shared place, nearest first, with **Go** to travel. You can share where you're standing, and remove your own Spots.
  - **Players:** everyone online with their role tag and a **Visit** button. Staff also get Mute/Unmute, Kick and a role menu, depending on their permissions.
  - Buttons: Resume, Disconnect and Quit.
- **O** opens the **plot panel** for the chunk you're standing in.
  - On your plot it has every setting: name, welcome message, who can build, who can reshape, time of day, radio station, friends, and releasing the plot.
  - The panel has an "apply to all my plots" box.
  - On free land it offers to claim it. On someone else's plot it shows its rules.
  - It sends the same commands you could type, so the server's checks and replies are unchanged.
- **F3** shows performance info:
  - frames per second and frame time
  - the worst recent frame, which is what you feel as stutter
  - chunks loaded and being built, draw calls, and view distance
- **Sounds:** placing, snapping, removing and painting pieces, footsteps that match sand, grass, rock or your builds, splashes, landings and wind while flying. They're all made by the game itself, and Effects volume sets their loudness.
- **Camera:** zoom eases smoothly in third person, first person has a gentle walking bob, and flight banks a little into turns.
- **Connection trouble:** attempts time out after 15 seconds with a plain explanation, and a dropped connection offers a **Reconnect** button on the title screen.
- **F2 photo mode:**
  - The HUD hides and a free camera takes over. WASD, Space and Ctrl fly; Shift goes faster; the mouse looks around; the wheel zooms; Q/E tilt.
  - Click or press F12 to save a postcard. Your own character is shown even if you play in first person.
- **F12** saves a screenshot any time. Screenshots go to `screenshots/` in your Driftwide user folder.

## Custom avatars

Export from Blender as **glTF Binary (.glb)** with everything embedded. The server rejects external files.

- Default limits: 2 MB, 12,000 triangles, 0.6–2.4 m tall, 1.4 m wide, 1.2 m deep.
- Models are scaled to fit **on every client**, so a modded client can't make you a giant.
- Animations whose names contain `idle`, `walk`, `run`, `swim`, `jump`, `wave`, `dance` or `sit` are used automatically.

## Controls

You start in first person; V switches to third person.

WASD move · Shift run · Space jump/swim up · Ctrl dive · Mouse look · Wheel zoom · V first person · F use / sit / note down · T/Enter chat · `/` command · Tab players · J journal · F1 help · Esc free mouse

Getting around: hold Y to talk · hold Space while falling to glide · F at a zipline post to ride it · double-tap Space fly · M mini map · O plot panel · Esc menu (settings, Spots, players) · F2 photo mode · F12 screenshot · F3 performance info · F4 coordinates (Ctrl+F4 copies a `/goto` for where you are)

Terrain mode: H toggle · X plant-clearing brush · 1–8 tool · LMB apply · RMB opposite · [ ] size · - = strength · C material · MMB sample height · Z undo

Build mode: B toggle · G catalog · Q/E piece · R rotate (Shift back) · C colour · N grid · Shift+wheel height · LMB place · RMB remove · MMB pick · P paint · K copy · L paste · Z undo

## Protocol

Each message is a 4-byte big-endian length followed by a JSON object with a `"t"` type field, sent over TLS on TCP. `hello` carries the server certificate for pinning. `welcome` and `pong` carry the world clock.

| Direction | Messages |
|---|---|
| Client → server | `auth`, `state`, `chunks`, `build`, `build_many`, `unbuild`, `paint`, `use`, `terrain`, `chat`, `discover`, `spot`, `catch`, `photo_up`, `photo_get`, `postcard`, `frame`, `gb_get`, `gb_sign`, `gb_clear`, `bp_send`, `note`, `voice`, `blackout`, `avatar_begin`, `avatar_part`, `avatar_end`, `avatar_get`, `ping` |
| Server → client | `hello`, `welcome`, `denied`, `players`, `join`, `leave`, `rename`, `states` (10 Hz, interest-managed), `chunk`, `piece`, `unpiece`, `repaint`, `pstate`, `claim`, `terrain`, `chat`, `teleport`, `journal_add`, `journal_remove`, `spotted`, `caught`, `photo`, `photo_ok`, `album`, `postcard`, `frame`, `critters`, `grow`, `grown`, `guestbook`, `events`, `blueprint`, `note`, `voice`, `pet`, `avatar`, `avatar_send`, `avatar_ok`, `avatar_data`, `slow`, `pong` |

The server is authoritative:

- Speed checks with rubber-banding.
- Build reach and limits.
- Chunks can only be explored near the player.
- Rate limits on everything.
- Slow clients get disconnected.

## Credits

- **Created and directed by** the Driftwide project's author: the concept, world and features, design choices, and all the testing in Godot.
- **Written with** Claude (Anthropic). The AI wrote most of the server and client code, the shaders, the tests and this documentation, in a long back-and-forth guided by the author's requests and bug reports.
- Built on [Godot Engine](https://godotengine.org) and [Go](https://go.dev). The server uses only Go's standard library.

## Status and next steps

**Tested here:**

- The server builds and passes its tests: storage quota, floor division, and landmark parity with the client.
- An end-to-end bot session passed: proof of work, signature, chunks, Uncharted edge, building, chat, commands, avatar upload and download, and the speed-cheat snap-back.
- A chat prefix test passes. Prefixes appear on chat and shouts and in `/who`, an empty tag hides one, brackets in tags are stripped, and role changes broadcast the new prefix.
- An invite and local network test passes. The fingerprint matches the certificate, codes are built from `public_address`, the local network reply has the right name, player count and fingerprint, requests that are too small are ignored, and only local-network addresses get an answer.
- A permissions test passes. Visitors can't build, reshape or claim, and their terrain edits are rolled back. Only role holders can hand out roles. Moderators can mute and kick members but not admins, and they can't ban. Roles survive a restart, and `@role` includes expand correctly.
- A ground speed test passes: players without `fly` are pulled back if they move faster than a sprint, and players with it aren't.
- A time and weather test passes: times like 14:30, 2pm and noon are understood, members can't change either, setting the time never moves the clock backwards and lands on the right hour, freezing holds the clock and unfreezing carries on from the same moment, and weather changes reach everyone and survive a restart.
- A config files test passes. Fresh starts write both files in the new layout, edits are read back, a roles table replaces the defaults, and old single-level files are converted with their settings, admins and roles kept (and the original saved as `.old`).
- A renamed role test passes. Players with the old name get the new role, a missing role falls back to the default, tags follow the role (empty hides, missing shows the name), and the file is written back the same way.
- Charted land tests pass:
  - chunks survive a restart, including across group edges, negative coordinates and the far edges of the world
  - with a tiny memory budget, groups are dropped and reloaded without losing anything
  - groups players are in are never dropped, and the next one is loaded in the background before they arrive
  - a crash mid-save or a damaged file never loses or crashes anything
  - old `explored.bin` worlds convert exactly, once
  - the storage limit holds exactly, even with worst-case scattered land
  - an old-versus-new comparison of memory, start-up and speed (`go test -bench .` in `server/` runs the speed benchmarks)
- A relay test passes: a login signed for one server is refused by another, even with the right nonce and proof of work.
- A `/goto` and staff log test passes: members can't, coordinates in metres and chunks work, the far edge of the world is refused, and the actions land in `admin.log` and `/log`.
- An inspect and rollback test passes. A trusted "friend" removes, repaints, builds and digs on someone's plot; `/inspect` reports it all; members can't roll back and nobody can roll back someone above them; `/rollback` restores the removed pieces, the colour and the ground, removes the junk, leaves the piece someone else changed afterwards alone, and is logged.
- An interactive pieces test passes: doors open and close for everyone, the jukebox goes to the requested tune and keeps it, plain pieces can't be "used", the plot's `use owner` setting keeps visitors out, and you can't use things from across the plot.
- A critters switch test passes: only admins can use `/critters`, everyone is told, sightings are refused while it's off, and work again once it's back on.
- A minimap changes test passes: an untouched world reports nothing; a coloured piece and a dug, painted spot show up in the right cell; they're still there after the server saves and forgets the chunk; and a removed piece disappears straight away.
- A player landmarks test passes: you can only make one on your own plot; names are unique and they can't sit right next to each other; someone far away can't travel to it, even by guessing its name; walking up to it puts it in their journal once, after which `/landmark go` works, by a short name too; only its maker can remove it, and then it leaves journals; and the limit of three holds.
- A faces, postcards, frames and fishing test passes:
  - Faces are passed on with movement.
  - Junk uploads are refused, and so is a full album.
  - A postcard to an unknown name is refused; one to a player arrives straight away and is kept for later. You can't send someone else's photo, and photos can be fetched by id.
  - Only someone who can build on the plot can change a frame, and its picture is saved.
  - Deleting photos shrinks the album.
  - Catches only count for real fish near your bobber, with the far-out fish only far out. The first catch of a species goes into the journal, and later catches just add to the count.
- A hearts, pets, instruments and voice test passes:
  - You can't heart your own plot. A heart counts once, and giving it again takes it back. The showcase lists the build and takes a far-away player to it.
  - A pet has to be in your journal and has to be a bird, the hermit crab or the sea turtle. Everyone is told, and it's remembered.
  - Notes from an instrument reach players nearby but not far away, and notes off the scale are dropped.
  - Voice reaches players nearby but not far away, and nothing gets through once the server switches it off.
- A gardens, guestbooks, events, portals and blueprints test passes:
  - A planted sapling is stamped with the time. Watering moves it on, and a second watering straight away is refused.
  - A guestbook signature reaches the book, and its owner is told. Signing twice in a row is refused, and only the owner can clear it.
  - Portals refuse a missing address, web links, spaces, a bad port and the server's own address, and fill in the default port.
  - Events can be posted, listed, visited and cancelled. The limit and the one-week cap hold, nobody can cancel someone else's, the start is announced, and old events are cleared away.
  - A blueprint reaches someone online, and junk is refused.
- A collection journal test passes: sightings are recorded once, made-up species and sightings from too far away are refused, the far-out species can't be logged near the middle and can be 3 km out.
- A soak run passed: 16 bots flying outward at 150 m/s for 6 minutes (`tools/soak.sh`).
- A first-admin test passes: the first player becomes admin and it's saved to `permissions.json`, the second player doesn't, and it never happens a second time, even after a restart with the admin list emptied.
- A world generation test passes: a new world takes its settings from the config (cleaned up to allowed values), a restart with different settings keeps the world's own, and older worlds count as "normal".
- A plot settings test passes: "everyone" lets visitors build but not remove the owner's pieces, "owner" locks out trusted friends, terrain is separate from building, name, time and radio reach visitors, local and non-http radio addresses are refused, and the "all" option works.
- A plot welcome test passes: owner only, the greeting reaches visitors live and when chunks load, the "all" option, and clearing.
- A spawn test passes: admin-only, `/spawn` uses the new point, brand-new players start there even after a server restart, and reset works.
- A `/spot go` test passes: exact and unique-prefix names, ambiguous and unknown names.
- A Spots, map and backup test passes: sharing a Spot, the per-player limit, travelling to a Spot, the charted-land map and plots, and backups containing the world with old ones pruned.
- A three-player nickname test passes: two players called Kai with different tags, the ambiguity prompt, whispering by tag, renaming, and a blocked attempt to fake a tag.
- A two-player terrain test passes: editing your own plot, the shared edge vertex written to both chunks, edits included when chunks load, a stranger blocked from a plot and sent the true values back, out-of-range values and far-away edits rejected, and restored ground dropped from storage.
- A two-player building test passes: plot claim, a stranger blocked, trust and untrust, signs with text, undo nonces, painting, 20-piece pastes and per-player piece counts (`go test ./...`).
- Encryption works: a TLS 1.3 connection, the certificate pinned on first contact, verification against the pin afterwards, and an impostor certificate rejected. To try it: `go run ./cmd/dwbot -pin pin.pem` twice.

**Not tested here:**

- The **Godot client was written without a Godot editor available**, so expect a few small script fixes the first time you open it. The editor's error panel will point at them.

**Worth adding next:**

- Region-file storage for very large builds.
- Ed25519 keys once Godot supports them natively.
