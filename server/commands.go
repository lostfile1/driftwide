package main

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
)

func capFirst(s string) string {
	if s == "" {
		return s
	}
	return strings.ToUpper(s[:1]) + s[1:]
}

func cleanText(s string) string {
	s = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, s)
	s = strings.TrimSpace(s)
	if len([]rune(s)) > 240 {
		s = string([]rune(s)[:240])
	}
	return s
}

// findPlayer resolves "nick", "nick#tag" or "#tag" to an online player.
func (h *Hub) findPlayer(query string) (*Player, string) {
	var found []*Player
	for _, o := range h.players {
		if matchName(query, o.nick, o.fp) {
			found = append(found, o)
		}
	}
	switch len(found) {
	case 0:
		return nil, "nobody called " + query + " is online"
	case 1:
		return found[0], ""
	}
	names := []string{}
	for _, o := range found {
		names = append(names, o.name)
	}
	sort.Strings(names)
	return nil, "several people are called " + query + ": use one of " + strings.Join(names, ", ")
}

func (h *Hub) sayNear(p *Player, kind, text string) {
	msg := h.chatFrom(p, M{"t": "chat", "k": kind, "id": p.id, "text": text})
	for _, o := range h.players {
		if flatDist(p.chunk, p.pos, o.chunk, o.pos) <= h.cfg.Limits.SayRadius {
			o.conn.Send(msg)
		}
	}
}

func (h *Hub) helpFor(p *Player) string {
	s := helpText
	type line struct{ perm, text string }
	extra := []line{
		{"kick", "/kick <name>"}, {"mute", "/mute <name>  /unmute <name>"}, {"ban", "/ban <name>  /unban <name>"},
		{"announce", "/announce <msg>"}, {"roles", "/role <name> <role>"}, {"setspawn", "/setspawn [reset]"},
		{"maxplayers", "/maxplayers <n>"}, {"backup", "/backup"},
		{"time", "/time set <when> | freeze | unfreeze"}, {"goto", "/goto <x> <z>"}, {"audit", "/log [n]"},
		{"inspect", "/inspect [radius]"}, {"rollback", "/rollback <name> <time> [radius]"}, {"weather", "/weather clear | rain | auto"}, {"critters", "/critters on | off"},
	}
	var mine []string
	for _, l := range extra {
		if p.can(l.perm) {
			mine = append(mine, l.text)
		}
	}
	if len(mine) > 0 {
		s += "\nYour powers: " + strings.Join(mine, "   ")
	}
	return s
}

const helpText = `Commands:
  (just type) talk to people nearby    /shout <msg> everyone hears
  /w <name> <msg> whisper              /me <action> emote
  /who  /pos  /storage  /name <new nickname>    /sethome  /home  /spawn
  Players appear as nickname#tag; use name#tag when two people share a nickname.
  /tp <name> ask to visit someone      /accept  accept a visit request
  /claim /unclaim  make this chunk your plot   /plot  who owns it
  /trust <name> /untrust <name>  let a friend build on your plots
  /plot welcome [all] <message>  greet visitors to your plot (empty removes it)
  /plot set  name, who can build or reshape, time of day, radio station
  /spot add <name>  share where you stand   /spot go <name>  travel there   /spot list   /spot remove <name>
  /landmark make <name>  hide a landmark on your plot for others to find   /landmark go <name>   /landmark list
  /photos  your album (photo mode, F2, takes them; send postcards from there)   /photos delete <n>
  /bp save|load|list|delete <name>  blueprints (saved on your computer)   /bp send <name> <player>  give one to someone online
  /event <when> <title>  post an event where you stand (30, 2h, 1d, now)   /event list   /event go <n>   /event cancel <n>
  /back  return through the last portal you took
  /heart  give the plot you're on a heart (again: take it back)   /showcase  the most-loved builds   /showcase go <n>
  /pet <critter>  a critter from your journal follows you (birds, hermit crab, sea turtle)   /pet off
  /invite  get an invite code for friends (also in the Esc menu)
  /time  what time it is   /weather  what the weather's doing
  /perms  what your role lets you do    /roles  every role on this server`

