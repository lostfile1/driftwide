class_name Builder
extends Node
## Build mode.
##
## Tools:   Place (default) · Paint (P) · Select & copy (K) · Paste (L)
## Snapping: aim at a piece and the new one locks flush against the face you
##   point at, in that piece's own rotation; aim at the ground for the world
##   grid. Grid cycles 1 m / 0.5 m / 0.25 m / free (N).
## Also: 15 degree rotation (R, Shift+R back), raise/lower (Shift+wheel or
##   PgUp/PgDn), eyedropper (middle mouse), undo (Z), signs with text, and
##   blueprints (/bp save|load|list|delete NAME) saved on your computer.

signal changed
signal ask_text(title: String)
signal say(text: String)

enum Tool { PLACE, PAINT, SELECT, PASTE }
const TOOL_NAMES := ["Place", "Paint", "Select", "Paste"]
const GRIDS := [1.0, 0.5, 0.25, 0.0]
const BP_DIR := "user://blueprints"
const MAX_CLIPBOARD := 1024

var player: LocalPlayer
var world: World
var net: NetClient
var my_id := 0
var active := false
var tool: int = Tool.PLACE
var kind := 0
var rot := 0
var color := 0
var grid_idx := 0
var y_offset := 0.0
var reach := 10.0

var clipboard: Array = []        # [{k, r, col, tx, o: [x,y,z]}]
var paste_turns := 0             # quarter turns applied to the clipboard
var _sel_a = null                # first selection corner (scene pos) or null

var _ghost: MeshInstance3D
var _ghost_group: Node3D
var _ghost_pos := Vector3.ZERO
var _tick_pos := Vector3.INF     # where the last snap tick played
var _ghost_rot := 0
var _ghost_ok := false
var _hit := {}

var _nonce := 0
var _pending := {}               # nonce -> undo group id
var _groups := {}                # group id -> Array of [Vector2i chunk, id]
var _undo: Array = []            # stack of {"type": "place", "group": id} or {"type": "remove", "pieces": [...]}
var _paste_queue: Array = []     # batches waiting to be sent
var _paste_timer := 0.0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(BP_DIR)


func toggle() -> void:
	active = not active
	if _ghost == null:
		_ghost = MeshInstance3D.new()
		_ghost.material_override = PS2Mat.ghost
		world.add_child(_ghost)
	if not active:
		_set_tool(Tool.PLACE)
	_ghost.visible = active
	world.set_show_claims(active)
	_refresh_ghost()
	changed.emit()


func status() -> Dictionary:
	return {"active": active, "tool": TOOL_NAMES[tool], "kind": kind, "rot": rot, "color": color,
		"grid": GRIDS[grid_idx], "y": y_offset, "clip": clipboard.size(), "sel": _sel_a != null}


# ------------------------------------------------------------ input

## Returns true when the event was used (so the camera doesn't also zoom).
func handle_input(event: InputEvent) -> bool:
	if not active:
		return false
	var shift := Input.is_key_pressed(KEY_SHIFT)
	if event is InputEventMouseButton and event.pressed and shift:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_nudge(0.25)
			return true
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_nudge(-0.25)
			return true
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if event.is_action_pressed("next_piece"):
		select_kind((kind + 1) % Pieces.count())
	elif event.is_action_pressed("prev_piece"):
		select_kind((kind + Pieces.count() - 1) % Pieces.count())
	elif event.is_action_pressed("rotate_piece"):
		if tool == Tool.PASTE:
			paste_turns = (paste_turns + (3 if shift else 1)) % 4
			_rebuild_paste_ghost()
		else:
			rot = (rot + (Pieces.STEPS - 1 if shift else 1)) % Pieces.STEPS
	elif event.is_action_pressed("color_piece"):
		color = (color + (Pieces.COLORS.size() - 1 if shift else 1)) % Pieces.COLORS.size()
	elif event.is_action_pressed("grid_cycle"):
		grid_idx = (grid_idx + 1) % GRIDS.size()
	elif event.is_action_pressed("build_raise"):
		_nudge(0.25)
	elif event.is_action_pressed("build_lower"):
		_nudge(-0.25)
	elif event.is_action_pressed("undo"):
		undo()
	elif event.is_action_pressed("tool_paint"):
		_set_tool(Tool.PLACE if tool == Tool.PAINT else Tool.PAINT)
	elif event.is_action_pressed("tool_select"):
		_set_tool(Tool.PLACE if tool == Tool.SELECT else Tool.SELECT)
	elif event.is_action_pressed("tool_paste"):
		if clipboard.is_empty():
			say.emit("Clipboard is empty. Press K and click two corners to copy a build, or /bp load NAME.")
		else:
			_set_tool(Tool.PLACE if tool == Tool.PASTE else Tool.PASTE)
	elif event.is_action_pressed("pick_piece") and captured:
		_pick()
	elif event.is_action_pressed("place") and captured:
		_primary()
	elif event.is_action_pressed("remove") and captured:
		if tool == Tool.SELECT or tool == Tool.PASTE:
			_set_tool(Tool.PLACE)
		else:
			_remove()
	else:
		return false
	_refresh_ghost()
	changed.emit()
	return true


