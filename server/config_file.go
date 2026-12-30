package main

// server.json, in sections:
//
//	server     name, message of the day, address, player limit
//	world      seed, storage, size, day length, generation (new worlds only)
//	players    flight, plot radio, per-player caps, chat radius
//	building   reach and limits for pieces and terrain editing
//	avatars    size and detail limits for custom avatars
//	backups    how often, how many, where
//	permissions_file  admins, roles and prefixes live here (permissions.json)
//	advanced   files, encryption and anti-spam tuning; rarely needs changing
//
// Old single-level server.json files are converted on start-up (the
// original is kept as server.json.old), with admins, roles and prefixes
// moved to permissions.json.

import (
	"encoding/json"
	"errors"
	"log"
	"os"
	"path/filepath"
)

type fileServer struct {
	Name          string `json:"name"`
	MOTD          string `json:"motd"`
	Listen        string `json:"listen"`
	PublicAddress string `json:"public_address"`
	LANDiscovery  bool   `json:"lan_discovery"`
	MaxPlayers    int    `json:"max_players"`
}

type fileWorld struct {
	Seed            uint32   `json:"seed"`
	MaxStorageMB    int64    `json:"max_storage_mb"`
	MinFreeMB       int64    `json:"min_free_mb"`
	MaxRadiusChunks int64    `json:"max_radius_chunks"`
	DayLengthMin    float64  `json:"day_length_min"`
	Critters        bool     `json:"critters"`     // birds, fish, shells, flowers to collect (can change any time)
	GardenHours     float64  `json:"garden_hours"` // real hours for planted saplings, seeds and veggies to grow fully
	Generation      WorldGen `json:"generation"`
}

type filePlayers struct {
	AllowFlight    bool    `json:"allow_flight"`
	AllowPlotRadio bool    `json:"allow_plot_radio"`
	MaxPlots       int     `json:"max_plots"`
	MaxPieces      int     `json:"max_pieces"`
	MaxSpots       int     `json:"max_spots"`
	MaxLandmarks   int     `json:"max_landmarks"` // hidden landmarks each player can make (0 = none)
	MaxPhotos      int     `json:"max_photos"`    // photos each player can keep for postcards and frames (0 = none)
	MaxEvents      int     `json:"max_events"`    // upcoming events each player can post at once (0 = none)
	AllowPortals   bool    `json:"allow_portals"` // portal pieces that send players to other servers
	Voice          bool    `json:"voice"`         // proximity voice chat (push to talk; uses more bandwidth)
	ChatRadius     float64 `json:"chat_radius"`
}

type fileBuilding struct {
	MaxPiecesPerChunk int     `json:"max_pieces_per_chunk"`
	BuildReach        float64 `json:"build_reach"`
	TerrainReach      float64 `json:"terrain_reach"`
	BrushMax          int     `json:"brush_max"`
	TerrainMinCM      int     `json:"terrain_min_cm"`
	TerrainMaxCM      int     `json:"terrain_max_cm"`
}

type fileAvatars struct {
	MaxKB     int     `json:"max_kb"`
	MaxTris   int     `json:"max_tris"`
	MinHeight float64 `json:"min_height"`
	MaxHeight float64 `json:"max_height"`
	MaxWidth  float64 `json:"max_width"`
	MaxDepth  float64 `json:"max_depth"`
}

type fileBackups struct {
	EveryMin int    `json:"every_min"`
	Keep     int    `json:"keep"`
	Folder   string `json:"folder"`
}

type fileAdvanced struct {
	DataDir        string  `json:"data_dir"`
	TLS            bool    `json:"tls"`
	TLSCertFile    string  `json:"tls_cert_file"`
	TLSKeyFile     string  `json:"tls_key_file"`
	PowBaseBits    int     `json:"pow_base_bits"`
	PowMaxBits     int     `json:"pow_max_bits"`
	AuthTimeoutSec int     `json:"auth_timeout_sec"`
	MaxConnsPerIP  int     `json:"max_conns_per_ip"`
	InterestRadius int     `json:"interest_radius_chunks"`
	ViewRadius     int     `json:"view_radius_chunks"`
	MaxSpeed       float64 `json:"max_speed"`
	ChartedCacheMB int64   `json:"charted_cache_mb"`
	StatsLogSec    int     `json:"stats_log_sec"`
	HistoryDays    int     `json:"history_days"`
}

type fileConfig struct {
	Server          fileServer   `json:"server"`
	World           fileWorld    `json:"world"`
	Players         filePlayers  `json:"players"`
	Building        fileBuilding `json:"building"`
	Avatars         fileAvatars  `json:"avatars"`
	Backups         fileBackups  `json:"backups"`
	PermissionsFile string       `json:"permissions_file"`
	Advanced        fileAdvanced `json:"advanced"`
}

