package main

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Building rules
//
//   - Anyone can build on unclaimed, charted land. Each piece remembers who
//     placed it; only that player (or an admin) can remove or repaint it.
//   - A player can claim chunks as a plot (/claim). On a plot, only the
//     owner and the friends they /trust can build, and they can remove or
//     repaint anything there.
//   - Every placement is checked: valid piece/rotation/colour, inside the
//     chunk, within reach (single placements), charted, plot permission,
//     per-chunk and per-player caps, storage left, and rate limits.

func claimKey(c [2]int64) string {
	return strconv.FormatInt(c[0], 10) + "," + strconv.FormatInt(c[1], 10)
}

func (h *Hub) isTrusted(ownerFP, fp string) bool {
	a := h.rec.Accounts[ownerFP]
	if a == nil {
		return false
	}
	for _, t := range a.Trusted {
		if t == fp {
			return true
		}
	}
	return false
}

// plotAllows applies a plot's "owner | friends | everyone" setting.
func (h *Hub) plotAllows(p *Player, cl *Claim, mode string) bool {
	if cl == nil || p.can("build_anywhere") || cl.Owner == p.fp {
		return true
	}
	switch mode {
	case "owner":
		return false
	case "everyone":
		return true
	}
	return h.isTrusted(cl.Owner, p.fp)
}

func (h *Hub) canBuild(p *Player, c [2]int64) bool {
	cl := h.rec.Claims[claimKey(c)]
	if cl == nil {
		return true
	}
	return h.plotAllows(p, cl, cl.Build)
}

func (h *Hub) canTerrain(p *Player, c [2]int64) bool {
	cl := h.rec.Claims[claimKey(c)]
	if cl == nil {
		return true
	}
	return h.plotAllows(p, cl, cl.Terrain)
}

// canModify: removing or repainting a piece. Your own pieces always; on a
// plot, the owner and (unless it's owner-only) their friends can touch
// anything. "everyone" plots let visitors add pieces, not remove the owner's.
func (h *Hub) canModify(p *Player, c [2]int64, piece *Piece) bool {
	if p.can("build_anywhere") || piece.O == p.short {
		return true
	}
	cl := h.rec.Claims[claimKey(c)]
	if cl == nil {
		return false
	}
	if cl.Owner == p.fp {
		return true
	}
	return cl.Build != "owner" && h.isTrusted(cl.Owner, p.fp)
}

// claimInfo is what a given player sees about a chunk's plot (nil = unclaimed).
func (h *Hub) claimInfo(p *Player, c [2]int64) any {
	cl := h.rec.Claims[claimKey(c)]
	if cl == nil {
		return nil
	}
	name := h.rec.Display(cl.Owner)
	info := M{"owner": name, "mine": cl.Owner == p.fp, "can": h.canBuild(p, c), "can_t": h.canTerrain(p, c),
		"welcome": cl.Welcome, "name": cl.Name, "build": modeOr(cl.Build), "terrain": modeOr(cl.Terrain),
		"radio": cl.Radio, "time": cl.Time, "use": useOr(cl.Use)}
	if cl.Owner == p.fp {
		// the owner's plot panel lists their friends
		friends := []string{}
		if a := h.rec.Accounts[cl.Owner]; a != nil {
			for _, t := range a.Trusted {
				friends = append(friends, h.rec.Display(t))
			}
		}
		info["friends"] = friends
	}
	return info
}

func (h *Hub) sendClaimUpdate(c [2]int64) {
	for _, o := range h.players {
		if chebyshev(o.chunk, c) <= int64(h.cfg.InterestRadius) {
			o.conn.Send(M{"t": "claim", "c": c, "claim": h.claimInfo(o, c)})
		}
	}
}

func (h *Hub) isTextPiece(k int) bool {
	for _, t := range h.cfg.Limits.TextPieces {
		if t == k {
			return true
		}
	}
	return false
}

