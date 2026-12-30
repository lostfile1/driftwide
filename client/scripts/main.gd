extends Node
## Driftwide client entry point: wires the PS2 render pipeline, world,
## player, networking, avatars and UI together.

const SETTINGS := "user://settings.cfg"
const AVATAR_CACHE := "user://avatars"
const DEFAULT_OPTIONS := {"mouse_sens": 0.004, "invert_y": false, "fov": 70.0, "render_height": 240,
	"wobble": 2, "dither": true, "volume": 80.0, "ambience": 100.0, "minimap": 1,
	"radio_mode": 1, "radio_volume": 70.0, "sfx_volume": 80.0,
	"view_distance": 2, "plant_detail": 0, "voice_volume": 80.0}

var identity := Identity.new()
var net: NetClient
var ui: GameUI
var container: SubViewportContainer
var viewport: SubViewport
var world: World
var player: LocalPlayer
var builder: Builder
var terrain: TerrainTool
var minimap: MiniMap
var lan: LanFinder
var sfx: Sfx
var local_server: LocalServer
var _local_join := []          # [nickname, avatar] waiting for the local server
var _last_join := []           # [address or invite, nickname, avatar, server name] for Reconnect
var radio: PlotRadio
var _plot_radio := ""          # station of the plot you're standing in
var _radio_muted := ""         # station you switched off with /radio
var _radio_told := ""          # station we last told you about (ask mode)
var photo: PhotoMode
var options := {}
var render_height := 240     # PS2-ish render height; the window is a scaled-up copy
var post: ShaderMaterial
var spots: Array = []
var max_players := 0
var spot_markers: SpotMarkers
var interact: Interactive
var photos: Photos
var album: Array = []              # your photo ids on this server
var _photo_n := 0                  # upload numbers, to match photo_ok replies
var _photo_pending := {}           # upload number -> {"to", "note"} ("" to: just keep it)
var fishing: Fishing
var night_life: NightLife
var ziplines: Ziplines
var instruments: Instruments
var voice: VoiceChat
var _voice_on := false            # the server has voice chat switched on
var _came_from := ""              # the server you left through a portal, for /back
var _portal_to := ""              # where a portal trip is heading
var wildlife: Wildlife
var seen: Array = []         # collection journal: species ids you've noted down
var critters_on := true      # the server's "critters" setting
var caught := {}             # fishing: species id -> how many you've caught
var _last_plot := ""
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ProceduralSkyMaterial
var sky: SkyCycle
var audio: AmbientAudio
var _time_base := 0.0
var _time_at := 0
var _time_frozen := false
var _sky_time := 0.0

var welcome := {}
var limits := {}
var role := "member"
var perms := {}              # permission -> true (from the server; "*" = all)
var prefixes := {}           # player id -> role tag shown before their name
var player_roles := {}       # player id -> role name
var server_roles: Array = [] # every role on this server (for the staff menu)
var _menu_t := 0.0
var _perf_t := 0.0
var _worst_frame := 0.0
var _worst_age := 0.0
var my_id := 0
var remotes := {}            # id -> RemotePlayer
var names := {}              # id -> name
var journal: Array = []
var avatar_path := ""
var _avatar_bytes := PackedByteArray()
var _avatar_hash := ""
var _downloads := {}         # hash -> {parts: Array, n: int}
var _avatar_wanted := {}     # hash -> [player ids]
var _discover_cd := 0.0
var _fog_target := Vector2(40, 150)
var _minimap_t := 0.0
var _fog_near := 40.0
var _fog_far := 150.0


func _ready() -> void:
	_setup_input()
	DirAccess.make_dir_recursive_absolute(AVATAR_CACHE)
	identity.load_or_create()
	_setup_render()

	net = NetClient.new()
	add_child(net)
	net.status_changed.connect(func(t: String) -> void: ui.set_status(t))
	net.welcomed.connect(_on_welcome)
	net.message.connect(_on_message)
	net.disconnected.connect(_on_disconnected)
	net.identity_changed.connect(func(addr: String) -> void: ui.show_forget(addr))

	ui = GameUI.new()
	add_child(ui)
	ui.connect_pressed.connect(_on_connect_pressed)
	ui.forget_pressed.connect(func(addr: String) -> void:
		NetClient.forget_server(addr)
		ui.set_status("Forgotten. Connect again to trust the server's current certificate."))
	ui.chat_submitted.connect(func(t: String) -> void:
		var s := t.strip_edges()
		if s == "/radio" or s.begins_with("/radio "):
			_radio_command(s.substr(6).strip_edges().to_lower())
		elif s == "/invite":
			var code := _copy_invite()
			if code != "":
				ui.add_chat("sys", "", "Invite code copied to your clipboard: " + code)
				if _invite_is_lan:
					ui.add_chat("sys", "", "That's your local network address. For friends over the internet, the server owner sets \"public_address\" in server.json.")
			elif net.address == LocalServer.ADDRESS:
				ui.add_chat("sys", "", "Your local island is private to this computer. To play with friends, run the server program (see the README) and share its invite code.")
			else:
				ui.add_chat("sys", "", "This server has no certificate, so share its address instead: " + net.address)
		elif s.begins_with("/bp") and builder:
			# blueprints live on this computer, so they're handled locally
			builder.blueprint_command(s.substr(3).strip_edges().split(" ", false))
		elif s == "/back":
			_go_back()
		else:
			net.send({"t": "chat", "text": t})
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED)
	ui.piece_chosen.connect(func(k: int) -> void:
		if builder:
			builder.select_kind(k)
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED)
	ui.color_chosen.connect(func(i: int) -> void:
		if builder:
			builder.select_color(i))
	ui.text_entered.connect(func(t: String) -> void:
		if builder:
			builder.place_sign(t)
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED)
	ui.settings_changed.connect(func(o: Dictionary) -> void:
		# the menu only knows its own settings: keep the rest (e.g. mini map zoom)
		var merged := options.duplicate()
		merged.merge(o, true)
		_apply_options(merged)
		_save_options())
	ui.resume_pressed.connect(_resume)
	ui.disconnect_pressed.connect(func() -> void:
		ui.hide_pause()
		net.disconnect_now("You left the server."))
	ui.quit_pressed.connect(func() -> void: get_tree().quit())

	minimap = MiniMap.new()
	ui.add_to_hud(minimap)
	minimap.wants_data.connect(func(c: Vector2i, r: int) -> void: net.send({"t": "map_req", "c": [c.x, c.y], "i": r}))
	world.changed.connect(minimap.mark_changed)   # builds and digs refresh the mini map

	photo = PhotoMode.new()
	photo.world = world
	photo.ui = ui
	photo.saved.connect(func(path: String) -> void: ui.add_chat("sys", "", "Saved " + ProjectSettings.globalize_path(path)))
	photo.postcard.connect(func(img: Image) -> void:
		photo.exit()
		ui.postcards.set_meta("img", img)
		ui.postcards.open_send(img))
	add_child(photo)

	photos = Photos.new()
	photos.net = net
	add_child(photos)
	photos.loaded.connect(func(_id: String) -> void: ui.postcards._refresh_textures())
	ui.postcards.send.connect(func(to: String, note: String) -> void: _upload_photo(to, note))
	ui.postcards.keep.connect(func() -> void: _upload_photo("", ""))
	ui.postcards.frame_pick.connect(_on_frame_pick)
	ui.visitors.book_sign.connect(func(c: Array, id: int, text: String) -> void:
		net.send({"t": "gb_sign", "c": c, "id": id, "text": text}))
	ui.visitors.book_clear.connect(func(c: Array, id: int) -> void:
		net.send({"t": "gb_clear", "c": c, "id": id}))
	ui.visitors.travel.connect(_portal_travel)

	sfx = Sfx.new()
	add_child(sfx)
	radio = PlotRadio.new()
	add_child(radio)
	radio.status.connect(func(t: String) -> void:
		if t != "" and ui:
			ui.add_chat("sys", "", "Radio: " + t))
	local_server = LocalServer.new()
	add_child(local_server)
	local_server.status.connect(func(t: String) -> void: ui.set_status(t))
	local_server.failed.connect(func(t: String) -> void: ui.set_status(t))
	local_server.started.connect(func(addr: String) -> void:
		if _local_join.size() == 2:
			_on_connect_pressed(addr, str(_local_join[0]), str(_local_join[1])))
	ui.local_pressed.connect(func(n: String, av: String) -> void:
		_local_join = [n, av]
		local_server.start())
	lan = LanFinder.new()
	add_child(lan)
	lan.found.connect(func(list: Array) -> void: ui.set_lan(list))
	ui.menu_command.connect(func(text: String) -> void: net.send({"t": "chat", "text": text}))
	ui.travel_spot.connect(func(id: int) -> void:
		net.send({"t": "travel", "id": id})
		_resume())
	ui.export_key.connect(func(path: String) -> void:
		var err := identity.export_to(path)
		ui.set_status(err if err != "" else "Key saved to %s. Anyone with that file can play as you, so keep it private." % path))
	ui.import_key.connect(func(path: String) -> void:
		var err := identity.import_from(path)
		if err != "":
			ui.set_status(err)
			return
		_show_title()
		ui.set_status("You're now using the saved key (%s...). Your previous key was backed up in the game's user folder." % identity.fp_hex.left(12)))
	ui.reconnect_pressed.connect(func() -> void:
		if _last_join.size() != 4:
			return
		if str(_last_join[0]) == LocalServer.ADDRESS:
			_local_join = [_last_join[1], _last_join[2]]
			local_server.start()
		else:
			_on_connect_pressed(str(_last_join[0]), str(_last_join[1]), str(_last_join[2])))
	ui.remove_server.connect(func(addr: String) -> void:
		ServerList.remove(addr)
		ui.set_saved(ServerList.entries()))
	ui.invite_pressed.connect(func() -> void:
		var code := _copy_invite()
		if code != "":
			ui.toast("Invite code copied")
		elif net.address == LocalServer.ADDRESS:
			ui.toast("Your local island is private.\nRun the server program to host friends.")
		else:
			ui.toast("No invite code for this server"))
	_show_title()
	get_viewport().size_changed.connect(_fit_viewport)
	_apply_options(_load_options())


