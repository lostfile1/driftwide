package main

import (
	"fmt"
	"math"
	"strconv"
	"strings"
)

// The shared clock: hour = 24 * fract(worldTime/dayLen + 0.3), the same
// formula every game uses (render/sky_cycle.gd).

func (h *Hub) dayLen() float64 { return math.Max(60, h.cfg.DayLengthMin*60) }

func (h *Hub) hourNow() float64 {
	ph := math.Mod(h.worldTime()/h.dayLen()+0.3, 1)
	if ph < 0 {
		ph++
	}
	return ph * 24
}

func clockText(hour float64) string {
	hh := int(hour) % 24
	mm := int((hour - math.Floor(hour)) * 60)
	return fmt.Sprintf("%02d:%02d", hh, mm)
}

// parseHour reads "14:30", "14", "2pm", "7:15am" or a named time.
func parseHour(s string) (float64, bool) {
	named := map[string]float64{"dawn": 6, "sunrise": 6.5, "morning": 8, "day": 10, "noon": 12, "midday": 12,
		"afternoon": 15, "sunset": 18.3, "dusk": 19, "evening": 20, "night": 22, "midnight": 0}
	s = strings.ToLower(strings.TrimSpace(s))
	if v, ok := named[s]; ok {
		return v, true
	}
	pm, am := strings.HasSuffix(s, "pm"), strings.HasSuffix(s, "am")
	s = strings.TrimSpace(strings.TrimSuffix(strings.TrimSuffix(s, "pm"), "am"))
	hs, ms, _ := strings.Cut(s, ":")
	hh, err := strconv.Atoi(hs)
	if err != nil || hh < 0 || hh > 24 {
		return 0, false
	}
	mm := 0
	if ms != "" {
		if mm, err = strconv.Atoi(ms); err != nil || mm < 0 || mm > 59 {
			return 0, false
		}
	}
	if pm || am {
		if hh < 1 || hh > 12 {
			return 0, false
		}
		hh %= 12
		if pm {
			hh += 12
		}
	}
	return math.Mod(float64(hh)+float64(mm)/60, 24), true
}

func (h *Hub) broadcastClock() {
	h.rec.Save()
	h.rec.dirty = true
	h.broadcast(h.clockMsg("clock"), nil)
}

// /time [set <when> | freeze | unfreeze]
func (h *Hub) timeCmd(p *Player, args []string) {
	frozen := ""
	if h.rec.Meta.TimeFrozen {
		frozen = " (time is frozen)"
	}
	if len(args) == 0 {
		p.notice(fmt.Sprintf("It's %s%s. A full day lasts %.0f minutes.", clockText(h.hourNow()), frozen, h.dayLen()/60))
		return
	}
	if p.deny("time", "change the time of day") {
		return
	}
	switch strings.ToLower(args[0]) {
	case "freeze", "stop", "pause":
		if !h.rec.Meta.TimeFrozen {
			h.rec.Meta.FrozenAt = h.worldTime()
			h.rec.Meta.TimeFrozen = true
			h.broadcastClock()
		}
		h.announceSys(fmt.Sprintf("%s froze time at %s.", p.name, clockText(h.hourNow())))
		h.audit(p, "time", "freeze")
	case "unfreeze", "resume", "start", "run":
		if h.rec.Meta.TimeFrozen {
			at := h.rec.Meta.FrozenAt
			h.rec.Meta.TimeFrozen = false
			h.rec.Meta.TimeOffset = 0
			h.rec.Meta.TimeOffset = at - h.worldTime() // carry on from the frozen moment
			h.broadcastClock()
		}
		h.announceSys(p.name + " let time run again.")
		h.audit(p, "time", "unfreeze")
	case "set":
		if len(args) < 2 {
			p.notice("Usage: /time set <14:30 | 2pm | morning | noon | sunset | night | midnight>")
			return
		}
		target, ok := parseHour(strings.Join(args[1:], " "))
		if !ok {
			p.notice("I don't understand that time. Try 14:30, 2pm, morning, noon, sunset, night or midnight.")
			return
		}
		// always move forward, so nobody's clock runs backwards
		ahead := math.Mod(target-h.hourNow()+48, 24) / 24 * h.dayLen()
		if h.rec.Meta.TimeFrozen {
			h.rec.Meta.FrozenAt += ahead
		} else {
			h.rec.Meta.TimeOffset += ahead
		}
		h.broadcastClock()
		h.announceSys(fmt.Sprintf("%s set the time to %s%s.", p.name, clockText(target), frozen))
		h.audit(p, "time", "set "+clockText(target))
	default:
		if _, ok := parseHour(strings.Join(args, " ")); ok {
			h.timeCmd(p, append([]string{"set"}, args...)) // "/time noon" works too
			return
		}
		p.notice("Usage: /time   /time set <when>   /time freeze   /time unfreeze")
	}
}

// /weather [clear | rain | auto]
func (h *Hub) weatherCmd(p *Player, args []string) {
	if len(args) == 0 {
		w := h.rec.Meta.Weather
		if w == "" {
			w = "automatic (it rains now and then)"
		} else {
			w = "always " + w + " (set by an admin)"
		}
		p.notice("Weather: " + w + ".")
		return
	}
	if p.deny("weather", "change the weather") {
		return
	}
	var w, says string
	switch strings.ToLower(args[0]) {
	case "clear", "sun", "sunny", "dry":
		w, says = "clear", "cleared the skies"
	case "rain", "rainy", "storm", "wet":
		w, says = "rain", "made it rain"
	case "auto", "automatic", "normal", "reset":
		w, says = "", "put the weather back to normal"
	default:
		p.notice("Usage: /weather clear | rain | auto")
		return
	}
	h.rec.Meta.Weather = w
	h.broadcastClock()
	h.announceSys(p.name + " " + says + ".")
	h.audit(p, "weather", map[bool]string{true: "auto", false: w}[w == ""])
}

// announceSys sends a short server line to everyone.
func (h *Hub) announceSys(text string) {
	for _, o := range h.players {
		o.notice(text)
	}
}