func select_kind(k: int) -> void:
	kind = clampi(k, 0, Pieces.count() - 1)
	if tool != Tool.PLACE:
		_set_tool(Tool.PLACE)
	_refresh_ghost()
	changed.emit()


func select_color(c: int) -> void:
	color = clampi(c, 0, Pieces.COLORS.size() - 1)
	_refresh_ghost()
	changed.emit()


func _nudge(d: float) -> void:
	y_offset = clampf(y_offset + d, -8.0, 16.0)
	changed.emit()


func _set_tool(t: int) -> void:
	tool = t
	_sel_a = null
	if _ghost_group:
		_ghost_group.queue_free()
		_ghost_group = null
	if tool == Tool.PASTE:
		_rebuild_paste_ghost()


# ------------------------------------------------------------ aiming & snapping

func _ray() -> Dictionary:
	var cam := player.camera
	var center := cam.get_viewport().get_visible_rect().size * 0.5
	var from := cam.project_ray_origin(center)
	var to := from + cam.project_ray_normal(center) * (reach + player.arm.spring_length + 4.0)
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var ex: Array[RID] = [player.get_rid()]
	q.exclude = ex
	return player.get_world_3d().direct_space_state.intersect_ray(q)


func _snap(v: float, step: float) -> float:
	return v if step <= 0.0 else snappedf(v, step)


func _piece_body(col: Object) -> Node3D:
	if col is Node3D and (col as Node).has_meta("piece_id"):
		return col as Node3D
	return null


## Work out where a piece of `k` goes for the current aim. Returns [pos, rot] or [].
func _placement(k: int) -> Array:
	if _hit.is_empty():
		return []
	var hp: Vector3 = _hit["position"]
	var hn: Vector3 = _hit["normal"]
	var step: float = GRIDS[grid_idx]
	var size := Pieces.size_of(k)
	var body := _piece_body(_hit["collider"])
	if body != null and step > 0.0:
		# snap in the frame of the piece we're pointing at
		var xf := world.global_transform.affine_inverse() * body.global_transform
		var inv := xf.affine_inverse()
		var lp := inv * hp
		var ln := (inv.basis * hn).normalized()
		var hsize := Pieces.size_of(int(body.get_meta("kind")))
		var out := lp
		var ax := absf(ln.x)
		var ay := absf(ln.y)
		var az := absf(ln.z)
		if ay >= ax and ay >= az:
			# on top of (or underneath) it
			out.x = _snap(lp.x, step)
			out.z = _snap(lp.z, step)
			out.y = hsize.y if ln.y > 0 else -size.y
		elif ax >= az:
			# against its left/right face: flush, aligned edge-to-edge
			out.x = signf(ln.x) * (hsize.x * 0.5 + size.x * 0.5)
			out.z = _snap(lp.z, size.z if size.z >= 1.0 else step)
			out.y = 0.0
		else:
			out.z = signf(ln.z) * (hsize.z * 0.5 + size.z * 0.5)
			out.x = _snap(lp.x, size.x if size.x >= 1.0 else step)
			out.y = 0.0
		out.y += y_offset
		var r := (int(body.get_meta("rot")) + rot) % Pieces.STEPS
		return [xf * out, r]
	var pos := Vector3(_snap(hp.x, step), hp.y + y_offset, _snap(hp.z, step))
	if body != null:
		pos = hp + Vector3(0, y_offset, 0)
	return [pos, rot]