// buildOne validates and places one piece. checkReach is false for pastes,
// which are instead limited to chunks near the player.
func (h *Hub) buildOne(p *Player, r BuildReq, checkReach bool) string {
	l := h.cfg.Limits
	if !validChunk(r.C) || len(r.P) != 3 {
		return "bad request"
	}
	if r.Kind < 0 || r.Kind >= l.PieceTypes || r.Rot < 0 || r.Rot >= l.RotSteps || r.Color < 0 || r.Color >= l.Colors {
		return "unknown piece"
	}
	x, y, z := r.P[0], r.P[1], r.P[2]
	if !(x >= 0 && x < ChunkSize && z >= 0 && z < ChunkSize && y > -64 && y < 512) {
		return "out of bounds"
	}
	c := [2]int64{r.C[0], r.C[1]}
	if !h.store.IsExplored(c[0], c[1]) {
		return "you can't build in Uncharted Waters"
	}
	if checkReach {
		if flatDist(p.chunk, p.pos, c, [3]float64{x, y, z}) > l.BuildReach+3 {
			return "too far away"
		}
	} else if chebyshev(p.chunk, c) > int64(l.ViewRadius) {
		return "too far away"
	}
	if !h.canBuild(p, c) {
		return "this is someone else's plot"
	}
	acct := h.rec.Accounts[p.fp]
	if h.cfg.MaxPiecesPerPlayer > 0 && acct != nil && acct.Pieces >= h.cfg.MaxPiecesPerPlayer && !p.can("no_limits") {
		return fmt.Sprintf("you've reached this server's limit of %d pieces", h.cfg.MaxPiecesPerPlayer)
	}
	text := ""
	if h.isTextPiece(r.Kind) {
		text = cleanText(r.Tx)
		if len([]rune(text)) > 60 {
			text = string([]rune(text)[:60])
		}
	}
	if r.Kind == kindPortal {
		addr, why := h.checkPortal(text)
		if why != "" {
			return why
		}
		text = addr
	}
	piece := Piece{K: r.Kind, P: [3]float32{float32(x), float32(y), float32(z)}, R: r.Rot, C: r.Color, O: p.short, T: text}
	if isGarden(r.Kind) {
		piece.A = time.Now().Unix()
	}
	piece, err := h.store.AddPiece(c[0], c[1], piece)
	if err != nil {
		return err.Error()
	}
	if acct != nil {
		acct.Pieces++
		h.rec.dirty = true
	}
	h.histBuild(p, c, piece)
	h.broadcastNear(M{"t": "piece", "c": c, "piece": piece, "by": p.id, "n": r.N}, c)
	return ""
}

func (h *Hub) onBuild(p *Player, in *In) {
	if p.deny("build", "build") || !p.buildBucket.Allow(1) {
		return
	}
	if why := h.buildOne(p, BuildReq{C: in.C, P: in.P, Kind: in.Kind, Rot: in.Rot, Color: in.Color, Tx: in.Tx, N: in.N}, true); why != "" {
		p.notice("Can't build: " + why)
	}
}

func (h *Hub) onBuildMany(p *Player, in *In) {
	if p.deny("build", "build") || len(in.Pieces) == 0 || len(in.Pieces) > 64 {
		return
	}
	if !p.pasteBucket.Allow(float64(len(in.Pieces))) {
		p.notice("Pasting too fast; wait a moment.")
		return
	}
	failed := 0
	last := ""
	for _, r := range in.Pieces {
		if why := h.buildOne(p, r, false); why != "" {
			failed++
			last = why
		}
	}
	if failed > 0 {
		p.notice(fmt.Sprintf("%d of %d pieces couldn't be placed (%s).", failed, len(in.Pieces), last))
	}
}

