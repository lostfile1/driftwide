package main

// permissions.json: who can do what on this server.
//
//	admins              key fingerprints (or 16+ character prefixes) that are
//	                    always admins; the first player is added here
//	                    automatically when first_player_admin is on
//	first_player_admin  the first player to join a server with no admins
//	                    becomes admin (once)
//	mode                "open" (anyone can join) or "allowlist"
//	allowlist           fingerprints allowed to join in allowlist mode
//	default_role        role for players who haven't been given one
//	roles               each role: its chat tag and colour, its permissions
//	                    ("@role" includes another role, "*" means
//	                    everything; /roles in game lists them), and
//	                    old_names if it was renamed, so players who had the
//	                    old name keep the role (and its tag follows it)
//
//	"roles": {
//	  "moderator": {"tag": "Mod", "color": "#5cc8ff",
//	                "permissions": ["@member", "kick", "mute"]},
//	  "staff":     {"tag": "Staff", "permissions": ["@moderator"],
//	                "old_names": ["helper"]}
//	}
//
// Leave "tag" out to show the role's own name, or set it to "" to show no
// tag. Older files with a plain list of permissions per role and a separate
// "role_prefixes" table still load, and are rewritten in this layout.

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"sort"
	"strings"
)

// Permissions as the server uses them (permissions.json is converted into
// this; see fileRole for the on-disk role layout).
type Permissions struct {
	Admins           []string
	FirstPlayerAdmin bool
	Mode             string
	Allowlist        []string
	DefaultRole      string
	Roles            map[string][]string // role -> permissions
	RolePrefixes     map[string]RoleTag  // role -> chat tag (absent: the role's own name)
	RoleRenames      map[string]string   // old role name -> current name
}

func DefaultPermissions() Permissions {
	return Permissions{
		Admins:           []string{},
		FirstPlayerAdmin: true,
		Mode:             "open",
		Allowlist:        []string{},
		DefaultRole:      "member",
		Roles:            DefaultRoles(),
		RolePrefixes:     DefaultRolePrefixes(),
		RoleRenames:      map[string]string{},
	}
}

// fileRole is one role in permissions.json. Older files give a role as a
// plain list of permissions; that still parses.
type fileRole struct {
	Tag         *string  `json:"tag,omitempty"`
	Color       string   `json:"color,omitempty"`
	Permissions []string `json:"permissions"`
	OldNames    []string `json:"old_names,omitempty"`
	plainList   bool
}

func (r *fileRole) UnmarshalJSON(b []byte) error {
	if t := strings.TrimSpace(string(b)); strings.HasPrefix(t, "[") {
		r.plainList = true
		return json.Unmarshal(b, &r.Permissions)
	}
	type plain fileRole // no UnmarshalJSON: avoids recursion
	var p plain
	if err := json.Unmarshal(b, &p); err != nil {
		return err
	}
	*r = fileRole(p)
	return nil
}

type permFile struct {
	Admins           []string           `json:"admins"`
	FirstPlayerAdmin *bool              `json:"first_player_admin"`
	Mode             string             `json:"mode"`
	Allowlist        []string           `json:"allowlist"`
	DefaultRole      string             `json:"default_role"`
	Roles            roleTable          `json:"roles"`
	RolePrefixes     map[string]RoleTag `json:"role_prefixes,omitempty"` // older files only
}

// roleTable is written least powerful first (visitor, member, moderator,
// admin) instead of alphabetically, so the file reads like a ladder.
type roleTable map[string]fileRole

func (t roleTable) MarshalJSON() ([]byte, error) {
	names := make([]string, 0, len(t))
	for n := range t {
		names = append(names, n)
	}
	power := func(n string) int {
		set := (&Config{Permissions: Permissions{Roles: t.perms()}}).rolePerms(n)
		if set["*"] {
			return 1 << 20
		}
		return len(set)
	}
	sort.Slice(names, func(i, j int) bool {
		pi, pj := power(names[i]), power(names[j])
		if pi != pj {
			return pi < pj
		}
		return names[i] < names[j]
	})
	var buf strings.Builder
	buf.WriteByte('{')
	for i, n := range names {
		if i > 0 {
			buf.WriteByte(',')
		}
		k, _ := json.Marshal(n)
		v, err := json.Marshal(t[n])
		if err != nil {
			return nil, err
		}
		buf.Write(k)
		buf.WriteByte(':')
		buf.Write(v)
	}
	buf.WriteByte('}')
	return []byte(buf.String()), nil
}

func (t roleTable) perms() map[string][]string {
	out := map[string][]string{}
	for n, r := range t {
		out[n] = r.Permissions
	}
	return out
}

