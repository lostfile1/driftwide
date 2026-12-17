package main

import (
	"fmt"
	"net"
	"net/url"
	"strings"
)

func modeOr(m string) string {
	if m == "" {
		return "friends"
	}
	return m
}

func useOr(m string) string {
	if m == "" {
		return "everyone"
	}
	return m
}

func modeText(m string) string {
	switch m {
	case "owner":
		return "owner only"
	case "everyone":
		return "everyone"
	}
	return "owner and friends"
}

const plotSetHelp = `Plot settings (add "all" to change every plot you own, e.g. /plot set all radio off):
  /plot set name <name>                          shown to people walking in ("" to clear: /plot set name)
  /plot set build owner|friends|everyone         who can build here
  /plot set terrain owner|friends|everyone       who can reshape the land here
  /plot set use owner|friends|everyone           who can open doors, switch lamps, play the jukebox
  /plot set time auto|morning|noon|sunset|night  fixed time of day while inside
  /plot set radio <MP3 stream URL>|off           internet radio that plays while people are inside
  /plot welcome <message>                        greeting for visitors`

// validRadio checks a plot radio URL: http(s), a public host, sensible length.
func validRadio(raw string) (string, string) {
	if len(raw) > 300 {
		return "", "that URL is too long"
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || strings.ContainsAny(raw, " \t\"'<>") {
		return "", "use a full http:// or https:// stream address"
	}
	host := u.Hostname()
	if strings.EqualFold(host, "localhost") || strings.HasSuffix(strings.ToLower(host), ".local") {
		return "", "radio has to come from the internet, not a local address"
	}
	if ip := net.ParseIP(host); ip != nil && (isLocalNet(ip) || ip.IsUnspecified()) {
		return "", "radio has to come from the internet, not a local address"
	}
	return u.String(), ""
}

// /plot set [all] <key> <value>
func (h *Hub) plotSet(p *Player, text string) {
	all := false
	if f := strings.Fields(text); len(f) > 0 && strings.EqualFold(f[0], "all") {
		all = true
		text = strings.TrimSpace(text[3:])
	}
	key, val := text, ""
	if i := strings.IndexByte(text, ' '); i >= 0 {
		key, val = text[:i], strings.TrimSpace(text[i+1:])
	}
	key = strings.ToLower(key)
	var apply func(cl *Claim)
	var done string
	switch key {
	case "name":
		val = cleanText(val)
		if r := []rune(val); len(r) > 32 {
			val = string(r[:32])
		}
		apply = func(cl *Claim) { cl.Name = val }
		done = "name set to \"" + val + "\""
		if val == "" {
			done = "name cleared"
		}
	case "build", "terrain":
		v := strings.ToLower(val)
		if v != "owner" && v != "friends" && v != "everyone" {
			p.notice("Usage: /plot set " + key + " owner|friends|everyone")
			return
		}
		if v == "friends" {
			v = ""
		}
		if key == "build" {
			apply = func(cl *Claim) { cl.Build = v }
		} else {
			apply = func(cl *Claim) { cl.Terrain = v }
		}
		done = key + ": " + modeText(v)
	case "use":
		v := strings.ToLower(val)
		if v != "owner" && v != "friends" && v != "everyone" {
			p.notice("Usage: /plot set use owner|friends|everyone")
			return
		}
		if v == "everyone" {
			v = ""
		}
		apply = func(cl *Claim) { cl.Use = v }
		done = "using doors, lamps and jukeboxes: " + modeText(useOr(v))
	case "time":
		v := strings.ToLower(val)
		switch v {
		case "auto", "off", "":
			v = ""
		case "morning", "noon", "sunset", "night":
		default:
			p.notice("Usage: /plot set time auto|morning|noon|sunset|night")
			return
		}
		apply = func(cl *Claim) { cl.Time = v }
		done = "time of day: " + map[bool]string{true: "follows the world clock", false: v}[v == ""]
	case "radio":
		if !h.cfg.AllowPlotRadio {
			p.notice("Plot radio is turned off on this server.")
			return
		}
		v := val
		if strings.EqualFold(v, "off") || strings.EqualFold(v, "none") || v == "" {
			v = ""
		} else {
			clean, why := validRadio(v)
			if why != "" {
				p.notice("Can't use that radio: " + why + ".")
				return
			}
			v = clean
		}
		apply = func(cl *Claim) { cl.Radio = v }
		done = "radio off"
		if v != "" {
			done = "radio set (visitors hear it if they allow plot radio in their settings; MP3 streams only)"
		}
	default:
		p.notice(plotSetHelp)
		return
	}
	var changed [][2]int64
	if all {
		for k, cl := range h.rec.Claims {
			if cl.Owner == p.fp {
				apply(cl)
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
			p.notice("Stand on one of your plots to change it (or use /plot set all ...).")
			return
		}
		if cl.Owner != p.fp {
			h.audit(p, "plot set", fmt.Sprintf("%s's plot at chunk %d,%d: %s", h.rec.Display(cl.Owner), p.chunk[0], p.chunk[1], text))
		}
		apply(cl)
		changed = append(changed, p.chunk)
	}
	h.rec.dirty = true
	for _, c := range changed {
		h.sendClaimUpdate(c)
	}
	where := "This plot"
	if all {
		where = fmt.Sprintf("All %d of your plots", len(changed))
	}
	p.notice(where + ": " + done + ".")
}