# ------------------------------------------------------------ setup

func _setup_input() -> void:
	var keys := {
		"move_forward": [KEY_W, KEY_UP], "move_back": [KEY_S, KEY_DOWN], "move_left": [KEY_A, KEY_LEFT],
		"move_right": [KEY_D, KEY_RIGHT], "jump": [KEY_SPACE], "sprint": [KEY_SHIFT], "dive": [KEY_CTRL],
		"build_toggle": [KEY_B], "next_piece": [KEY_E], "prev_piece": [KEY_Q], "rotate_piece": [KEY_R],
		"color_piece": [KEY_C], "chat": [KEY_T, KEY_ENTER], "players": [KEY_TAB], "journal": [KEY_J],
		"help": [KEY_F1], "emote_wave": [KEY_1], "emote_dance": [KEY_2], "emote_sit": [KEY_3], "face_happy": [KEY_4], "face_angry": [KEY_5], "face_surprised": [KEY_6], "use": [KEY_F],
		"camera_toggle": [KEY_V], "command": [KEY_SLASH],
		"grid_cycle": [KEY_N], "build_raise": [KEY_PAGEUP], "build_lower": [KEY_PAGEDOWN], "undo": [KEY_Z],
		"tool_paint": [KEY_P], "tool_select": [KEY_K], "tool_paste": [KEY_L], "catalog": [KEY_G],
		"terrain_toggle": [KEY_H], "clear_brush": [KEY_X], "map": [KEY_M], "plot_panel": [KEY_O], "perf_overlay": [KEY_F3], "coords": [KEY_F4], "talk": [KEY_Y], "photo": [KEY_F2], "screenshot": [KEY_F12],
	}
	for action in keys:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for k in keys[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)
	for pair in [["place", MOUSE_BUTTON_LEFT], ["remove", MOUSE_BUTTON_RIGHT], ["pick_piece", MOUSE_BUTTON_MIDDLE]]:
		if not InputMap.has_action(pair[0]):
			InputMap.add_action(pair[0])
		var mb := InputEventMouseButton.new()
		mb.button_index = pair[1]
		InputMap.action_add_event(pair[0], mb)


func _setup_render() -> void:
	# 3D renders into a small SubViewport that is scaled up with nearest
	# filtering and run through the PS2 post shader (15-bit colour + dither)
	container = SubViewportContainer.new()
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	post = ShaderMaterial.new()
	post.shader = preload("res://shaders/ps2_post.gdshader")
	container.material = post
	add_child(container)
	viewport = SubViewport.new()
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.handle_input_locally = false
	viewport.audio_listener_enable_3d = true
	container.add_child(viewport)

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky_res := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sky_mat = sm
	sm.sky_top_color = Color(0.18, 0.5, 0.92)
	sm.sky_horizon_color = Color(0.62, 0.82, 0.88)
	sm.ground_horizon_color = Color(0.62, 0.82, 0.88)
	sm.ground_bottom_color = Color(0.1, 0.35, 0.5)
	sm.sun_angle_max = 20.0
	sky_res.sky_material = sm
	env.sky = sky_res
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.7)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)

	sun = DirectionalLight3D.new()
	sun.light_color = Color(1.0, 0.92, 0.78)
	sun.light_energy = 1.1
	sun.rotation_degrees = Vector3(-50, -35, 0)
	sun.shadow_enabled = false   # PS2 games mostly faked shadows
	viewport.add_child(sun)

	world = World.new()
	world.name = "World"
	viewport.add_child(world)
	ziplines = Ziplines.new()
	ziplines.world = world
	world.add_child(ziplines)
	voice = VoiceChat.new()
	voice.ui = ui
	voice.players_ref = func() -> Dictionary: return remotes
	add_child(voice)
	spot_markers = SpotMarkers.new()
	spot_markers.world = world
	world.add_child(spot_markers)
	sky = SkyCycle.new()
	add_child(sky)
	sky.setup(sun, env, sky_mat, world)
	audio = AmbientAudio.new()
	add_child(audio)
	_set_fog(Color(0.62, 0.82, 0.88), 40.0, 150.0)


func _fit_viewport() -> void:
	var h := get_viewport().get_visible_rect().size.y
	container.stretch_shrink = maxi(1, int(round(h / render_height)))
	# vertex wobble: off, subtle (snap to twice the resolution) or classic
	var w := int(options.get("wobble", 2))
	RenderingServer.global_shader_parameter_set("ps2_snap", 0.0 if w == 0 else float(render_height) * (2.0 if w == 1 else 1.0))


# ------------------------------------------------------------ options