// toPermFile is how permissions are written: roles carry their own tag.
func toPermFile(p Permissions) permFile {
	f := permFile{Admins: p.Admins, Mode: p.Mode, Allowlist: p.Allowlist, DefaultRole: p.DefaultRole, Roles: roleTable{}}
	fpa := p.FirstPlayerAdmin
	f.FirstPlayerAdmin = &fpa
	old := map[string][]string{}
	for o, n := range p.RoleRenames {
		old[n] = append(old[n], o)
	}
	for name, perms := range p.Roles {
		r := fileRole{Permissions: perms}
		if t, ok := p.RolePrefixes[name]; ok {
			tag := t.Tag
			r.Tag, r.Color = &tag, t.Color
		}
		if list := old[name]; len(list) > 0 {
			sort.Strings(list)
			r.OldNames = list
		}
		f.Roles[name] = r
	}
	return f
}

// parsePermissions reads permissions.json (or the same keys from an old
// single-level server.json). Missing settings keep their defaults; a
// "roles" table that is present replaces the default one completely, so
// deleting a role really deletes it. outdated reports an older layout.
func parsePermissions(b []byte) (p Permissions, outdated bool, err error) {
	var f permFile
	if err = json.Unmarshal(b, &f); err != nil {
		return DefaultPermissions(), false, err
	}
	p = DefaultPermissions()
	if f.Admins != nil {
		p.Admins = f.Admins
	}
	if f.FirstPlayerAdmin != nil {
		p.FirstPlayerAdmin = *f.FirstPlayerAdmin
	}
	if f.Mode != "" {
		p.Mode = f.Mode
	}
	if f.Allowlist != nil {
		p.Allowlist = f.Allowlist
	}
	if f.DefaultRole != "" {
		p.DefaultRole = f.DefaultRole
	}
	if f.Roles == nil {
		return p, f.RolePrefixes != nil, nil
	}
	p.Roles = map[string][]string{}
	p.RolePrefixes = map[string]RoleTag{}
	for raw, r := range f.Roles {
		name := strings.ToLower(strings.TrimSpace(raw))
		if name == "" {
			continue
		}
		p.Roles[name] = r.Permissions
		if r.plainList {
			outdated = true
		}
		if r.Tag != nil || r.Color != "" {
			t := RoleTag{Color: r.Color}
			if r.Tag != nil {
				t.Tag = *r.Tag
			} else {
				t.Tag = capFirst(name)
			}
			p.RolePrefixes[name] = t
		}
		for _, o := range r.OldNames {
			if o = strings.ToLower(strings.TrimSpace(o)); o != "" && o != name {
				p.RoleRenames[o] = name
			}
		}
	}
	// older files: a separate table of prefixes by role name
	if f.RolePrefixes != nil {
		outdated = true
		for raw, t := range f.RolePrefixes {
			name := strings.ToLower(strings.TrimSpace(raw))
			if _, ok := p.Roles[name]; ok {
				if _, set := p.RolePrefixes[name]; !set {
					p.RolePrefixes[name] = t
				}
			}
		}
	}
	// a role still in the table isn't "renamed" to anything
	for o := range p.RoleRenames {
		if _, ok := p.Roles[o]; ok {
			delete(p.RoleRenames, o)
		}
	}
	return p, outdated, nil
}

// loadPermissions reads the permissions file, creating it from `fallback`
// (defaults, or settings moved out of an old server.json) if it's missing,
// and rewriting it in the current layout if it's in an older one.
func loadPermissions(path string, fallback Permissions) (Permissions, error) {
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		if werr := writeJSON(path, toPermFile(fallback)); werr != nil {
			return fallback, fmt.Errorf("can't create %s: %w", path, werr)
		}
		return fallback, nil
	}
	if err != nil {
		return fallback, err
	}
	p, outdated, err := parsePermissions(b)
	if err != nil {
		return p, fmt.Errorf("%s: %w", path, err)
	}
	if outdated {
		if err := os.WriteFile(path+".old", b, 0o644); err == nil {
			if err := writeJSON(path, toPermFile(p)); err == nil {
				log.Printf("updated %s: each role now carries its own chat tag (the old file is %s.old)", path, path)
			}
		}
	}
	return p, nil
}

// applyRoleRenames moves players from a renamed role to its new name, and
// warns about players whose role no longer exists at all.
func (h *Hub) applyRoleRenames() {
	moved := map[string]int{}
	lost := map[string]int{}
	for _, a := range h.rec.Accounts {
		if a.Role == "" {
			continue
		}
		if _, ok := h.cfg.Roles[a.Role]; ok {
			continue
		}
		if to, ok := h.cfg.RoleRenames[a.Role]; ok {
			if _, exists := h.cfg.Roles[to]; exists {
				moved[a.Role+" -> "+to]++
				a.Role = to
				h.rec.dirty = true
				continue
			}
		}
		lost[a.Role]++
	}
	for k, n := range moved {
		log.Printf("role renamed %s: %d player(s) moved", k, n)
	}
	for r, n := range lost {
		log.Printf("%d player(s) have the role %q, which isn't in the permissions file; they're treated as %q. If you renamed it, add \"old_names\": [\"%s\"] to the new role.", n, r, h.cfg.DefaultRole, r)
	}
}
