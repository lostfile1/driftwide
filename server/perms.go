package main

// Permissions
//
// Every player has one role. A role is a list of permissions, set in
// permissions.json under "roles". An entry starting with "@" pulls in another
// role's permissions, and "*" means everything. Players without a role
// assigned get "default_role". Keys listed in "admins" always have the
// "admin" role, which can't be taken away in game.

import (
	"fmt"
	"log"
	"regexp"
	"sort"
	"strings"
)

// PermInfo lists every permission and what it allows, in /roles order.
var PermInfo = []struct{ Name, What string }{
	{"chat", "talk, whisper and emote"},
	{"shout", "/shout to the whole server"},
	{"nick", "change nickname with /name"},
	{"avatar", "use a custom avatar model"},
	{"travel", "/spot go, /home, /sethome, /spawn and /tp requests"},
	{"fly", "fly (double-tap jump); without it the server caps speed at a sprint"},
	{"build", "build, remove and repaint pieces"},
	{"terrain", "use the terrain editor"},
	{"claim", "claim plots, /trust friends, plot welcome messages"},
	{"spot", "share Spots on the map"},
	{"kick", "/kick players"},
	{"mute", "/mute and /unmute players"},
	{"ban", "/ban and /unban players"},
	{"announce", "/announce to everyone"},
	{"build_anywhere", "build, remove pieces and manage plots on anyone's land"},
	{"manage_spots", "remove anyone's Spots"},
	{"no_limits", "ignore the per-player piece, plot and Spot caps"},
	{"setspawn", "/setspawn"},
	{"maxplayers", "/maxplayers"},
	{"backup", "/backup"},
	{"roles", "/role: give players roles"},
	{"time", "/time set, freeze and unfreeze the time of day"},
	{"weather", "/weather clear, rain or auto"},
	{"critters", "/critters on or off: the collection journal's birds, fish, shells and flowers"},
	{"goto", "/goto any coordinates (for testing and moderation)"},
	{"audit", "/log: read the staff action log"},
	{"inspect", "/inspect who built or changed things nearby"},
	{"rollback", "/rollback a player's building and terrain changes"},
}

type RoleTag struct {
	Tag   string `json:"tag"`
	Color string `json:"color"`
}

func DefaultRolePrefixes() map[string]RoleTag {
	return map[string]RoleTag{
		"admin":     {"Admin", "#ff6a5c"},
		"moderator": {"Mod", "#5cc8ff"},
		"member":    {"Member", "#8fd18f"},
		"visitor":   {"Visitor", "#b8b8b8"},
	}
}

var hexColor = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

// prefixFor is the chat tag and colour shown before a role's names.
func (c *Config) prefixFor(role string) RoleTag {
	t, ok := c.RolePrefixes[role]
	if !ok {
		t = RoleTag{Tag: capFirst(role)}
	}
	t.Tag = strings.Map(func(r rune) rune {
		if r == '[' || r == ']' {
			return -1
		}
		return r
	}, cleanText(t.Tag))
	if r := []rune(t.Tag); len(r) > 12 {
		t.Tag = string(r[:12])
	}
	if !hexColor.MatchString(t.Color) {
		t.Color = "#d0d0d0"
	}
	return t
}

// chatFrom fills in the sender fields of a chat message: name plus the
// sender's role prefix ("pre") and its colour ("pc").
func (h *Hub) chatFrom(p *Player, msg M) M {
	t := h.cfg.prefixFor(p.role)
	msg["from"] = p.name
	if t.Tag != "" {
		msg["pre"], msg["pc"] = t.Tag, t.Color
	}
	return msg
}

// withPrefix adds a player's role prefix fields to a player-list message.
func (h *Hub) withPrefix(p *Player, m M) M {
	t := h.cfg.prefixFor(p.role)
	m["pre"], m["pc"], m["role"] = t.Tag, t.Color, p.role
	return m
}

// tagged is "[Mod] Kai#1a2b3c" for plain-text lists like /who.
func (h *Hub) tagged(p *Player) string {
	if t := h.cfg.prefixFor(p.role); t.Tag != "" {
		return "[" + t.Tag + "] " + p.name
	}
	return p.name
}

func knownPerm(name string) bool {
	if name == "*" {
		return true
	}
	for _, p := range PermInfo {
		if p.Name == name {
			return true
		}
	}
	return false
}