func _process(delta: float) -> void:
	_send_paste_queue(delta)
	if not active or _ghost == null:
		return
	_hit = _ray()
	_ghost_ok = false
	var show_single := tool == Tool.PLACE
	_ghost.visible = false
	if _ghost_group:
		_ghost_group.visible = false
	if _hit.is_empty():
		return
	match tool:
		Tool.PLACE:
			var pl := _placement(kind)
			if pl.is_empty():
				return
			_ghost_pos = pl[0]
			_ghost_rot = pl[1]
			_ghost.position = _ghost_pos
			_ghost.rotation = Vector3(0, Pieces.rot_to_yaw(_ghost_rot), 0)
			_ghost.visible = show_single
			_ghost_ok = _can_place_at(_ghost_pos)
			# a soft tick each time the preview clicks onto a new spot of a piece
			if _piece_body(_hit["collider"]) != null and _ghost_pos.distance_to(_tick_pos) > 0.05:
				if _tick_pos != Vector3.INF:
					Sfx.play("snap", -14.0)
				_tick_pos = _ghost_pos
		Tool.PASTE:
			var hp: Vector3 = _hit["position"]
			var step: float = maxf(GRIDS[grid_idx], 0.0)
			_ghost_pos = Vector3(_snap(hp.x, step), hp.y + y_offset, _snap(hp.z, step))
			if _ghost_group:
				_ghost_group.position = _ghost_pos
				_ghost_group.visible = true
			_ghost_ok = _can_place_at(_ghost_pos)
		Tool.SELECT:
			_ghost_pos = _hit["position"]
			_ghost_ok = true
		Tool.PAINT:
			_ghost_ok = _piece_body(_hit["collider"]) != null
	PS2Mat.ghost.albedo_color = Color(0.5, 1.0, 0.9, 0.45) if _ghost_ok else Color(1.0, 0.3, 0.3, 0.45)


func _can_place_at(pos: Vector3) -> bool:
	var c: Vector2i = world.local_to_chunk(pos)[0]
	var near := Vector2(pos.x - player.position.x, pos.z - player.position.z).length() <= reach + 1.0
	return (near or tool == Tool.PASTE) and world.can_build(c)


func _refresh_ghost() -> void:
	if _ghost:
		_ghost.mesh = Pieces.preview_mesh(kind, color)


# ------------------------------------------------------------ actions

func _next_nonce(group: int) -> int:
	_nonce += 1
	_pending[_nonce] = group
	return _nonce


func _new_group() -> int:
	_nonce += 1
	var g := -_nonce
	_groups[g] = []
	_undo.append({"type": "place", "group": g})
	if _undo.size() > 100:
		_groups.erase(int(_undo[0].get("group", 0)))
		_undo.pop_front()
	return g


func _primary() -> void:
	match tool:
		Tool.PLACE:
			if not _ghost_ok:
				return
			if Pieces.TEXT_KINDS.has(kind):
				ask_text.emit("Server address for the portal (like example.com:7777)" if kind == Pieces.PORTAL else "Sign text")
				return
			_place("")
		Tool.PAINT:
			var body := _piece_body(_hit.get("collider"))
			if body:
				var c: Vector2i = body.get_meta("chunk")
				net.send({"t": "paint", "c": [c.x, c.y], "id": int(body.get_meta("piece_id")), "col": color})
				Sfx.play("paint")
		Tool.SELECT:
			if _sel_a == null:
				_sel_a = _ghost_pos
				say.emit("Corner 1 set. Click the opposite corner.")
			else:
				_copy_box(_sel_a, _ghost_pos)
				_sel_a = null
		Tool.PASTE:
			if _ghost_ok:
				_paste(_ghost_pos)


## Called by the UI once the player typed the sign's text.
func place_sign(text: String) -> void:
	if active and tool == Tool.PLACE and Pieces.TEXT_KINDS.has(kind):
		_place(text.strip_edges().left(60))