func _load_options() -> Dictionary:
	var o := DEFAULT_OPTIONS.duplicate()
	var cf := ConfigFile.new()
	if cf.load(SETTINGS) == OK:
		for k in DEFAULT_OPTIONS:
			o[k] = cf.get_value("options", k, DEFAULT_OPTIONS[k])
	return o


func _apply_options(o: Dictionary) -> void:
	options = o
	render_height = int(o.get("render_height", 240))
	_fit_viewport()
	var dither := bool(o.get("dither", true))
	post.set_shader_parameter("dither_amount", 1.0 if dither else 0.0)
	post.set_shader_parameter("levels", 32.0 if dither else 256.0)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(float(o.get("volume", 80.0)) / 100.0, 0.0001)))
	if minimap:
		minimap.set_zoom(int(o.get("minimap", 1)))
	ui.show_coords(bool(o.get("coords", false)))
	if radio:
		radio.volume = float(o.get("radio_volume", 70.0)) / 100.0
	if voice:
		voice.volume = float(o.get("voice_volume", 80.0)) / 100.0
	if sfx:
		sfx.volume = float(o.get("sfx_volume", 80.0)) / 100.0
	if world and world.gen:
		world.set_view_distance(int(o.get("view_distance", 2)))
		world.set_plant_detail([1.0, 0.5, 0.2][clampi(int(o.get("plant_detail", 0)), 0, 2)])
	if audio:
		audio.master = 0.6 * float(o.get("ambience", 100.0)) / 100.0
	if player:
		player.mouse_sens = float(o.get("mouse_sens", 0.004))
		player.invert_y = bool(o.get("invert_y", false))
		player.camera.fov = float(o.get("fov", 70.0))


## Where you are in world metres: the same numbers /goto takes (x east,
## z south, y up). Chunk times 32 plus the spot inside it, in floats wide
## enough for the whole world.
func _world_pos() -> Vector3:
	var cl := player.current_chunk()
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	return Vector3(float(c.x) * 32.0 + lp.x, lp.y, float(c.y) * 32.0 + lp.z)


## Upload the photo just taken (as a small JPEG); when the server answers
## with its id, send it as a postcard (or just keep it in the album).
func _upload_photo(to: String, note: String) -> void:
	var img: Image = ui.postcards.get_meta("img", null)
	if img == null:
		return
	var b64 := Photos.to_jpeg_b64(img)
	if b64 == "":
		ui.toast("That photo is too big to send.")
		return
	_photo_n += 1
	_photo_pending[_photo_n] = {"to": to, "note": note}
	net.send({"t": "photo_up", "img": b64, "n": _photo_n})
	ui.toast("Sending your postcard..." if to != "" else "Saving to your album...")


## A Photo Frame's new picture, chosen in the picker.
func _on_frame_pick(photo_id: String) -> void:
	var target = ui.postcards.get_meta("frame", null)
	if target is Array and (target as Array).size() == 3:
		net.send({"t": "frame", "c": [int(target[0]), int(target[1])], "id": int(target[2]), "photo": photo_id})


func _save_options() -> void:
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	for k in options:
		cf.set_value("options", k, options[k])
	cf.save(SETTINGS)


func _set_fog(col: Color, near: float, far: float) -> void:
	RenderingServer.global_shader_parameter_set("ps2_fog_color", col)
	RenderingServer.global_shader_parameter_set("ps2_fog_near", near)
	RenderingServer.global_shader_parameter_set("ps2_fog_far", far)


# ------------------------------------------------------------ settings

func _load_settings() -> Dictionary:
	var cf := ConfigFile.new()
	if cf.load(SETTINGS) != OK:
		return {}
	return {"address": cf.get_value("net", "address", "127.0.0.1:7777"), "name": cf.get_value("net", "name", "Islander"),
		"avatar": cf.get_value("net", "avatar", "")}


func _save_settings(address: String, n: String, av: String) -> void:
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	cf.set_value("net", "address", address)
	cf.set_value("net", "name", n)
	cf.set_value("net", "avatar", av)
	cf.save(SETTINGS)


# ------------------------------------------------------------ connection

func _on_connect_pressed(address: String, n: String, av: String) -> void:
	ui.show_reconnect("")
	_last_join = [address, n, av, address]
	# an invite code (pasted, or from the server lists) brings the server's
	# certificate fingerprint, so the first connection is verified too
	var fp := ""
	var inv := ServerList.parse_invite(address)
	if not inv.is_empty():
		address = str(inv["address"])
		fp = str(inv["fp"])
	elif address.strip_edges().to_lower().begins_with(ServerList.SCHEME):
		ui.set_status("That invite code looks damaged. Copy the whole thing, starting with driftwide://")
		return
	else:
		var saved := ServerList.find(address)
		fp = str(saved.get("fp", ""))
	address = address.strip_edges()
	# the local island isn't saved as "last server", so the address box keeps yours
	_save_settings(str(_load_settings().get("address", "")) if address == LocalServer.ADDRESS else address, n, av)
	avatar_path = av
	_avatar_bytes = PackedByteArray()
	_avatar_hash = ""
	if av != "":
		if not FileAccess.file_exists(av):
			ui.set_status("Avatar file not found.")
			return
		_avatar_bytes = FileAccess.get_file_as_bytes(av)
		_avatar_hash = _sha256_hex(_avatar_bytes)
	net.connect_to(address if address != "" else "127.0.0.1:7777", n, identity, fp)


