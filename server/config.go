package main

import (
	"encoding/json"
	"os"
	"regexp"
	"strings"
)

// Limits are sent to every client in the welcome message so the client can
// enforce the same rules locally (avatar clamping, build reach, etc.).
type Limits struct {
	AvatarMaxKB       int     `json:"avatar_max_kb"`
	AvatarMaxTris     int     `json:"avatar_max_tris"`
	AvatarMinHeight   float64 `json:"avatar_min_height"`
	AvatarMaxHeight   float64 `json:"avatar_max_height"`
	AvatarMaxWidth    float64 `json:"avatar_max_width"`
	AvatarMaxDepth    float64 `json:"avatar_max_depth"`
	MaxPiecesPerChunk int     `json:"max_pieces_per_chunk"`
	BuildReach        float64 `json:"build_reach"`
	ViewRadius        int     `json:"view_radius"`
	SayRadius         float64 `json:"say_radius"`
	MaxSpeed          float64 `json:"max_speed"`
	PieceTypes        int     `json:"piece_types"`
	Colors            int     `json:"colors"`
	RotSteps          int     `json:"rot_steps"`      // 24 = 15 degree steps
	TextPieces        []int   `json:"text_pieces"`    // piece kinds that carry sign text
	TerrainReach      float64 `json:"terrain_reach"`  // how far away you can sculpt (m)
	BrushMax          int     `json:"brush_max"`      // largest brush radius (m)
	TerrainMinCM      int     `json:"terrain_min_cm"` // deepest dig below natural ground
	TerrainMaxCM      int     `json:"terrain_max_cm"` // highest raise above natural ground
	AllowFlight       bool    `json:"allow_flight"`
	Materials         int     `json:"materials"` // ground paints (0 = natural, 9 = plants cleared)
}

type Config struct {
	ServerName string `json:"server_name"`
	Listen     string `json:"listen"`
	// Address friends use to reach this server from the internet (host or
	// host:port). Used for invite codes; leave empty if you only play on LAN.
	PublicAddress  string `json:"public_address"`
	LANDiscovery   bool   `json:"lan_discovery"`    // answer "servers on your network" searches
	AllowPlotRadio bool   `json:"allow_plot_radio"` // plot owners can set an internet radio station
	DataDir        string `json:"data_dir"`
	ChartedCacheMB int64  `json:"-"` // memory for charted-land groups before old ones are dropped
	StatsLogSec    int    `json:"-"` // a stats line in the log this often (0 = never)
	HistoryDays    int    `json:"-"` // days of edit history kept for /inspect and /rollback
	MOTD           string `json:"motd"`

	// World size. The world is infinite in principle; it only grows while
	// there is storage left. 0 = use all free disk space (minus MinFreeMB).
	MaxStorageMB    int64  `json:"max_storage_mb"`
	MinFreeMB       int64  `json:"min_free_mb"`
	MaxRadiusChunks int64  `json:"max_radius_chunks"` // 0 = no radius limit
	Seed            uint32 `json:"seed"`              // 0 = random, saved on first run
	// How a NEW world is generated: terrain normal | flat | islands | mountains,
	// hills (height x0.2-3), flat_height, rivers, plants (0-3), landmarks.
	// Fixed once the world exists (saved in data/meta.json).
	WorldGen WorldGen `json:"world_gen"`

	// Who can do what lives in its own file (permissions.json by default):
	// admins, roles, chat prefixes, allowlist. See permissions.go.
	Permissions     `json:"-"`
	PermissionsFile string `json:"-"` // as written in server.json (relative to it)
	PermPath        string `json:"-"` // resolved path

	PowBaseBits    int `json:"pow_base_bits"`
	PowMaxBits     int `json:"pow_max_bits"`
	AuthTimeoutSec int `json:"auth_timeout_sec"`
	MaxPlayers     int `json:"max_players"`
	MaxConnsPerIP  int `json:"max_conns_per_ip"`

	InterestRadius int `json:"interest_radius_chunks"`

	// Encryption (on by default; clients pin the server's certificate)
	TLS         bool   `json:"tls"`
	TLSCertFile string `json:"tls_cert_file"`
	TLSKeyFile  string `json:"tls_key_file"`

	// One full day/night cycle, in real minutes. Everyone on the server
	// shares the same clock, so sunsets happen together.
	DayLengthMin float64 `json:"day_length_min"`
	Critters     bool    `json:"critters"`      // birds, fish, shells and flowers for the collection journal
	GardenHours  float64 `json:"garden_hours"`  // real hours a planted garden piece takes to grow fully
	AllowPortals bool    `json:"allow_portals"` // portal pieces that link to other servers
	Voice        bool    `json:"voice"`         // proximity voice chat

	// Plots: players can claim chunks so only they and friends they trust
	// can build there. 0 = unlimited.
	MaxClaimsPerPlayer    int `json:"max_claims_per_player"`
	MaxPiecesPerPlayer    int `json:"max_pieces_per_player"`
	MaxSpotsPerPlayer     int `json:"max_spots_per_player"`
	MaxLandmarksPerPlayer int `json:"max_landmarks_per_player"`
	MaxPhotosPerPlayer    int `json:"max_photos_per_player"`
	MaxEventsPerPlayer    int `json:"max_events_per_player"`

	// Automatic backups of the data folder (0 = off). Backups live outside
	// data_dir, so they don't count against the world's storage limit.
	BackupIntervalMin int    `json:"backup_interval_min"`
	BackupKeep        int    `json:"backup_keep"`
	BackupDir         string `json:"backup_dir"`
	Limits            Limits `json:"limits"`
}