func toFile(c Config) fileConfig {
	l := c.Limits
	return fileConfig{
		Server: fileServer{Name: c.ServerName, MOTD: c.MOTD, Listen: c.Listen, PublicAddress: c.PublicAddress,
			LANDiscovery: c.LANDiscovery, MaxPlayers: c.MaxPlayers},
		World: fileWorld{Seed: c.Seed, MaxStorageMB: c.MaxStorageMB, MinFreeMB: c.MinFreeMB,
			MaxRadiusChunks: c.MaxRadiusChunks, DayLengthMin: c.DayLengthMin, Critters: c.Critters, GardenHours: c.GardenHours, Generation: c.WorldGen},
		Players: filePlayers{AllowFlight: l.AllowFlight, AllowPlotRadio: c.AllowPlotRadio, MaxPlots: c.MaxClaimsPerPlayer,
			MaxPieces: c.MaxPiecesPerPlayer, MaxSpots: c.MaxSpotsPerPlayer, MaxLandmarks: c.MaxLandmarksPerPlayer, MaxPhotos: c.MaxPhotosPerPlayer, MaxEvents: c.MaxEventsPerPlayer, AllowPortals: c.AllowPortals, Voice: c.Voice, ChatRadius: l.SayRadius},
		Building: fileBuilding{MaxPiecesPerChunk: l.MaxPiecesPerChunk, BuildReach: l.BuildReach, TerrainReach: l.TerrainReach,
			BrushMax: l.BrushMax, TerrainMinCM: l.TerrainMinCM, TerrainMaxCM: l.TerrainMaxCM},
		Avatars: fileAvatars{MaxKB: l.AvatarMaxKB, MaxTris: l.AvatarMaxTris, MinHeight: l.AvatarMinHeight,
			MaxHeight: l.AvatarMaxHeight, MaxWidth: l.AvatarMaxWidth, MaxDepth: l.AvatarMaxDepth},
		Backups:         fileBackups{EveryMin: c.BackupIntervalMin, Keep: c.BackupKeep, Folder: c.BackupDir},
		PermissionsFile: c.PermissionsFile,
		Advanced: fileAdvanced{DataDir: c.DataDir, TLS: c.TLS, TLSCertFile: c.TLSCertFile, TLSKeyFile: c.TLSKeyFile,
			PowBaseBits: c.PowBaseBits, PowMaxBits: c.PowMaxBits, AuthTimeoutSec: c.AuthTimeoutSec,
			MaxConnsPerIP: c.MaxConnsPerIP, InterestRadius: c.InterestRadius, ViewRadius: l.ViewRadius, MaxSpeed: l.MaxSpeed,
			ChartedCacheMB: c.ChartedCacheMB, StatsLogSec: c.StatsLogSec, HistoryDays: c.HistoryDays},
	}
}

// apply copies the file's settings into c. Game constants (piece types,
// colours, rotation steps, paint materials) aren't in the file: they always
// come from the defaults.
func (f fileConfig) apply(c *Config) {
	c.ServerName, c.MOTD, c.Listen, c.PublicAddress = f.Server.Name, f.Server.MOTD, f.Server.Listen, f.Server.PublicAddress
	c.LANDiscovery, c.MaxPlayers = f.Server.LANDiscovery, f.Server.MaxPlayers
	c.Seed, c.MaxStorageMB, c.MinFreeMB = f.World.Seed, f.World.MaxStorageMB, f.World.MinFreeMB
	c.MaxRadiusChunks, c.DayLengthMin, c.WorldGen = f.World.MaxRadiusChunks, f.World.DayLengthMin, f.World.Generation
	c.Critters = f.World.Critters
	c.Limits.AllowFlight, c.AllowPlotRadio = f.Players.AllowFlight, f.Players.AllowPlotRadio
	c.MaxClaimsPerPlayer, c.MaxPiecesPerPlayer, c.MaxSpotsPerPlayer = f.Players.MaxPlots, f.Players.MaxPieces, f.Players.MaxSpots
	c.MaxLandmarksPerPlayer = f.Players.MaxLandmarks
	c.MaxPhotosPerPlayer = f.Players.MaxPhotos
	c.MaxEventsPerPlayer, c.AllowPortals, c.Voice = f.Players.MaxEvents, f.Players.AllowPortals, f.Players.Voice
	c.GardenHours = f.World.GardenHours
	if c.GardenHours <= 0 {
		c.GardenHours = 24
	}
	c.Limits.SayRadius = f.Players.ChatRadius
	b := f.Building
	c.Limits.MaxPiecesPerChunk, c.Limits.BuildReach, c.Limits.TerrainReach = b.MaxPiecesPerChunk, b.BuildReach, b.TerrainReach
	c.Limits.BrushMax, c.Limits.TerrainMinCM, c.Limits.TerrainMaxCM = b.BrushMax, b.TerrainMinCM, b.TerrainMaxCM
	a := f.Avatars
	c.Limits.AvatarMaxKB, c.Limits.AvatarMaxTris = a.MaxKB, a.MaxTris
	c.Limits.AvatarMinHeight, c.Limits.AvatarMaxHeight, c.Limits.AvatarMaxWidth, c.Limits.AvatarMaxDepth = a.MinHeight, a.MaxHeight, a.MaxWidth, a.MaxDepth
	c.BackupIntervalMin, c.BackupKeep, c.BackupDir = f.Backups.EveryMin, f.Backups.Keep, f.Backups.Folder
	if f.PermissionsFile != "" {
		c.PermissionsFile = f.PermissionsFile
	}
	v := f.Advanced
	c.DataDir, c.TLS, c.TLSCertFile, c.TLSKeyFile = v.DataDir, v.TLS, v.TLSCertFile, v.TLSKeyFile
	c.PowBaseBits, c.PowMaxBits, c.AuthTimeoutSec = v.PowBaseBits, v.PowMaxBits, v.AuthTimeoutSec
	c.MaxConnsPerIP, c.InterestRadius, c.Limits.ViewRadius, c.Limits.MaxSpeed = v.MaxConnsPerIP, v.InterestRadius, v.ViewRadius, v.MaxSpeed
	c.ChartedCacheMB, c.StatsLogSec, c.HistoryDays = v.ChartedCacheMB, v.StatsLogSec, v.HistoryDays
}