func (h *Hub) onUnbuild(p *Player, in *In) {
	if p.deny("build", "build") || !validChunk(in.C) || !p.buildBucket.Allow(1) {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	piece := h.store.Find(c[0], c[1], in.ID)
	if piece == nil {
		return
	}
	if !h.canModify(p, c, piece) {
		p.notice("That piece belongs to someone else.")
		return
	}
	removed, ok := h.store.Remove(c[0], c[1], in.ID)
	if !ok {
		return
	}
	h.histRemove(p, c, removed)
	if removed.K == kindGuestbook {
		h.dropGuestbook(c, removed.ID)
	}
	if fp, ok := h.rec.byShort[removed.O]; ok {
		if a := h.rec.Accounts[fp]; a != nil && a.Pieces > 0 {
			a.Pieces--
			h.rec.dirty = true
		}
	}
	h.broadcastNear(M{"t": "unpiece", "c": c, "id": in.ID, "by": p.id}, c)
}

func (h *Hub) onPaint(p *Player, in *In) {
	if !p.can("build") || !validChunk(in.C) || !p.buildBucket.Allow(1) || in.Color < 0 || in.Color >= h.cfg.Limits.Colors {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	piece := h.store.Find(c[0], c[1], in.ID)
	if piece == nil || !h.canModify(p, c, piece) {
		return
	}
	if piece.C != in.Color {
		h.histPaint(p, c, in.ID, piece.C, in.Color)
	}
	piece.C = in.Color
	h.store.Touch(c[0], c[1])
	h.broadcastNear(M{"t": "repaint", "c": c, "id": in.ID, "col": in.Color}, c)
}

// ---------------------------------------------------------------- plot commands

func (h *Hub) countClaims(fp string) int {
	n := 0
	for _, cl := range h.rec.Claims {
		if cl.Owner == fp {
			n++
		}
	}
	return n
}

func (h *Hub) plotCmd(p *Player, cmd, arg, rest string) {
	c := p.chunk
	key := claimKey(c)
	cl := h.rec.Claims[key]
	switch cmd {
	case "/claim":
		if !h.store.IsExplored(c[0], c[1]) {
			p.notice("You can't claim Uncharted Waters.")
			return
		}
		if cl != nil {
			if cl.Owner == p.fp {
				p.notice("This chunk is already your plot.")
			} else {
				p.notice("This chunk is already someone's plot.")
			}
			return
		}
		if m := h.cfg.MaxClaimsPerPlayer; m > 0 && h.countClaims(p.fp) >= m && !p.can("no_limits") {
			p.notice(fmt.Sprintf("You already have %d plots, this server's limit.", m))
			return
		}
		// pieces other people already built here stay theirs
		h.rec.Claims[key] = &Claim{Owner: p.fp}
		h.rec.dirty = true
		p.notice(fmt.Sprintf("Claimed chunk %d, %d as your plot (%d/%d). Use /trust <name> to let friends build.", c[0], c[1], h.countClaims(p.fp), h.cfg.MaxClaimsPerPlayer))
		h.sendClaimUpdate(c)
	case "/unclaim":
		if cl == nil || (cl.Owner != p.fp && !p.can("build_anywhere")) {
			p.notice("This chunk isn't your plot.")
			return
		}
		if cl.Owner != p.fp {
			h.audit(p, "unclaim", fmt.Sprintf("%s's plot at chunk %d,%d", h.rec.Display(cl.Owner), c[0], c[1]))
		}
		delete(h.rec.Claims, key)
		h.rec.dirty = true
		p.notice("Plot released.")
		h.sendClaimUpdate(c)
	case "/plot":
		if strings.EqualFold(arg, "welcome") {
			h.plotWelcome(p, strings.TrimSpace(rest[len(arg):]))
			return
		}
		if strings.EqualFold(arg, "set") {
			h.plotSet(p, strings.TrimSpace(rest[len(arg):]))
			return
		}
		if cl == nil {
			p.notice(fmt.Sprintf("Chunk %d, %d is unclaimed. Type /claim to make it your plot.", c[0], c[1]))
			return
		}
		owner := h.rec.Accounts[cl.Owner]
		names := []string{}
		if owner != nil {
			for _, t := range owner.Trusted {
				names = append(names, h.rec.Display(t))
			}
		}
		on := h.rec.Display(cl.Owner)
		tr := "nobody else"
		if len(names) > 0 {
			tr = strings.Join(names, ", ")
		}
		msg := fmt.Sprintf("Plot of %s. Friends: %s.", on, tr)
		if cl.Name != "" {
			msg = "\"" + cl.Name + "\". " + msg
		}
		msg += fmt.Sprintf(" Building: %s. Terrain: %s.", modeText(cl.Build), modeText(cl.Terrain))
		if cl.Time != "" {
			msg += " Time of day: " + cl.Time + "."
		}
		if cl.Radio != "" {
			msg += " Radio: " + cl.Radio
		}
		if cl.Welcome != "" {
			msg += " Welcome message: \"" + cl.Welcome + "\""
		}
		if cl.Owner == p.fp {
			msg += " Change it with /plot set (type /plot set for options)."
		}
		p.notice(msg)
	case "/trust", "/untrust":
		fp, a, why := h.rec.FindByName(arg)
		if arg == "" {
			why = "usage: " + cmd + " <name or name#tag>"
		}
		if a == nil || fp == p.fp {
			if fp == p.fp {
				why = "you can always build on your own plots"
			}
			p.notice(capFirst(why) + ".")
			return
		}
		me := h.rec.Accounts[p.fp]
		list := []string{}
		for _, t := range me.Trusted {
			if t != fp {
				list = append(list, t)
			}
		}
		if cmd == "/trust" {
			list = append(list, fp)
			p.notice(h.rec.Display(fp) + " can now build on all your plots.")
		} else {
			p.notice(h.rec.Display(fp) + " can no longer build on your plots.")
		}
		me.Trusted = list
		h.rec.dirty = true
		for k, cl := range h.rec.Claims {
			if cl.Owner == p.fp {
				var cx, cy int64
				fmt.Sscanf(k, "%d,%d", &cx, &cy)
				if chebyshev([2]int64{cx, cy}, p.chunk) <= int64(h.cfg.InterestRadius) {
					h.sendClaimUpdate([2]int64{cx, cy})
				}
			}
		}
	}
}

// /plot welcome <message>       greeting for the plot you're standing on
// /plot welcome all <message>   the same greeting on all your plots
// An empty message removes the greeting.
func (h *Hub) plotWelcome(p *Player, text string) {
	all := false
	if strings.HasPrefix(strings.ToLower(text), "all") && (len(text) == 3 || text[3] == ' ') {
		all = true
		text = strings.TrimSpace(text[3:])
	}
	text = cleanText(text)
	if len([]rune(text)) > 120 {
		text = string([]rune(text)[:120])
	}
	var changed [][2]int64
	if all {
		for k, cl := range h.rec.Claims {
			if cl.Owner == p.fp {
				cl.Welcome = text
				var x, y int64
				fmt.Sscanf(k, "%d,%d", &x, &y)
				changed = append(changed, [2]int64{x, y})
			}
		}
		if len(changed) == 0 {
			p.notice("You don't have any plots yet. Stand on a chunk and type /claim.")
			return
		}
	} else {
		cl := h.rec.Claims[claimKey(p.chunk)]
		if cl == nil || (cl.Owner != p.fp && !p.can("build_anywhere")) {
			p.notice("Stand on one of your plots to set its welcome message (or use /plot welcome all <message>).")
			return
		}
		if cl.Owner != p.fp {
			h.audit(p, "plot welcome", fmt.Sprintf("%s's plot at chunk %d,%d: %q", h.rec.Display(cl.Owner), p.chunk[0], p.chunk[1], text))
		}
		cl.Welcome = text
		changed = append(changed, p.chunk)
	}
	h.rec.dirty = true
	for _, c := range changed {
		if chebyshev(c, p.chunk) <= int64(h.cfg.InterestRadius) {
			h.sendClaimUpdate(c)
		}
	}
	where := "this plot"
	if all {
		where = fmt.Sprintf("all %d of your plots", len(changed))
	}
	if text == "" {
		p.notice("Removed the welcome message from " + where + ".")
	} else {
		p.notice("Visitors to " + where + " will now see: \"" + text + "\"")
	}
}