func DefaultRoles() map[string][]string {
	return map[string][]string{
		"visitor":   {"chat", "nick", "avatar", "travel"},
		"member":    {"@visitor", "shout", "fly", "build", "terrain", "claim", "spot"},
		"moderator": {"@member", "kick", "mute", "announce", "build_anywhere", "manage_spots", "audit", "inspect", "rollback"},
		"admin":     {"*"},
	}
}

// fixRoles makes sure the role table is usable: the admin role always means
// everything, and the default role exists. Unknown permission names are
// reported once at startup (they're kept, so typos are easy to spot).
func (c *Config) fixRoles() {
	if c.Roles == nil {
		c.Roles = DefaultRoles()
	}
	c.Roles["admin"] = []string{"*"}
	clean := map[string][]string{}
	for name, perms := range c.Roles {
		key := strings.ToLower(strings.TrimSpace(name))
		if key == "" {
			continue
		}
		clean[key] = perms
		for _, p := range perms {
			if strings.HasPrefix(p, "@") {
				if _, ok := c.Roles[strings.TrimPrefix(p, "@")]; !ok {
					log.Printf("role %q includes unknown role %q", key, p)
				}
			} else if !knownPerm(p) {
				log.Printf("role %q has unknown permission %q", key, p)
			}
		}
	}
	c.Roles = clean
	c.DefaultRole = strings.ToLower(strings.TrimSpace(c.DefaultRole))
	if _, ok := c.Roles[c.DefaultRole]; !ok {
		log.Printf("default_role %q doesn't exist; using \"member\"", c.DefaultRole)
		c.DefaultRole = "member"
		if _, ok := c.Roles["member"]; !ok {
			c.Roles["member"] = DefaultRoles()["member"]
			if _, ok := c.Roles["visitor"]; !ok {
				c.Roles["visitor"] = DefaultRoles()["visitor"]
			}
		}
	}
}

// rolePerms expands a role (following @includes) into a permission set.
func (c *Config) rolePerms(role string) map[string]bool {
	out := map[string]bool{}
	seen := map[string]bool{}
	var add func(r string)
	add = func(r string) {
		if seen[r] {
			return
		}
		seen[r] = true
		for _, p := range c.Roles[r] {
			if strings.HasPrefix(p, "@") {
				add(strings.TrimPrefix(p, "@"))
			} else {
				out[p] = true
			}
		}
	}
	add(role)
	return out
}

// roleOf is the role a key has right now (admins from permissions.json win).
func (h *Hub) roleOf(fp string, a *Account) string {
	if h.cfg.isAdmin(fp) {
		return "admin"
	}
	if a != nil && a.Role != "" {
		if _, ok := h.cfg.Roles[a.Role]; ok {
			return a.Role
		}
		if to, ok := h.cfg.RoleRenames[a.Role]; ok {
			if _, ok := h.cfg.Roles[to]; ok {
				return to // renamed role: same players, new name and tag
			}
		}
	}
	return h.cfg.DefaultRole
}

func hasPerm(set map[string]bool, perm string) bool { return set["*"] || set[perm] }

func (p *Player) can(perm string) bool { return hasPerm(p.perms, perm) }

// deny tells the player they lack a permission. Returns true if denied.
func (p *Player) deny(perm, what string) bool {
	if p.can(perm) {
		return false
	}
	p.notice(fmt.Sprintf("Your role (%s) can't %s on this server.", p.role, what))
	return true
}