func (h *Hub) onChat(p *Player, raw string) {
	text := cleanText(raw)
	if text == "" {
		return
	}
	muted := func() bool {
		if a := h.rec.Accounts[p.fp]; a != nil && a.Muted {
			p.notice("You're muted on this server.")
			return true
		}
		return p.deny("chat", "talk")
	}
	if !strings.HasPrefix(text, "/") {
		if !muted() {
			h.sayNear(p, "say", text)
		}
		return
	}
	parts := strings.SplitN(text, " ", 3)
	cmd := strings.ToLower(parts[0])
	arg := func(i int) string {
		if i < len(parts) {
			return parts[i]
		}
		return ""
	}
	rest := strings.TrimSpace(strings.TrimPrefix(text, parts[0]))

	switch cmd {
	case "/help", "/?":
		p.notice(h.helpFor(p))
	case "/inspect":
		h.inspectCmd(p, arg(1))
	case "/rollback":
		h.rollbackCmd(p, strings.Fields(rest))
	case "/log", "/stafflog":
		h.logCmd(p, arg(1))
	case "/goto":
		h.gotoCmd(p, strings.Fields(rest))
	case "/time", "/clock":
		h.timeCmd(p, strings.Fields(rest))
	case "/weather":
		h.weatherCmd(p, strings.Fields(rest))
	case "/critters":
		h.crittersCmd(p, strings.Fields(rest))
	case "/invite":
		codes := h.inviteCodes()
		if h.certPEM == "" || len(codes) == 0 {
			p.notice("No invite code: this server has encryption turned off. Share its address instead.")
			return
		}
		p.notice("Invite code: " + codes[0] + "   (the game copies one for you from the pause menu)")
	case "/perms", "/role", "/roles":
		switch {
		case cmd == "/perms" || (cmd == "/role" && arg(1) == "" && !p.can("roles")):
			p.notice(h.permsText(p))
		case cmd == "/roles":
			p.notice(h.rolesText())
		case !p.deny("roles", "change roles"):
			h.roleCmd(p, arg(1), strings.TrimSpace(arg(2)))
		}
	case "/mute", "/unmute":
		if !p.deny("mute", "mute people") {
			h.muteCmd(p, cmd, arg(1))
		}
	case "/shout", "/s":
		if rest == "" || muted() || p.deny("shout", "shout") {
			return
		}
		if !p.shoutBucket.Allow(1) {
			p.notice("Your voice is hoarse. Wait a bit before shouting again.")
			return
		}
		h.broadcast(h.chatFrom(p, M{"t": "chat", "k": "shout", "id": p.id, "text": rest}), nil)
	case "/w", "/whisper", "/msg":
		if muted() {
			return
		}
		t, why := h.findPlayer(arg(1))
		if t == nil || arg(2) == "" {
			if why == "" || arg(1) == "" {
				why = "usage: /w <name or name#tag> <message>"
			}
			p.notice(capFirst(why) + ".")
			return
		}
		t.conn.Send(h.chatFrom(p, M{"t": "chat", "k": "whisper", "text": arg(2)}))
		p.conn.Send(M{"t": "chat", "k": "whisper", "from": "to " + t.name, "text": arg(2)})
	case "/me":
		if rest != "" && !muted() {
			h.sayNear(p, "emote", rest)
		}
	case "/who":
		names := []string{}
		for _, o := range h.players {
			names = append(names, h.tagged(o))
		}
		sort.Strings(names)
		p.notice(fmt.Sprintf("%d/%d online: %s", len(names), h.cfg.MaxPlayers, strings.Join(names, ", ")))
	case "/pos":
		p.notice(fmt.Sprintf("Chunk %d, %d  (local %.1f, %.1f, %.1f)", p.chunk[0], p.chunk[1], p.pos[0], p.pos[1], p.pos[2]))
	case "/storage":
		used := h.disk.Usage()
		lim := h.disk.Limit()
		s := fmt.Sprintf("World: %d chunks charted, %.1f MB used", h.store.ExploredCount(), float64(used)/1048576)
		if lim > 0 {
			s += fmt.Sprintf(" of %.1f MB (%.2f%%)", float64(lim)/1048576, 100*float64(used)/float64(lim))
		}
		p.notice(s)
	case "/name", "/nick":
		if p.deny("nick", "change nicknames") {
			return
		}
		n, ok := validNick(arg(1))
		if !ok {
			p.notice("Nicknames are 2-16 letters, digits, _ or -. Your #" + p.fp[:6] + " tag is added automatically.")
			return
		}
		if !p.nameBucket.Allow(1) {
			p.notice("You can change your nickname again in a moment.")
			return
		}
		old := p.name
		p.nick = n
		p.name = Display(n, p.fp)
		h.rec.Accounts[p.fp].Name = n
		h.rec.dirty = true
		h.broadcast(M{"t": "rename", "id": p.id, "name": p.name}, nil)
		h.broadcast(M{"t": "chat", "k": "sys", "text": old + " is now known as " + p.name}, nil)
	case "/sethome":
		if p.deny("travel", "travel") {
			return
		}
		if !h.store.IsExplored(p.chunk[0], p.chunk[1]) {
			p.notice("You can't set a home in Uncharted Waters.")
			return
		}
		a := h.rec.Accounts[p.fp]
		a.HasHome, a.HomeC, a.HomeP = true, p.chunk, p.pos
		h.rec.dirty = true
		p.notice("Home set.")
	case "/home":
		if p.deny("travel", "travel") {
			return
		}
		a := h.rec.Accounts[p.fp]
		if !a.HasHome {
			p.notice("No home yet. Use /sethome.")
			return
		}
		h.teleport(p, a.HomeC, a.HomeP)
	case "/spawn":
		if p.deny("travel", "travel") {
			return
		}
		c, pos := h.spawnPoint()
		h.teleport(p, c, pos)
	case "/tp":
		if p.deny("travel", "travel") {
			return
		}
		t, why := h.findPlayer(arg(1))
		if t == nil || t == p {
			if why == "" || arg(1) == "" {
				why = "usage: /tp <name or name#tag>"
			}
			p.notice(capFirst(why) + ".")
			return
		}
		t.tpFrom, t.tpAt = p.id, time.Now()
		t.notice(p.name + " would like to visit you. Type /accept to bring them here.")
		p.notice("Visit request sent to " + t.name + ".")
	case "/accept":
		r := h.players[p.tpFrom]
		if r == nil || time.Since(p.tpAt) > 90*time.Second {
			p.notice("No pending visit request.")
			return
		}
		p.tpFrom = 0
		h.teleport(r, p.chunk, p.pos)
		r.notice("You travelled to " + p.name + ".")
	case "/photos", "/album":
		h.photosCmd(p, strings.Fields(rest))
	case "/event", "/events":
		h.eventCmd(p, rest)
	case "/heart", "/love":
		h.heartCmd(p)
	case "/showcase", "/best":
		h.showcaseCmd(p, rest)
	case "/pet", "/pets":
		h.petCmd(p, rest)
	case "/landmark", "/landmarks", "/lm":
		h.landmarkCmd(p, rest)
	case "/spot", "/spots":
		if f := strings.ToLower(arg(1)); (f == "add" || f == "set" || f == "create") && p.deny("spot", "share Spots") {
			return
		}
		h.spotCmd(p, rest)
	case "/backup":
		if p.deny("backup", "make backups") {
			return
		}
		h.backupCmd(p)
		h.audit(p, "backup", "")
	case "/claim", "/unclaim", "/plot", "/trust", "/untrust":
		needs := cmd == "/claim" || cmd == "/trust" || cmd == "/untrust" || (cmd == "/plot" && (strings.EqualFold(arg(1), "welcome") || strings.EqualFold(arg(1), "set")))
		if cmd == "/unclaim" && !p.can("build_anywhere") {
			needs = true
		}
		if needs && !p.can("build_anywhere") && p.deny("claim", "claim plots") {
			return
		}
		h.plotCmd(p, cmd, arg(1), rest)
	case "/setspawn":
		if p.deny("setspawn", "set the spawn point") {
			return
		}
		if strings.EqualFold(arg(1), "reset") {
			h.rec.Meta.SpawnSet = false
			h.rec.dirty = true
			h.audit(p, "setspawn", "reset to the spawn island")
			p.notice("Spawn reset to the spawn island at the centre of the world.")
			return
		}
		if !h.store.IsExplored(p.chunk[0], p.chunk[1]) {
			p.notice("The spawn point can't be in Uncharted Waters.")
			return
		}
		h.rec.Meta.SpawnSet, h.rec.Meta.SpawnC, h.rec.Meta.SpawnP = true, p.chunk, p.pos
		h.rec.dirty = true
		h.rec.Save()
		for dx := int64(-1); dx <= 1; dx++ {
			for dy := int64(-1); dy <= 1; dy++ {
				h.store.Open(p.chunk[0]+dx, p.chunk[1]+dy)
			}
		}
		h.audit(p, "setspawn", fmt.Sprintf("chunk %d,%d", p.chunk[0], p.chunk[1]))
		p.notice(fmt.Sprintf("Spawn set here (chunk %d, %d). New players arrive here and /spawn brings people here. /setspawn reset undoes it.", p.chunk[0], p.chunk[1]))
	case "/maxplayers":
		if p.deny("maxplayers", "change the player limit") {
			return
		}
		n, err := strconv.Atoi(arg(1))
		if err != nil || n < 1 || n > 10000 {
			p.notice(fmt.Sprintf("Usage: /maxplayers <1-10000>  (now %d, %d online)", h.cfg.MaxPlayers, len(h.players)))
			return
		}
		h.cfg.MaxPlayers = n
		saved := ""
		if h.cfgPath != "" {
			if err := SaveSetting(h.cfgPath, "server.max_players", n); err != nil {
				saved = " (couldn't save it to the config file: " + err.Error() + ")"
			}
		}
		h.broadcast(M{"t": "maxplayers", "n": n}, nil)
		h.audit(p, "maxplayers", strconv.Itoa(n))
		msg := fmt.Sprintf("Player limit set to %d%s.", n, saved)
		if len(h.players) > n {
			msg += fmt.Sprintf(" %d people are online now; nobody is kicked, but no one new can join until it drops below %d.", len(h.players), n)
		}
		p.notice(msg)
	case "/kick", "/ban", "/unban", "/announce":
		perm := map[string]string{"/kick": "kick", "/ban": "ban", "/unban": "ban", "/announce": "announce"}[cmd]
		if p.deny(perm, strings.TrimPrefix(cmd, "/")+" people") {
			return
		}
		h.adminCmd(p, cmd, arg(1), rest)
	default:
		p.notice("Unknown command. Try /help")
	}
}