func _place(text: String) -> void:
	var cl := world.local_to_chunk(_ghost_pos)
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	var msg := {"t": "build", "c": [c.x, c.y], "p": [snappedf(lp.x, 0.01), snappedf(lp.y, 0.01), snappedf(lp.z, 0.01)],
		"k": kind, "r": _ghost_rot, "col": color, "n": _next_nonce(_new_group())}
	if text != "":
		msg["tx"] = text
	net.send(msg)


func _remove() -> void:
	var body := _piece_body(_hit.get("collider"))
	if body == null:
		return
	var c: Vector2i = body.get_meta("chunk")
	var p := body.position
	_undo.append({"type": "remove", "pieces": [{"c": c, "p": p, "k": int(body.get_meta("kind")), "r": int(body.get_meta("rot")),
		"col": int(body.get_meta("col")), "tx": str(body.get_meta("text"))}]})
	net.send({"t": "unbuild", "c": [c.x, c.y], "id": int(body.get_meta("piece_id"))})


func _pick() -> void:
	var body := _piece_body(_hit.get("collider"))
	if body == null:
		return
	kind = int(body.get_meta("kind"))
	color = int(body.get_meta("col"))
	rot = 0
	_set_tool(Tool.PLACE)
	say.emit("Picked %s (%s)." % [Pieces.piece_name(kind), Pieces.COLOR_NAMES[color]])


## Server confirmed a piece; remember our own so Z can undo it.
func on_piece(msg: Dictionary) -> void:
	if int(msg.get("by", 0)) != my_id:
		return
	var n := int(msg.get("n", 0))
	if not _pending.has(n):
		return
	var g: int = _pending[n]
	_pending.erase(n)
	if _groups.has(g):
		var cc: Array = msg["c"]
		_groups[g].append([Vector2i(int(cc[0]), int(cc[1])), int(msg["piece"]["id"])])


func undo() -> void:
	if _undo.is_empty():
		say.emit("Nothing to undo.")
		return
	var a: Dictionary = _undo.pop_back()
	if a["type"] == "place":
		var items: Array = _groups.get(int(a["group"]), [])
		_groups.erase(int(a["group"]))
		for it in items:
			var c: Vector2i = it[0]
			net.send({"t": "unbuild", "c": [c.x, c.y], "id": it[1]})
		say.emit("Undid placing %d piece%s." % [items.size(), "" if items.size() == 1 else "s"])
	else:
		var reqs: Array = []
		for p in a["pieces"]:
			var c: Vector2i = p["c"]
			var lp: Vector3 = p["p"]
			var r := {"c": [c.x, c.y], "p": [lp.x, lp.y, lp.z], "k": p["k"], "r": p["r"], "col": p["col"]}
			if str(p["tx"]) != "":
				r["tx"] = p["tx"]
			reqs.append(r)
		_queue_batches(reqs, 0)
		say.emit("Restored %d piece%s." % [reqs.size(), "" if reqs.size() == 1 else "s"])


# ------------------------------------------------------------ copy / paste

func _copy_box(a: Vector3, b: Vector3) -> void:
	var lo := Vector3(minf(a.x, b.x), minf(a.y, b.y) - 0.5, minf(a.z, b.z))
	var hi := Vector3(maxf(a.x, b.x), maxf(a.y, b.y) + 14.0, maxf(a.z, b.z))
	var out: Array = []
	for e in world.all_pieces():
		var pos: Vector3 = e[2]
		if pos.x < lo.x - 0.01 or pos.x > hi.x + 0.01 or pos.z < lo.z - 0.01 or pos.z > hi.z + 0.01 or pos.y < lo.y or pos.y > hi.y:
			continue
		var p: Dictionary = e[1]
		out.append({"k": int(p["k"]), "r": int(p["r"]), "col": int(p["col"]), "tx": str(p.get("tx", "")),
			"o": [pos.x - lo.x, pos.y - (lo.y + 0.5), pos.z - lo.z]})
		if out.size() >= MAX_CLIPBOARD:
			break
	if out.is_empty():
		say.emit("No pieces inside that area.")
		return
	clipboard = out
	paste_turns = 0
	say.emit("Copied %d pieces. Press L to paste, R to turn it, or /bp save NAME to keep it." % out.size())
	_set_tool(Tool.PASTE)