func _on_welcome(msg: Dictionary) -> void:
	welcome = msg
	if _last_join.size() == 4:
		_last_join[3] = str(msg.get("server", _last_join[3]))
	lan.scanning = false
	if net.address != LocalServer.ADDRESS:
		ServerList.remember(net.address, str(msg.get("server", "")), NetClient.cert_fp(NetClient.pinned_cert(net.address)))
	limits = msg.get("limits", {})
	my_id = int(msg["id"])
	names = {my_id: str(msg["name"])}
	prefixes = {my_id: [str(msg.get("pre", "")), str(msg.get("pc", ""))]}
	player_roles = {my_id: str(msg.get("role", ""))}
	var sr = msg.get("roles", [])
	server_roles = sr if sr is Array else []
	journal = msg.get("journal", [])
	var sn = msg.get("seen", [])
	seen = sn if sn is Array else []
	critters_on = bool(msg.get("critters", true))
	var cg = msg.get("caught", {})
	caught = cg if cg is Dictionary else {}
	album = msg.get("album", [])
	ui.postcards.album = album
	ui.postcards.cards = msg.get("postcards", [])
	ui.postcards.fill_inbox()
	Garden.sync(float(msg.get("now", 0)))
	Garden.grow_secs = float(msg.get("grow_secs", 86400))
	if int(limits.get("piece_types", Pieces.count())) < Pieces.count():
		ui.add_chat("sys", "", "This server runs an older version of Driftwide than your game, so the newest pieces and features may not work here.")
	var evs = msg.get("events", [])
	ui.set_events(evs if evs is Array else [])
	_voice_on = bool(msg.get("voice", false))
	_set_pet.call_deferred(my_id, str(msg.get("pet", "")))
	if _portal_to != "":
		ui.add_chat("sys", "", "You stepped through a portal from %s. Type /back to return." % _came_from)
		_portal_to = ""
	world.clear_all()
	world.origin = Vector2i.ZERO
	world.setup(int(msg["seed"]), net, int(limits.get("view_radius", 5)))
	var wg = msg.get("world_gen", {})
	world.gen.configure(wg if wg is Dictionary else {})
	sky.world_seed = int(msg["seed"])
	sky.day_len = maxf(60.0, float(msg.get("day_len", 2400.0)))
	_time_frozen = false   # (older servers don't send these)
	sky.weather = ""
	_sync_clock(float(msg.get("time", 0.0)), msg)
	_sky_time = world_time()

	if player:
		player.queue_free()
	player = LocalPlayer.new()
	player.name = "Me"
	player.world = world
	player.net = net
	world.add_child(player)
	player.avatar.build_default(int(msg.get("color", 0)))
	player.blackout.connect(func() -> void: net.send({"t": "blackout"}))
	player.allow_flight = bool(limits.get("allow_flight", true))
	photo.player = player
	spots = msg.get("spots", [])
	minimap.reset()
	minimap.gen = world.gen
	minimap.spots = spots
	minimap.landmarks = journal
	spot_markers.set_spots(spots)
	_last_plot = ""
	max_players = int(msg.get("max_players", 0))
	_apply_options(options)
	player.entered_uncharted.connect(_on_uncharted)

	if builder:
		builder.queue_free()
	builder = Builder.new()
	builder.player = player
	builder.world = world
	builder.net = net
	builder.my_id = my_id
	builder.reach = float(limits.get("build_reach", 10.0))
	builder.changed.connect(_refresh_mode_label)
	builder.ask_text.connect(func(title: String) -> void:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		ui.ask_text(title))
	builder.say.connect(func(t: String) -> void: ui.add_chat("sys", "", t))
	add_child(builder)

	if terrain:
		terrain.queue_free()
	terrain = TerrainTool.new()
	terrain.player = player
	terrain.world = world
	terrain.net = net
	terrain.setup_limits(limits)
	terrain.changed.connect(_refresh_mode_label)
	terrain.say.connect(func(t: String) -> void: ui.add_chat("sys", "", t))
	add_child(terrain)

	if interact:
		interact.queue_free()
	interact = Interactive.new()
	interact.world = world
	interact.player = player
	interact.net = net
	interact.ui = ui
	interact.sky = sky
	interact.my_id = my_id
	interact.ziplines = ziplines
	if instruments:
		instruments.queue_free()
	instruments = Instruments.new()
	instruments.world = world
	instruments.player = player
	instruments.net = net
	instruments.ui = ui
	instruments.players_ref = func() -> Dictionary: return remotes
	add_child(instruments)
	interact.instruments = instruments
	voice.net = net
	voice.player = player
	if wildlife:
		wildlife.clear()
		wildlife.queue_free()
	wildlife = Wildlife.new()
	wildlife.world = world
	wildlife.player = player
	wildlife.net = net
	wildlife.sky = sky
	for id in seen:
		wildlife.seen[str(id)] = true
	wildlife.active = critters_on
	add_child(wildlife)
	interact.wildlife = wildlife
	if fishing:
		fishing.queue_free()
	fishing = Fishing.new()
	fishing.world = world
	fishing.player = player
	fishing.net = net
	fishing.ui = ui
	fishing.wildlife = wildlife
	add_child(fishing)
	if night_life:
		night_life.queue_free()
	night_life = NightLife.new()
	night_life.world = world
	night_life.player = player
	night_life.sky = sky
	world.add_child(night_life)
	interact.fishing = fishing
	add_child(interact)
	# older servers send no permissions: treat that as "can do everything"
	_set_perms(str(msg.get("role", "member")), msg.get("perms", ["*"]), false)

	var sp: Dictionary = msg["spawn"]
	var sc: Array = sp["c"]
	var spp: Array = sp["p"]
	player.teleport(Vector2i(int(sc[0]), int(sc[1])), Vector3(float(spp[0]), float(spp[1]), float(spp[2])))

	ui.show_hud(str(msg.get("server", "Driftwide")))
	ui.add_chat("event", "", str(msg.get("motd", "")))
	ui.add_chat("sys", "", "Press F1 for controls. Your name here: " + str(msg["name"]))
	ui.set_journal(journal)
	ui.set_collection(seen, critters_on, caught)
	_refresh_players()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	# custom avatar: show it locally, upload it if the server lacks it
	if _avatar_bytes.size() > 0 and not can("avatar"):
		ui.add_chat("sys", "", "Your role (%s) can't use a custom avatar here." % role)
	elif _avatar_bytes.size() > 0:
		var err := player.avatar.load_glb(_avatar_bytes, limits)
		if err != "":
			ui.add_chat("sys", "", "Your avatar was not used: " + err)
		else:
			_cache_avatar(_avatar_hash, _avatar_bytes)
			net.send({"t": "avatar_begin", "hash": _avatar_hash, "size": _avatar_bytes.size()})
	elif str(msg.get("avatar", "")) != "":
		_want_avatar(str(msg["avatar"]), my_id)


## Step through a portal: leave this server and join the one it points at,
## with the same key, name and avatar.
func _portal_travel(address: String) -> void:
	if _last_join.size() != 4 or address.strip_edges() == "":
		return
	var from := net.address
	var nick := str(_last_join[1])
	var av := str(_last_join[2])
	_portal_to = address
	_came_from = from
	net.disconnect_now("Travelling through a portal to %s..." % address)
	_on_connect_pressed.call_deferred(address, nick, av)


## /back: return to the server you came from through a portal.
func _go_back() -> void:
	if _came_from == "" or _last_join.size() != 4:
		ui.add_chat("sys", "", "/back takes you to the server you came from through a portal, and you haven't used one yet.")
		return
	var to := _came_from
	_came_from = net.address
	_portal_to = to
	var nick := str(_last_join[1])
	var av := str(_last_join[2])
	net.disconnect_now("Going back to %s..." % to)
	_on_connect_pressed.call_deferred(to, nick, av)


func _on_disconnected(reason: String) -> void:
	var was_playing := player != null
	if not was_playing:
		_portal_to = ""   # a portal trip that didn't get there
	ui.visitors.close()
	ui.set_events([])
	voice.clear()
	voice.allowed = false
	radio.stop()
	sky.lock_hour = -1.0
	_plot_radio = ""
	_radio_muted = ""
	_radio_told = ""
	if photo.active:
		photo.exit()
	ui.hide_pause()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	audio.ocean = 0.0
	audio.wind = 0.0
	audio.rain = 0.0
	audio.birds = 0.0
	audio.crickets = 0.0
	sky.rain_fx.emitting = false
	for id in remotes:
		remotes[id].queue_free()
	remotes.clear()
	if player:
		player.queue_free()
		player = null
	if builder:
		builder.queue_free()
		builder = null
	if interact:
		interact.queue_free()
		interact = null
	if fishing:
		fishing.queue_free()
		fishing = null
	if night_life:
		night_life.queue_free()
		night_life = null
	NightLife.night = 0.0
	if wildlife:
		wildlife.clear()
		wildlife.queue_free()
		wildlife = null
	ui.set_use_hint("")
	if terrain:
		terrain.queue_free()
		terrain = null
	world.clear_all()
	spot_markers.set_spots([])
	if ui.plot_panel:
		ui.plot_panel.visible = false
	_show_title()
	ui.set_status(reason)
	# a dropped connection (not one you chose) gets a Reconnect button
	if was_playing and reason != "You left the server." and _last_join.size() == 4:
		ui.show_reconnect(str(_last_join[3]))


# ------------------------------------------------------------ messages