func (h *Hub) adminCmd(p *Player, cmd, target, rest string) {
	switch cmd {
	case "/announce":
		h.broadcast(M{"t": "chat", "k": "event", "text": "[" + h.cfg.ServerName + "] " + rest}, nil)
		h.audit(p, "announce", rest)
	case "/kick":
		t, why := h.findPlayer(target)
		if t == nil {
			p.notice(capFirst(why) + ".")
			return
		}
		if !h.outranks(p, t.fp, "kick") {
			p.notice("You can't kick " + t.name + ".")
			return
		}
		t.notice("You were kicked by " + p.name + ".")
		t.conn.Close()
		h.audit(p, "kick", t.name)
	case "/ban", "/unban":
		fp, a, why := h.rec.FindByName(target)
		if a == nil {
			p.notice(capFirst(why) + ".")
			return
		}
		if !h.outranks(p, fp, "ban") {
			p.notice("You can't ban " + h.rec.Display(fp) + ".")
			return
		}
		a.Banned = cmd == "/ban"
		h.rec.dirty = true
		if a.Banned {
			for _, t := range h.players {
				if t.fp == fp {
					t.notice("You were banned by an admin.")
					t.conn.Close()
				}
			}
		}
		p.notice(fmt.Sprintf("%s %sbanned (key %s).", h.rec.Display(fp), map[bool]string{true: "", false: "un"}[a.Banned], fp[:16]))
		h.audit(p, strings.TrimPrefix(cmd, "/"), h.rec.Display(fp)+" (key "+fp[:16]+")")
	}
}