func _turned(o: Array) -> Vector3:
	var v := Vector3(float(o[0]), float(o[1]), float(o[2]))
	return v.rotated(Vector3.UP, paste_turns * PI * 0.5)


func _rebuild_paste_ghost() -> void:
	if _ghost_group:
		_ghost_group.queue_free()
	_ghost_group = Node3D.new()
	world.add_child(_ghost_group)
	for e in clipboard:
		var mi := MeshInstance3D.new()
		mi.mesh = Pieces.preview_mesh(int(e["k"]), int(e["col"]))
		mi.material_override = PS2Mat.ghost
		mi.position = _turned(e["o"])
		mi.rotation.y = Pieces.rot_to_yaw((int(e["r"]) + paste_turns * 6) % Pieces.STEPS)
		_ghost_group.add_child(mi)


func _paste(anchor: Vector3) -> void:
	var reqs: Array = []
	for e in clipboard:
		var pos := anchor + _turned(e["o"])
		var cl := world.local_to_chunk(pos)
		var c: Vector2i = cl[0]
		var lp: Vector3 = cl[1]
		var r := {"c": [c.x, c.y], "p": [snappedf(lp.x, 0.01), snappedf(lp.y, 0.01), snappedf(lp.z, 0.01)],
			"k": int(e["k"]), "r": (int(e["r"]) + paste_turns * 6) % Pieces.STEPS, "col": int(e["col"])}
		if str(e["tx"]) != "":
			r["tx"] = e["tx"]
		reqs.append(r)
	_queue_batches(reqs, _new_group())
	say.emit("Pasting %d pieces..." % reqs.size())


func _queue_batches(reqs: Array, group: int) -> void:
	var batch: Array = []
	for r in reqs:
		if group != 0:
			r["n"] = _next_nonce(group)
		batch.append(r)
		if batch.size() == 64:
			_paste_queue.append(batch)
			batch = []
	if not batch.is_empty():
		_paste_queue.append(batch)


func _send_paste_queue(delta: float) -> void:
	_paste_timer -= delta
	if _paste_queue.is_empty() or _paste_timer > 0.0:
		return
	var batch: Array = _paste_queue.pop_front()
	net.send({"t": "build_many", "pieces": batch})
	_paste_timer = 1.7   # stays inside the server's paste rate limit


# ------------------------------------------------------------ blueprints