// isLegacy: the old single-level layout has top-level keys like
// "server_name" and no "server" section.
func isLegacy(raw map[string]json.RawMessage) bool {
	if _, ok := raw["server"]; ok {
		return false
	}
	for _, k := range []string{"server_name", "listen", "data_dir", "admins", "limits", "motd"} {
		if _, ok := raw[k]; ok {
			return true
		}
	}
	return false
}

// LoadConfig reads server.json (and the permissions file it names),
// creating both with defaults if they don't exist. Missing settings keep
// their defaults.
func LoadConfig(path string) (Config, error) {
	cfg := DefaultConfig()
	b, err := os.ReadFile(path)
	switch {
	case errors.Is(err, os.ErrNotExist):
		if werr := writeJSON(path, toFile(cfg)); werr != nil {
			return cfg, werr
		}
	case err != nil:
		return cfg, err
	default:
		raw := map[string]json.RawMessage{}
		if err := json.Unmarshal(b, &raw); err != nil {
			return cfg, err
		}
		if isLegacy(raw) {
			if err := migrateLegacy(path, b, &cfg); err != nil {
				return cfg, err
			}
		} else {
			f := toFile(cfg)
			if err := json.Unmarshal(b, &f); err != nil {
				return cfg, err
			}
			f.apply(&cfg)
		}
	}
	cfg.PermPath = cfg.PermissionsFile
	if !filepath.IsAbs(cfg.PermPath) {
		cfg.PermPath = filepath.Join(filepath.Dir(path), cfg.PermPath)
	}
	if cfg.Permissions, err = loadPermissions(cfg.PermPath, cfg.Permissions); err != nil {
		return cfg, err
	}
	cfg.normalise()
	return cfg, nil
}

// migrateLegacy converts an old single-level server.json: settings are read
// with the old names, server.json is rewritten in sections (the original is
// kept as .old), and admins/roles/prefixes go to the permissions file.
func migrateLegacy(path string, b []byte, cfg *Config) error {
	if err := json.Unmarshal(b, cfg); err != nil {
		return err
	}
	perms, _, err := parsePermissions(b) // same key names as permissions.json
	if err != nil {
		return err
	}
	cfg.Permissions = perms
	if err := os.WriteFile(path+".old", b, 0o644); err != nil {
		return err
	}
	permPath := cfg.PermissionsFile
	if !filepath.IsAbs(permPath) {
		permPath = filepath.Join(filepath.Dir(path), permPath)
	}
	if _, err := os.Stat(permPath); errors.Is(err, os.ErrNotExist) {
		if err := writeJSON(permPath, toPermFile(perms)); err != nil {
			return err
		}
	}
	if err := writeJSON(path, toFile(*cfg)); err != nil {
		return err
	}
	log.Printf("converted %s to the new layout (sections; admins, roles and prefixes now in %s). The old file is %s.old", path, permPath, path)
	return nil
}

func (cfg *Config) normalise() {
	// game constants: the same for every server, never from a file
	d := DefaultConfig().Limits
	cfg.Limits.PieceTypes, cfg.Limits.Colors, cfg.Limits.RotSteps = d.PieceTypes, d.Colors, d.RotSteps
	cfg.Limits.TextPieces, cfg.Limits.Materials = d.TextPieces, d.Materials
	cfg.fixRoles()
	if cfg.PowMaxBits < cfg.PowBaseBits {
		cfg.PowMaxBits = cfg.PowBaseBits
	}
	if cfg.DayLengthMin < 1 {
		cfg.DayLengthMin = 1
	}
	if cfg.InterestRadius < cfg.Limits.ViewRadius {
		cfg.InterestRadius = cfg.Limits.ViewRadius
	}
	if cfg.ChartedCacheMB < 1 {
		cfg.ChartedCacheMB = 1
	}
	if cfg.Mode != "allowlist" {
		cfg.Mode = "open"
	}
}