func _on_message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"chunk": world.on_chunk(msg)
		"piece":
			world.on_piece(msg)
			if builder:
				builder.on_piece(msg)
			_piece_sound(msg, "place")
		"repaint": world.on_repaint(msg)
		"pstate":
			world.on_pstate(msg)
			if interact:
				interact.on_state(msg)
		"terrain": world.on_terrain(msg)
		"claim":
			world.on_claim(msg)
			var cc: Array = msg.get("c", [0, 0])
			if ui.plot_panel:
				ui.plot_panel.refresh(Vector2i(int(cc[0]), int(cc[1])), msg.get("claim"))
		"unpiece":
			world.on_unpiece(msg)
			_piece_sound(msg, "remove")
		"slow": world.backoff()
		"states": _on_states(msg["s"])
		"players":
			for p in msg["list"]:
				_add_remote(p)
		"join": _add_remote(msg)
		"leave":
			var id := int(msg["id"])
			if remotes.has(id):
				remotes[id].queue_free()
				remotes.erase(id)
			names.erase(id)
			prefixes.erase(id)
			player_roles.erase(id)
			_refresh_players()
		"rename":
			var id := int(msg["id"])
			names[id] = str(msg["name"])
			if remotes.has(id):
				remotes[id].set_display_name(names[id])
			_refresh_players()
		"chat":
			var kind := str(msg.get("k", "sys"))
			ui.add_chat(kind, str(msg.get("from", "")), str(msg.get("text", "")), str(msg.get("pre", "")), str(msg.get("pc", "")))
			var sid := int(msg.get("id", 0))
			if kind == "say" and remotes.has(sid):
				remotes[sid].say(str(msg["text"]))
			if kind == "event":
				ui.toast(str(msg.get("text", "")))
				audio.chime()
			elif kind == "whisper":
				audio.blip()
		"teleport":
			var c: Array = msg["c"]
			var p: Array = msg["p"]
			player.teleport(Vector2i(int(c[0]), int(c[1])), Vector3(float(p[0]), float(p[1]), float(p[2])))
		"photo":
			photos.on_photo(msg)
		"photo_ok":
			album = msg.get("album", album)
			ui.postcards.album = album
			var job: Dictionary = _photo_pending.get(int(msg.get("n", 0)), {})
			_photo_pending.erase(int(msg.get("n", 0)))
			if str(job.get("to", "")) != "":
				net.send({"t": "postcard", "photo": str(msg.get("photo", "")), "to": job["to"], "note": job.get("note", "")})
			else:
				ui.toast("Kept in your album. Put it on a Photo Frame (build menu, Signs), then press F on the frame.")
		"album":
			album = msg.get("album", [])
			ui.postcards.album = album
		"postcard":
			var card: Dictionary = msg.get("card", {})
			ui.postcards.add_card(card)
			ui.toast("A postcard from %s!  (Esc, then Postcards)" % str(card.get("from", "someone")))
			audio.chime()
		"frame":
			world.on_frame(msg)
		"caught":
			if fishing:
				fishing.on_caught(msg)
			var cid := str(msg.get("sp", ""))
			caught[cid] = int(msg.get("count", int(caught.get(cid, 0)) + 1))
			ui.set_collection(seen, critters_on, caught)
			if bool(msg.get("new", false)) and not seen.has(cid):
				seen.append(cid)
				if wildlife:
					wildlife.seen[cid] = true
				ui.set_collection(seen, critters_on, caught)
			audio.chime()
		"critters":
			critters_on = bool(msg.get("on", true))
			if wildlife:
				wildlife.active = critters_on
			ui.set_collection(seen, critters_on, caught)
		"spotted":
			var id := str(msg.get("sp", ""))
			if not seen.has(id):
				seen.append(id)
			if wildlife:
				wildlife.seen[id] = true
			ui.set_collection(seen, critters_on, caught)
			ui.toast("New in your journal: %s  (%d of %d)" % [str(Wildlife.info(id).get("name", id)), int(msg.get("n", seen.size())), int(msg.get("of", Wildlife.SPECIES.size()))])
			audio.chime()
		"journal_add":
			var e: Dictionary = msg["entry"]
			journal.append(e)
			ui.set_journal(journal)
			if bool(msg.get("quiet", false)):
				pass   # your own new landmark: the server already said so in chat
			elif str(e.get("type", "")) == "made":
				ui.toast("You found a hidden landmark: %s, made by %s" % [str(e.get("name", "")), str(e.get("made_by", ""))])
				audio.chime()
			else:
				ui.toast("Discovered: " + str(e.get("name", "")))
				audio.chime()
		"grow":
			world.on_grow(msg)
			if interact:
				interact.on_grow(msg)
		"grown":
			if interact:
				interact.on_grow(msg)
		"guestbook": ui.visitors.show_guestbook(msg)
		"events":
			Garden.sync(float(msg.get("now", 0)))
			var evs = msg.get("list", [])
			ui.set_events(evs if evs is Array else [])
		"blueprint":
			if builder:
				builder.receive_blueprint(msg)
		"note":
			if instruments:
				instruments.on_note(msg)
		"voice": voice.on_voice(msg)
		"pet": _set_pet(int(msg.get("id", 0)), str(msg.get("sp", "")))
		"journal_remove":
			var key := str(msg.get("key", ""))
			journal = journal.filter(func(x: Dictionary) -> bool: return str(x.get("key", "")) != key)
			ui.set_journal(journal)
		"avatar":
			var id := int(msg["id"])
			if id != my_id:
				_want_avatar(str(msg["hash"]), id)
		"avatar_send": _upload_avatar()
		"avatar_ok": ui.add_chat("sys", "", "Your avatar is live on this server.")
		"avatar_data": _on_avatar_data(msg)
		"spots":
			spots = msg.get("list", [])
			minimap.spots = spots
			spot_markers.set_spots(spots)
		"map": minimap.on_map_data(msg)
		"role":
			prefixes[int(msg.get("id", 0))] = [str(msg.get("pre", "")), str(msg.get("pc", ""))]
			player_roles[int(msg.get("id", 0))] = str(msg.get("role", ""))
			_refresh_players()
		"perms":
			_set_perms(str(msg.get("role", role)), msg.get("perms", []), true)
		"maxplayers":
			max_players = int(msg.get("n", 0))
			_refresh_players()
		"pong": _sync_clock(float(msg.get("time", world_time())), msg)
		"clock": _sync_clock(float(msg.get("time", world_time())), msg)


func can(perm: String) -> bool:
	return perms.has("*") or perms.has(perm)


func _allowed(perm: String, what: String) -> bool:
	if can(perm):
		return true
	ui.toast("Your role (%s) can't %s on this server." % [role, what])
	return false


func _set_perms(new_role: String, list: Array, announce: bool) -> void:
	var was := role
	role = new_role
	perms = {}
	for p in list:
		perms[str(p)] = true
	voice.allowed = _voice_on and can("chat")
	if player:
		player.allow_flight = bool(limits.get("allow_flight", true)) and can("fly")
	# switch off any tool the new role doesn't allow
	if builder and builder.active and not can("build"):
		builder.toggle()
	if terrain and terrain.active and not can("terrain"):
		terrain.toggle()
	_refresh_mode_label()
	if announce and was != role:
		ui.toast("You're now a %s on this server." % role)


