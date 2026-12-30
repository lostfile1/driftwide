class_name LocalServer
extends Node
## "Play locally": runs a private Driftwide server on this computer and
## tells the game when it's ready to join.
##
## The server program is found next to the game (exported builds), or in the
## project's server/ folder (playing from the editor). If it hasn't been built
## yet and Go is installed, it's built once automatically. The world lives in
## the game's user folder (local_server/: server.json, permissions.json and
## data/), listens only on this computer, and
## the server saves and exits by itself when the game closes (-watch-parent).

signal status(text: String)
signal started(address: String)
signal failed(text: String)

const PORT := 7787             # not 7777, so it never collides with a "real" server
const ADDRESS := "127.0.0.1:7787"
const WAIT := 20.0

var pid := -1
var _waiting := false
var _t := 0.0
var _probe := 0.0
var _build_task := -1
var _updating := false          # rebuilding an older server (it's still there if that fails)
var _build_out := {}


static func base_dir() -> String:
	return OS.get_user_data_dir().path_join("local_server")


static func _exe_name() -> String:
	return "driftwide-server.exe" if OS.get_name() == "Windows" else "driftwide-server"


static func _server_src() -> String:
	return ProjectSettings.globalize_path("res://").path_join("../server").simplify_path()


## Where the server program might be, best first.
static func _candidates() -> Array:
	var out: Array = []
	var exe := _exe_name()
	out.append(OS.get_executable_path().get_base_dir().path_join(exe))
	out.append(_server_src().path_join(exe))
	out.append(base_dir().path_join(exe))
	return out


static func find_binary() -> String:
	for p in _candidates():
		if FileAccess.file_exists(str(p)):
			return str(p)
	return ""


func start() -> void:
	if _waiting or _build_task >= 0:
		return
	if _port_open():
		started.emit(ADDRESS)   # already running from earlier
		return
	var bin := find_binary()
	if bin == "":
		_try_build()
		return
	if _is_stale(bin):
		# the game was updated since the server was built: rebuild it in place
		_updating = true
		_try_build(bin, "Updating the local server to match the game (about a minute)...")
		return
	_launch(bin)


## True when the server's source here is newer than a program we built from
## it (never for one shipped next to the game: there's no source to rebuild).
func _is_stale(bin: String) -> bool:
	if bin == _candidates()[0]:
		return false
	var src := _server_src()
	if not FileAccess.file_exists(src.path_join("main.go")):
		return false
	var built := FileAccess.get_modified_time(bin)
	for fn in DirAccess.get_files_at(src):
		if fn.ends_with(".go") and not fn.ends_with("_test.go") and FileAccess.get_modified_time(src.path_join(fn)) > built:
			return true
	return false


func _launch(bin: String) -> void:
	var cfg := _write_config()
	if cfg == "":
		failed.emit("Couldn't create the local world's folder.")
		return
	pid = OS.create_process(bin, ["-config", cfg, "-watch-parent", str(OS.get_process_id())])
	if pid <= 0:
		pid = -1
		failed.emit("Couldn't start the local server (%s)." % bin)
		return
	_waiting = true
	_t = 0.0
	_probe = 0.0
	status.emit("Starting your private island...")


## A first-time build with Go, if the source is here and Go is installed.
func _try_build(out_path: String = "", message: String = "Building the local server (first time only, about a minute)...") -> void:
	var src := _server_src()
	if not FileAccess.file_exists(src.path_join("main.go")):
		failed.emit("The local server isn't included. Put driftwide-server next to the game, or build it: cd server && go build -o driftwide-server .")
		return
	var out := out_path if out_path != "" else base_dir().path_join(_exe_name())
	DirAccess.make_dir_recursive_absolute(base_dir())
	status.emit(message)
	_build_out = {}
	var res := _build_out
	_build_task = WorkerThreadPool.add_task(func() -> void:
		var lines: Array = []
		res["code"] = OS.execute("go", ["build", "-C", src, "-o", out, "."], lines, true)
		res["log"] = "\n".join(lines), false, "build server")


## Config for the local world. Only fields we care about: the server keeps
## defaults for everything else, and existing files are updated in place.
func _write_config() -> String:
	var dir := base_dir()
	if DirAccess.make_dir_recursive_absolute(dir.path_join("data")) != OK and not DirAccess.dir_exists_absolute(dir.path_join("data")):
		return ""
	var path := dir.path_join("server.json")
	# An island from an older version has a single-level server.json with its
	# admin in it: leave it for the server to convert (it moves the admin to
	# permissions.json), rather than losing that admin.
	if FileAccess.file_exists(path) and not FileAccess.file_exists(dir.path_join("permissions.json")):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary and not parsed.has("server"):
			return path
	# Written fresh every time (the game manages this file; the world and
	# permissions live in data/ and permissions.json). Never re-saved from a
	# parsed copy: Godot would write whole numbers as 4.0, which the server's
	# whole-number settings don't accept.
	var cfg := {
		"server": {"name": "My Island", "motd": "Your private island. Only this computer can join.",
			"listen": ADDRESS, "lan_discovery": false, "max_players": 4},
		"world": {"max_storage_mb": 4096},
		"backups": {"folder": dir.path_join("backups")},
		"advanced": {"data_dir": dir.path_join("data"), "pow_base_bits": 8, "pow_max_bits": 12},
	}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(cfg, "  "))
	f.close()
	return path


func _port_open() -> bool:
	var tcp := StreamPeerTCP.new()
	if tcp.connect_to_host("127.0.0.1", PORT) != OK:
		return false
	var until := Time.get_ticks_msec() + 150
	while Time.get_ticks_msec() < until:
		tcp.poll()
		var st := tcp.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			tcp.disconnect_from_host()
			return true
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			return false
		OS.delay_msec(10)
	tcp.disconnect_from_host()
	return false


func _process(delta: float) -> void:
	if _build_task >= 0 and WorkerThreadPool.is_task_completed(_build_task):
		WorkerThreadPool.wait_for_task_completion(_build_task)
		_build_task = -1
		var bin := find_binary()
		if _updating and int(_build_out.get("code", 1)) != 0 and bin != "":
			# couldn't rebuild (say Go isn't installed): the older server still works
			_updating = false
			status.emit("Couldn't update the local server, so using the older one: the newest pieces won't work there.")
			_launch(bin)
			return
		_updating = false
		if int(_build_out.get("code", 1)) != 0 or bin == "":
			var why := str(_build_out.get("log", "")).strip_edges()
			if why == "" or int(_build_out.get("code", 1)) == -1:
				why = "Go isn't installed (get it from go.dev), or put a built driftwide-server next to the game."
			failed.emit("Couldn't build the local server. " + why.left(300))
			return
		_launch(bin)
	if not _waiting:
		return
	_t += delta
	_probe -= delta
	if _probe <= 0.0:
		_probe = 0.4
		if _port_open():
			_waiting = false
			started.emit(ADDRESS)
			return
		if pid > 0 and not OS.is_process_running(pid):
			_waiting = false
			pid = -1
			failed.emit("The local server stopped while starting. Look in %s for its files." % base_dir())
			return
	if _t > WAIT:
		_waiting = false
		failed.emit("The local server didn't start in time.")


## Stops the local server now (it also stops by itself when the game quits).
func stop() -> void:
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	pid = -1


func _exit_tree() -> void:
	if _build_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_build_task)