func DefaultConfig() Config {
	return Config{
		ServerName:            "Driftwide Server",
		Listen:                ":7777",
		LANDiscovery:          true,
		WorldGen:              DefaultWorldGen(),
		AllowPlotRadio:        true,
		DataDir:               "data",
		ChartedCacheMB:        64,
		StatsLogSec:           600,
		HistoryDays:           30,
		MOTD:                  "Welcome to Driftwide. The world ends only where the disk does.",
		MaxStorageMB:          0,
		MinFreeMB:             1024,
		MaxRadiusChunks:       0,
		Seed:                  0,
		Permissions:           DefaultPermissions(),
		PermissionsFile:       "permissions.json",
		PowBaseBits:           18,
		PowMaxBits:            24,
		AuthTimeoutSec:        90,
		MaxPlayers:            64,
		MaxConnsPerIP:         4,
		InterestRadius:        8,
		TLS:                   true,
		DayLengthMin:          40,
		Critters:              true,
		MaxClaimsPerPlayer:    64,
		MaxPiecesPerPlayer:    20000,
		MaxSpotsPerPlayer:     10,
		MaxLandmarksPerPlayer: 3,
		MaxPhotosPerPlayer:    30,
		MaxEventsPerPlayer:    2,
		GardenHours:           24,
		AllowPortals:          true,
		Voice:                 true,
		BackupIntervalMin:     60,
		BackupKeep:            6,
		BackupDir:             "backups",
		Limits: Limits{
			AvatarMaxKB:       2048,
			AvatarMaxTris:     12000,
			AvatarMinHeight:   0.6,
			AvatarMaxHeight:   2.4,
			AvatarMaxWidth:    1.4,
			AvatarMaxDepth:    1.2,
			MaxPiecesPerChunk: 400,
			BuildReach:        10,
			ViewRadius:        5,
			SayRadius:         48,
			MaxSpeed:          28,
			PieceTypes:        64,
			Colors:            16,
			RotSteps:          24,
			TextPieces:        []int{45, 46, 56},
			TerrainReach:      30,
			BrushMax:          16,
			TerrainMinCM:      -4000,
			TerrainMaxCM:      6000,
			Materials:         10,
			AllowFlight:       true,
		},
	}
}

// SaveSetting changes one key in a JSON settings file on disk, keeping
// everything else (including keys this version doesn't know) as it was.
// Dots reach into sections: "server.max_players".
func SaveSetting(path, key string, value any) error {
	m := map[string]any{}
	if b, err := os.ReadFile(path); err == nil {
		if err := json.Unmarshal(b, &m); err != nil {
			return err
		}
	}
	parts := strings.Split(key, ".")
	cur := m
	for _, k := range parts[:len(parts)-1] {
		next, ok := cur[k].(map[string]any)
		if !ok {
			next = map[string]any{}
			cur[k] = next
		}
		cur = next
	}
	cur[parts[len(parts)-1]] = value
	return writeJSON(path, m)
}

// short lists of plain values (permission names, fingerprints) stay on one line
var flatList = regexp.MustCompile(`\[\s*\n\s*((?:"(?:[^"\\]|\\.)*"|[-\d.]+)(?:,\s*\n\s*(?:"(?:[^"\\]|\\.)*"|[-\d.]+))*)\s*\n\s*\]`)
var listSep = regexp.MustCompile(`,\s*\n\s*`)

func compactLists(b []byte) []byte {
	return flatList.ReplaceAllFunc(b, func(m []byte) []byte {
		inner := flatList.FindSubmatch(m)[1]
		return append(append([]byte("["), listSep.ReplaceAll(inner, []byte(", "))...), ']')
	})
}

func writeJSON(path string, v any) error {
	out, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	out = compactLists(out)
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, append(out, '\n'), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func (c *Config) isAdmin(fp string) bool   { return hasFP(c.Admins, fp) }
func (c *Config) isAllowed(fp string) bool { return hasFP(c.Allowlist, fp) }

// Fingerprints in config may be the full 64-hex string or any prefix of
// at least 16 characters.
func hasFP(list []string, fp string) bool {
	for _, f := range list {
		if len(f) >= 16 && len(f) <= len(fp) && fp[:len(f)] == f {
			return true
		}
	}
	return false
}