## Your own builds always make a sound; other people's only when they're near.
func _piece_sound(msg: Dictionary, clip: String) -> void:
	if int(msg.get("by", 0)) == my_id:
		Sfx.play(clip)
		return
	var cc: Array = msg.get("c", [0, 0])
	var pos := Vector3(16, 0, 16)
	var pc = msg.get("piece")
	if pc is Dictionary:
		var pp: Array = pc.get("p", [16, 0, 16])
		pos = Vector3(float(pp[0]), float(pp[1]), float(pp[2]))
	var at := world.chunk_to_local(Vector2i(int(cc[0]), int(cc[1])), pos)
	var d := at.distance_to(player.position)
	if d < 24.0:
		Sfx.play(clip, -6.0 - d * 0.6)


## F3: frame rate, frame time (and the worst frame lately: that's stutter),
## chunk work and draw calls.
func _update_perf(delta: float) -> void:
	_worst_age += delta
	if delta > _worst_frame or _worst_age > 3.0:
		_worst_frame = delta
		_worst_age = 0.0
	if not ui.perf_visible:
		return
	_perf_t -= delta
	if _perf_t > 0.0:
		return
	_perf_t = 0.25
	var fps := Engine.get_frames_per_second()
	var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	ui.set_perf("%d fps  ·  %.1f ms  (worst %.0f ms)  ·  %d chunks, %d building  ·  %d draw calls  ·  view %d" % [
		fps, 1000.0 / maxf(float(fps), 1.0), _worst_frame * 1000.0, world.chunks.size(), world.jobs_running(), draws, world.view_radius])


func _refresh_menu() -> void:
	if player == null:
		return
	var list: Array = []
	for id in names:
		var pre: Array = prefixes.get(id, ["", ""])
		list.append({"id": id, "name": str(names[id]), "pre": str(pre[0]), "pc": str(pre[1]),
			"role": str(player_roles.get(id, "")), "me": id == my_id})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).to_lower() < str(b["name"]).to_lower())
	var here := player.current_chunk()
	ui.set_menu_data(spots, here[0], here[1], str(names.get(my_id, "")), list, server_roles, can)


func _update_radio(want: String) -> void:
	_plot_radio = want
	if want == "":
		radio.stop()
		_radio_told = ""
		return
	var mode := int(options.get("radio_mode", 1))
	var host := str(PlotRadio.parse_url(want).get("host", ""))
	if mode == 0 or want == _radio_muted or host == "":
		radio.stop()
	elif mode == 2 or _radio_hosts().has(host):
		radio.play(want)
	else:
		radio.stop()
		if _radio_told != want:
			_radio_told = want
			ui.toast("This plot has a radio station\nType /radio to listen")
			ui.add_chat("sys", "", "This plot plays radio from %s. Type /radio to listen (your game will connect to that site). Change this in Esc → Plot radio." % host)


func _radio_hosts() -> Array:
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	return cf.get_value("radio", "approved", [])


func _radio_command(arg: String) -> void:
	var host := str(PlotRadio.parse_url(_plot_radio).get("host", ""))
	var turn_on := arg == "on" or (arg == "" and radio.url == "")
	if not turn_on:
		if radio.url != "" or _plot_radio != "":
			_radio_muted = _plot_radio
			radio.stop()
			ui.add_chat("sys", "", "Radio off for this station. /radio turns it back on.")
		else:
			ui.add_chat("sys", "", "No radio is playing.")
		return
	if _plot_radio == "" or host == "":
		ui.add_chat("sys", "", "There's no radio here. Plot owners set one with /plot set radio <MP3 stream URL>.")
		return
	if int(options.get("radio_mode", 1)) == 0:
		ui.add_chat("sys", "", "Plot radio is off in your settings (Esc → Plot radio).")
		return
	_radio_muted = ""
	var hosts := _radio_hosts()
	if not hosts.has(host):
		hosts.append(host)
		var cf := ConfigFile.new()
		cf.load(SETTINGS)
		cf.set_value("radio", "approved", hosts)
		cf.save(SETTINGS)
	radio.play(_plot_radio, true)
	ui.add_chat("sys", "", "Tuning in to %s. Radio from this site will play automatically from now on." % host)


func _show_title() -> void:
	ui.show_title(identity.fp_hex, _load_settings())
	ui.set_saved(ServerList.entries())
	lan.scanning = true


var _invite_is_lan := false

## Builds an invite code for the server we're on and copies it.
func _copy_invite() -> String:
	if net.address == LocalServer.ADDRESS:
		return ""   # the local island only listens on this computer
	var fp := NetClient.cert_fp(NetClient.pinned_cert(net.address))
	if fp == "":
		return ""
	var addr := net.address
	var port := "7777"
	var colon := addr.rfind(":")
	if colon > 0 and not addr.ends_with("]"):
		port = addr.substr(colon + 1)
	var host := addr.substr(0, colon) if colon > 0 and not addr.ends_with("]") else addr
	host = host.trim_prefix("[").trim_suffix("]")
	_invite_is_lan = false
	var public := str(welcome.get("invite_host", "")).strip_edges()
	if public != "":
		addr = public if (public.contains("]:") or (public.count(":") == 1)) else ("%s:%s" % [public, port])
	elif NetClient._is_loopback(host):
		# you're on the server's own computer: give friends its network address
		for ip in IP.get_local_addresses():
			if ip.begins_with("192.168.") or ip.begins_with("10.") or _is_172_private(ip):
				addr = "%s:%s" % [ip, port]
				_invite_is_lan = true
				break
	elif host.begins_with("192.168.") or host.begins_with("10.") or _is_172_private(host):
		_invite_is_lan = true
	var code := ServerList.make_invite(addr, fp, str(welcome.get("server", "")))
	DisplayServer.clipboard_set(code)
	return code


static func _is_172_private(ip: String) -> bool:
	if not ip.begins_with("172."):
		return false
	var parts := ip.split(".")
	return parts.size() == 4 and int(parts[1]) >= 16 and int(parts[1]) <= 31


func _add_remote(p: Dictionary) -> void:
	var id := int(p["id"])
	if id == my_id or remotes.has(id):
		return
	var r := RemotePlayer.new()
	world.add_child(r)
	r.setup(id, str(p["name"]), int(p.get("color", 0)))
	r.visible = false
	remotes[id] = r
	names[id] = str(p["name"])
	prefixes[id] = [str(p.get("pre", "")), str(p.get("pc", ""))]
	player_roles[id] = str(p.get("role", ""))
	_refresh_players()
	if str(p.get("avatar", "")) != "":
		_want_avatar(str(p["avatar"]), id)
	if str(p.get("pet", "")) != "":
		_set_pet(id, str(p["pet"]))


func _on_states(list: Array) -> void:
	for s in list:
		var id := int(s[0])
		if not remotes.has(id):
			continue
		var r: RemotePlayer = remotes[id]
		var c := Vector2i(int(s[1]), int(s[2]))
		r.visible = true
		r.set_state(world.chunk_to_local(c, Vector3(float(s[3]), float(s[4]), float(s[5]))), float(s[6]), int(s[7]),
			int(s[8]) if s.size() > 8 else 0)


func _refresh_players() -> void:
	var list: Array = []
	for id in names:
		var shown := str(names[id]).replace("[", "[lb]")
		var pre: Array = prefixes.get(id, ["", ""])
		if str(pre[0]) != "":
			var pc := str(pre[1]) if str(pre[1]).is_valid_html_color() else "#d0d0d0"
			shown = "[color=%s][lb]%s][/color] %s" % [pc, str(pre[0]).replace("[", "[lb]"), shown]
		list.append(("%s (you)" % shown) if id == my_id else shown)
	list.sort()
	ui.set_players(list, max_players)