func blueprint_command(args: PackedStringArray) -> void:
	var sub := args[0].to_lower() if args.size() > 0 else "help"
	var bp_name := "_".join(args.slice(1)).validate_filename().strip_edges() if args.size() > 1 else ""
	match sub:
		"save":
			if bp_name == "" or clipboard.is_empty():
				say.emit("Copy a build first (K, then two clicks), then /bp save NAME.")
				return
			var f := FileAccess.open("%s/%s.json" % [BP_DIR, bp_name], FileAccess.WRITE)
			if f == null:
				say.emit("Couldn't save the blueprint.")
				return
			f.store_string(JSON.stringify({"version": 1, "pieces": clipboard}))
			say.emit("Saved blueprint '%s' (%d pieces)." % [bp_name, clipboard.size()])
		"load":
			var path := "%s/%s.json" % [BP_DIR, bp_name]
			if bp_name == "" or not FileAccess.file_exists(path):
				say.emit("No blueprint called '%s'. Try /bp list." % bp_name)
				return
			var data = JSON.parse_string(FileAccess.get_file_as_string(path))
			if not (data is Dictionary) or not (data.get("pieces") is Array):
				say.emit("That blueprint file is damaged.")
				return
			var list: Array = []
			for e in data["pieces"]:
				if e is Dictionary and e.get("o") is Array and (e["o"] as Array).size() == 3:
					list.append({"k": clampi(int(e.get("k", 0)), 0, Pieces.count() - 1), "r": posmod(int(e.get("r", 0)), Pieces.STEPS),
						"col": clampi(int(e.get("col", 0)), 0, Pieces.COLORS.size() - 1), "tx": str(e.get("tx", "")).left(60), "o": e["o"]})
				if list.size() >= MAX_CLIPBOARD:
					break
			clipboard = list
			paste_turns = 0
			if not active:
				toggle()
			_set_tool(Tool.PASTE)
			changed.emit()
			say.emit("Loaded '%s' (%d pieces). Aim and click to paste, R to turn." % [bp_name, list.size()])
		"list":
			var names: Array = []
			for fn in DirAccess.get_files_at(BP_DIR):
				if fn.ends_with(".json"):
					names.append(fn.get_basename())
			say.emit("Blueprints: " + (", ".join(names) if not names.is_empty() else "none yet"))
		"send", "give":
			# /bp send NAME PLAYER: the last word is who it's for
			if args.size() < 3:
				say.emit("Usage: /bp send NAME PLAYER (they need to be online).")
				return
			var who: String = args[args.size() - 1]
			var nm := "_".join(args.slice(1, args.size() - 1)).validate_filename().strip_edges()
			var path := "%s/%s.json" % [BP_DIR, nm]
			if nm == "" or not FileAccess.file_exists(path):
				say.emit("No blueprint called '%s'. Try /bp list." % nm)
				return
			var data := FileAccess.get_file_as_string(path)
			if data.length() > 256 * 1024:
				say.emit("That blueprint is too big to send (over 256 KB). Share the file instead: /bp folder.")
				return
			net.send({"t": "bp_send", "to": who, "name": nm, "data": data})
		"folder":
			DirAccess.make_dir_recursive_absolute(BP_DIR)
			OS.shell_open(ProjectSettings.globalize_path(BP_DIR))
			say.emit("Opened your blueprints folder.")
		"delete":
			var path := "%s/%s.json" % [BP_DIR, bp_name]
			if bp_name != "" and FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)
				say.emit("Deleted blueprint '%s'." % bp_name)
			else:
				say.emit("No blueprint called '%s'." % bp_name)
		_:
			say.emit("Blueprints: /bp save NAME, /bp load NAME, /bp list, /bp delete NAME, /bp send NAME PLAYER, /bp folder. Files live in your Driftwide user folder, so you can share them with friends.")


## Someone sent you a blueprint: check it piece by piece and save it to your
## blueprints folder (under a new name if you already have one called that).
func receive_blueprint(msg: Dictionary) -> void:
	var from := str(msg.get("from", "someone"))
	var nm := str(msg.get("name", "")).validate_filename().strip_edges().left(40)
	if nm == "":
		nm = "gift"
	var data = JSON.parse_string(str(msg.get("data", "")))
	if not (data is Dictionary) or not (data.get("pieces") is Array):
		say.emit("%s sent a blueprint, but it was damaged." % from)
		return
	var list: Array = []
	for e in data["pieces"]:
		if e is Dictionary and e.get("o") is Array and (e["o"] as Array).size() == 3:
			var o: Array = e["o"]
			var off := [clampf(float(o[0]), -512.0, 512.0), clampf(float(o[1]), -512.0, 512.0), clampf(float(o[2]), -512.0, 512.0)]
			list.append({"k": clampi(int(e.get("k", 0)), 0, Pieces.count() - 1), "r": posmod(int(e.get("r", 0)), Pieces.STEPS),
				"col": clampi(int(e.get("col", 0)), 0, Pieces.COLORS.size() - 1), "tx": str(e.get("tx", "")).left(60), "o": off})
		if list.size() >= MAX_CLIPBOARD:
			break
	DirAccess.make_dir_recursive_absolute(BP_DIR)
	var save_as := nm
	var n := 2
	while FileAccess.file_exists("%s/%s.json" % [BP_DIR, save_as]):
		save_as = "%s_%d" % [nm, n]
		n += 1
	var f := FileAccess.open("%s/%s.json" % [BP_DIR, save_as], FileAccess.WRITE)
	if f == null:
		say.emit("%s sent you a blueprint, but it couldn't be saved." % from)
		return
	f.store_string(JSON.stringify({"version": 1, "pieces": list, "from": from}))
	say.emit("%s sent you a blueprint: '%s' (%d pieces). /bp load %s to use it." % [from, save_as, list.size(), save_as])