func permList(set map[string]bool) []string {
	out := []string{}
	for k := range set {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// applyRole applies a role to an online player and tells their client.
func (h *Hub) applyRole(p *Player) {
	p.role = h.roleOf(p.fp, h.rec.Accounts[p.fp])
	p.perms = h.cfg.rolePerms(p.role)
	p.admin = p.can("*")
	p.conn.Send(M{"t": "perms", "role": p.role, "perms": permList(p.perms), "admin": p.admin})
	h.broadcast(h.withPrefix(p, M{"t": "role", "id": p.id, "role": p.role}), nil)
}

// outranks says whether actor may use a moderation power (kick, mute, ban,
// roles) on target: never on permissions.json admins, and only an admin ("*") may
// act on someone who holds that same power.
func (h *Hub) outranks(actor *Player, targetFP string, power string) bool {
	if h.cfg.isAdmin(targetFP) || actor.fp == targetFP {
		return false
	}
	tp := h.cfg.rolePerms(h.roleOf(targetFP, h.rec.Accounts[targetFP]))
	if tp["*"] {
		// people given the admin role in game answer only to permissions.json admins
		return h.cfg.isAdmin(actor.fp)
	}
	if actor.can("*") {
		return true
	}
	return !hasPerm(tp, power)
}

func (h *Hub) roleCmd(p *Player, target, roleName string) {
	if target == "" {
		p.notice("Usage: /role <name> [role]   Roles: " + strings.Join(h.roleNames(), ", ") + ". /roles shows what each can do.")
		return
	}
	fp, a, why := h.rec.FindByName(target)
	if a == nil {
		p.notice(capFirst(why) + ".")
		return
	}
	cur := h.roleOf(fp, a)
	if roleName == "" {
		p.notice(fmt.Sprintf("%s is a %s.", h.rec.Display(fp), cur))
		return
	}
	roleName = strings.ToLower(roleName)
	if _, ok := h.cfg.Roles[roleName]; !ok {
		p.notice("No role called " + roleName + ". Roles: " + strings.Join(h.roleNames(), ", ") + ".")
		return
	}
	switch {
	case fp == p.fp:
		p.notice("You can't change your own role.")
		return
	case h.cfg.isAdmin(fp):
		p.notice(h.rec.Display(fp) + " is an admin in permissions.json; remove them from \"admins\" there to change their role.")
		return
	case !h.outranks(p, fp, "roles"):
		p.notice("You can't change the role of " + h.rec.Display(fp) + ".")
		return
	}
	// nobody can hand out powers they don't have themselves
	for perm := range h.cfg.rolePerms(roleName) {
		if !p.can(perm) {
			p.notice(fmt.Sprintf("You can't give the %s role: it has powers you don't (%s).", roleName, perm))
			return
		}
	}
	if roleName == h.cfg.DefaultRole {
		a.Role = ""
	} else {
		a.Role = roleName
	}
	h.rec.dirty = true
	for _, o := range h.players {
		if o.fp == fp {
			h.applyRole(o)
			o.notice(fmt.Sprintf("%s made you a %s. /perms shows what you can do.", p.name, roleName))
		}
	}
	log.Printf("%s set %s's role to %s", p.name, h.rec.Display(fp), roleName)
	h.audit(p, "role", fmt.Sprintf("%s: %s -> %s", h.rec.Display(fp), cur, roleName))
	p.notice(fmt.Sprintf("%s is now a %s.", h.rec.Display(fp), roleName))
}

func (h *Hub) roleNames() []string {
	out := []string{}
	for r := range h.cfg.Roles {
		out = append(out, r)
	}
	sort.Strings(out)
	return out
}

func (h *Hub) rolesText() string {
	var b strings.Builder
	b.WriteString("Roles (new players are " + h.cfg.DefaultRole + "s):")
	for _, r := range h.roleNames() {
		set := h.cfg.rolePerms(r)
		if set["*"] {
			b.WriteString("\n  " + r + ": everything")
			continue
		}
		b.WriteString("\n  " + r + ": " + strings.Join(permList(set), ", "))
	}
	return b.String()
}

func (h *Hub) permsText(p *Player) string {
	if p.can("*") {
		return "You're an admin: you can do everything."
	}
	var yes, no []string
	for _, pi := range PermInfo {
		if p.can(pi.Name) {
			yes = append(yes, pi.What)
		} else {
			no = append(no, pi.Name)
		}
	}
	s := "You're a " + p.role + ". You can: " + strings.Join(yes, "; ") + "."
	if len(no) > 0 && len(no) < len(PermInfo) {
		s += " Not: " + strings.Join(no, ", ") + "."
	}
	return s
}

func (h *Hub) muteCmd(p *Player, cmd, target string) {
	fp, a, why := h.rec.FindByName(target)
	if a == nil {
		p.notice(capFirst(why) + ".")
		return
	}
	if !h.outranks(p, fp, "mute") {
		p.notice("You can't mute " + h.rec.Display(fp) + ".")
		return
	}
	a.Muted = cmd == "/mute"
	h.rec.dirty = true
	h.audit(p, strings.TrimPrefix(cmd, "/"), h.rec.Display(fp))
	for _, o := range h.players {
		if o.fp == fp {
			if a.Muted {
				o.notice("You've been muted by " + p.name + ".")
			} else {
				o.notice("You can talk again.")
			}
		}
	}
	p.notice(fmt.Sprintf("%s %smuted.", h.rec.Display(fp), map[bool]string{true: "", false: "un"}[a.Muted]))
}