func _on_uncharted(unc: bool) -> void:
	if unc:
		ui.toast("Uncharted Waters: nothing here is saved. Mind your stamina.")
		_fog_target = Vector2(8, 60)
	else:
		_fog_target = Vector2(40, 150)


func _refresh_mode_label() -> void:
	if terrain and terrain.active:
		ui.set_terrain(terrain.status())
	elif builder:
		ui.set_build(builder.status())


func _plot_text(c: Vector2i) -> String:
	var info: Dictionary = world.claims[c]
	if bool(info.get("mine", false)):
		return "your plot"
	return "%s's plot%s" % [str(info.get("owner", "?")), " (you can build)" if bool(info.get("can", false)) else ""]


# ------------------------------------------------------------ clock

func _sync_clock(t: float, msg: Dictionary = {}) -> void:
	_time_base = t
	_time_at = Time.get_ticks_msec()
	if msg.has("frozen"):
		_time_frozen = bool(msg["frozen"])
	if msg.has("weather"):
		sky.weather = str(msg["weather"])


func world_time() -> float:
	if _time_frozen:
		return _time_base   # an admin froze time
	return _time_base + float(Time.get_ticks_msec() - _time_at) / 1000.0


## The time the sky shows: follows the clock, but eases over a few seconds
## when an admin jumps it, so sunset rolls in instead of snapping.
func _sky_time_step(delta: float) -> float:
	var target := world_time()
	var gap := target - _sky_time
	if absf(gap) > 30.0 and absf(gap) < sky.day_len * 2.0:
		_sky_time += gap * clampf(delta * 1.2, 0.0, 1.0)
	else:
		_sky_time = target
	return _sky_time


# ------------------------------------------------------------ avatars

func _sha256_hex(b: PackedByteArray) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(b)
	return hc.finish().hex_encode()


func _cache_avatar(sha: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open("%s/%s.glb" % [AVATAR_CACHE, sha], FileAccess.WRITE)
	if f:
		f.store_buffer(bytes)


func _upload_avatar() -> void:
	const PART := 48 * 1024
	var i := 0
	var off := 0
	while off < _avatar_bytes.size():
		var piece := _avatar_bytes.slice(off, mini(off + PART, _avatar_bytes.size()))
		net.send({"t": "avatar_part", "hash": _avatar_hash, "i": i, "d": Marshalls.raw_to_base64(piece)})
		off += PART
		i += 1
	net.send({"t": "avatar_end", "hash": _avatar_hash})


func _want_avatar(sha: String, id: int) -> void:
	var path := "%s/%s.glb" % [AVATAR_CACHE, sha]
	if FileAccess.file_exists(path):
		_apply_avatar(id, FileAccess.get_file_as_bytes(path))
		return
	if not _avatar_wanted.has(sha):
		_avatar_wanted[sha] = []
		net.send({"t": "avatar_get", "sha": sha})
	_avatar_wanted[sha].append(id)


func _on_avatar_data(msg: Dictionary) -> void:
	var sha := str(msg["hash"])
	if not _avatar_wanted.has(sha):
		return
	var n := int(msg["n"])
	if not _downloads.has(sha):
		var fresh: Array = []
		fresh.resize(clampi(n, 1, 256))
		_downloads[sha] = fresh
	var parts: Array = _downloads[sha]
	var i := int(msg["i"])
	if i < 0 or i >= parts.size():
		return
	parts[i] = Marshalls.base64_to_raw(str(msg["d"]))
	for p in parts:
		if p == null:
			return
	var bytes := PackedByteArray()
	for p in parts:
		bytes.append_array(p)
	_downloads.erase(sha)
	var ids: Array = _avatar_wanted[sha]
	_avatar_wanted.erase(sha)
	if _sha256_hex(bytes) != sha:
		return
	_cache_avatar(sha, bytes)
	for id in ids:
		_apply_avatar(id, bytes)


func _apply_avatar(id: int, bytes: PackedByteArray) -> void:
	if id == my_id and player:
		player.avatar.load_glb(bytes, limits)
	elif remotes.has(id):
		var r: RemotePlayer = remotes[id]
		if r.avatar.load_glb(bytes, limits) != "":
			r.avatar.build_default(r.color_idx)


# ------------------------------------------------------------ input & loop

func _resume() -> void:
	ui.hide_pause()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## [name, chunk, local position, is_me, yaw] for everyone the map can show.
func _map_players() -> Array:
	var pl: Array = []
	var me: Array = player.current_chunk()
	pl.append([names.get(my_id, ""), me[0], me[1], true, player.avatar.rotation.y])
	for id in remotes:
		var r: RemotePlayer = remotes[id]
		if r.visible:
			var rc := world.local_to_chunk(r.position)
			pl.append([r.display_name, rc[0], rc[1], false, 0.0])
	return pl


func _unhandled_input(event: InputEvent) -> void:
	if player == null:
		return
	if event.is_action_pressed("screenshot"):
		photo.snapshot()
		return
	if photo.active:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("photo"):
			photo.exit()
		else:
			photo.handle_input(event)
		return
	if ui.pause_open:
		if event.is_action_pressed("ui_cancel"):
			_resume()
		return
	if ui.postcards.open:
		if event.is_action_pressed("ui_cancel"):
			ui.postcards.close()
		return
	if ui.visitors.open:
		if event.is_action_pressed("ui_cancel"):
			ui.visitors.close()
		return
	if ui.chat_open:
		if event.is_action_pressed("ui_cancel"):
			ui.close_chat()
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			get_viewport().set_input_as_handled()
		return
	if ui.prompt_open:
		if event.is_action_pressed("ui_cancel"):
			ui.close_prompt()
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if ui.catalog_open:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("catalog"):
			ui.toggle_catalog()
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if instruments and instruments.playing != null:
		# at an instrument: 1-8 play notes; Esc stops (F does too, through use)
		if event.is_action_pressed("ui_cancel"):
			instruments.stop()
			get_viewport().set_input_as_handled()
			return
		var key := event as InputEventKey
		if key and key.pressed and not key.echo and key.keycode >= KEY_1 and key.keycode <= KEY_8:
			instruments.press(key.keycode - KEY_1)
			get_viewport().set_input_as_handled()
			return
	if ui.plot_open:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("plot_panel"):
			ui.toggle_plot_panel(Vector2i.ZERO, null)
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("plot_panel"):
		var pc: Vector2i = player.current_chunk()[0]
		ui.toggle_plot_panel(pc, world.claims.get(pc))
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	if event.is_action_pressed("ui_cancel"):
		_refresh_menu()
		ui.show_pause(options)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	if event.is_action_pressed("map"):
		# M cycles the mini map: 192 m, 384 m, 768 m, hidden
		minimap.set_zoom((minimap.zoom + 1) % 4)
		options["minimap"] = minimap.zoom
		_save_options()
		ui.toast("Mini map: " + minimap.zoom_name())
		return
	if event.is_action_pressed("perf_overlay"):
		ui.toggle_perf()
		return
	if event.is_action_pressed("coords"):
		if Input.is_key_pressed(KEY_CTRL) and player:
			# Ctrl+F4: copy a /goto line for where you're standing
			var w := _world_pos()
			DisplayServer.clipboard_set("/goto %d %d" % [roundi(w.x), roundi(w.z)])
			ui.toast("Copied: /goto %d %d" % [roundi(w.x), roundi(w.z)])
		else:
			ui.show_coords(not ui.coords_visible)
			options["coords"] = ui.coords_visible
			_save_options()
		return
	if event.is_action_pressed("photo"):
		photo.enter()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if event.is_action_pressed("chat") or event.is_action_pressed("command"):
		ui.open_chat("/" if event.is_action_pressed("command") else "")
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("players"):
		ui.toggle_panel("players")
	elif event.is_action_pressed("journal"):
		ui.toggle_panel("journal")
	elif event.is_action_pressed("help"):
		ui.toggle_panel("help")
	elif event.is_action_pressed("use") and not builder.active and not terrain.active:
		interact.use()
	elif event.is_action_pressed("build_toggle"):
		if terrain.active:
			terrain.toggle()
		if builder.active or _allowed("build", "build"):
			builder.toggle()
	elif event.is_action_pressed("terrain_toggle"):
		if builder.active:
			builder.toggle()
		if terrain.active or _allowed("terrain", "reshape the land"):
			terrain.toggle()
	elif event.is_action_pressed("clear_brush"):
		if builder.active:
			builder.toggle()
		if terrain.active or _allowed("terrain", "reshape the land"):
			terrain.toggle_clear_brush()
	elif terrain.active:
		if not terrain.handle_input(event):
			player.handle_input(event)
	elif event.is_action_pressed("catalog") and builder.active:
		ui.toggle_catalog()
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not builder.handle_input(event):
		player.handle_input(event)


func _process(delta: float) -> void:
	if player == null or world.gen == null:
		return
	player.input_enabled = not (ui.chat_open or ui.prompt_open or ui.catalog_open or ui.pause_open or photo.active or ui.plot_open
		or ui.postcards.open or ui.visitors.open)
	ui.tick_events(delta)
	if interact:
		interact.enabled = player.input_enabled and not builder.active and not terrain.active
	_update_perf(delta)
	if ui.pause_open:
		_menu_t -= delta
		if _menu_t <= 0.0:
			_menu_t = 1.0
			_refresh_menu()
	var here := player.current_chunk()
	minimap.update_me(here[0], here[1], player.cam_yaw.rotation.y)
	_minimap_t -= delta
	if _minimap_t <= 0.0 and minimap.visible:
		_minimap_t = 0.25
		minimap.players = _map_players()
	world.update_around(player.position, delta)

	var cl := player.current_chunk()
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	sky.update(_sky_time_step(delta), player.position, delta)
	var unc := world.is_uncharted(c)
	ui.set_coords("%s   ·   %s" % [sky.clock_text(),
		"Uncharted Waters" if unc else (_plot_text(c) if world.claims.has(c) else ("swimming" if player.swimming else "on land"))])
	if ui.coords_visible:
		var w := _world_pos()
		var fwd := -player.camera.global_basis.z
		var heading := fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)   # 0 = north (-Z, up on the mini map)
		var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
		var from_mid := Vector2(w.x, w.z).length()
		ui.set_position_info("X %d   Y %d   Z %d   ·   facing %s (%d°)\nchunk %d, %d   ·   %s from the middle   ·   Ctrl+F4 copies a /goto" % [
			roundi(w.x), roundi(w.y), roundi(w.z), dirs[int(round(heading / 45.0)) % 8], roundi(heading), c.x, c.y,
			("%.1f km" % (from_mid / 1000.0)) if from_mid >= 1000.0 else ("%d m" % roundi(from_mid))])
	ui.set_stamina(player.stamina, player.in_uncharted or player.stamina < 0.999)

	# entering someone's plot shows their welcome message once
	var plot_key := ""
	var pinfo = world.claims.get(c)
	if pinfo is Dictionary:
		plot_key = str(pinfo.get("owner", ""))
	if plot_key != _last_plot:
		_last_plot = plot_key
		if pinfo is Dictionary:
			var pname := str(pinfo.get("name", ""))
			var wmsg := str(pinfo.get("welcome", ""))
			if bool(pinfo.get("mine", false)):
				if pname != "":
					ui.toast(pname)
			elif pname != "" or wmsg != "":
				var head := ("%s\n%s's plot" % [pname, plot_key]) if pname != "" else ("%s's plot" % plot_key)
				ui.toast(head + ("\n" + wmsg if wmsg != "" else ""))
	# plot extras: fixed time of day and radio, only while you're inside
	var ptime := str(pinfo.get("time", "")) if pinfo is Dictionary else ""
	sky.lock_hour = {"morning": 8.0, "noon": 12.5, "sunset": 18.3, "night": 0.5}.get(ptime, -1.0)
	_update_radio(str(pinfo.get("radio", "")) if pinfo is Dictionary else "")

	# fog follows the sky colour; rain and Uncharted Waters close it in
	_fog_near = lerpf(_fog_near, _fog_target.x, clampf(delta, 0.0, 1.0))
	_fog_far = lerpf(_fog_far, _fog_target.y, clampf(delta, 0.0, 1.0))
	var rain_k := 1.0 - sky.rain * 0.45
	var near := _fog_near * rain_k
	var far := _fog_far * rain_k
	var storm := clampf((150.0 - _fog_far) / 90.0, 0.0, 1.0)
	var fog_col := sky.fog_color.lerp(Color(0.2, 0.24, 0.3) * (0.4 + 0.6 * sky.daylight), storm)
	_set_fog(fog_col, near, far)
	env.background_mode = Environment.BG_COLOR if far < 100.0 else Environment.BG_SKY
	env.background_color = fog_col

	RenderingServer.global_shader_parameter_set("ps2_light", sky.daylight)

	# soundscape
	var on_land := not player.swimming and player.position.y > 1.2
	var cam_under := player.camera.global_position.y < TerrainGen.SEA - 0.15
	audio.ocean = clampf(1.0 - player.position.y / 22.0, 0.12, 1.0) if not unc else 1.0
	audio.wind = clampf(0.2 + player.position.y / 60.0 + sky.rain * 0.4 + (0.6 if unc else 0.0), 0.0, 1.0)
	audio.rain = sky.rain
	audio.birds = sky.daylight * (1.0 - sky.rain) * (1.0 if on_land else 0.0)
	audio.crickets = (1.0 - sky.daylight) * (1.0 - sky.rain * 0.7) * (1.0 if on_land else 0.0)
	audio.underwater = 1.0 if cam_under else 0.0

	_discover_cd -= delta
	if _discover_cd <= 0.0:
		_discover_cd = 1.0
		var lm := world.landmark_near(player.position, 20.0)
		if not lm.is_empty():
			var key := "%d,%d" % [int(lm["rx"]), int(lm["ry"])]
			var known := false
			for e in journal:
				if str(e.get("key", "")) == key:
					known = true
			if not known:
				net.send({"t": "discover", "rg": [int(lm["rx"]), int(lm["ry"])]})
				_discover_cd = 5.0


## Someone's pet (or yours, id == my_id): "" leaves it at home.
func _set_pet(id: int, sp: String) -> void:
	var who: Node3D = player if id == my_id else remotes.get(id)
	if who == null or not is_instance_valid(who):
		return
	var old := who.get_node_or_null("Pet")
	if old:
		old.queue_free()
		old.name = "PetGone"
	if sp == "" or wildlife == null:
		return
	var av = who.get("avatar")
	var pet := Pet.make(sp, wildlife, who, av as Avatar, world)
	if pet:
		who.add_child(pet)
