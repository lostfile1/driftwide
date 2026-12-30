class_name TerrainTool
extends Node
## Terrain mode (H): sculpt and paint the ground.
##
## Tools (number keys): 1 Raise · 2 Lower · 3 Smooth · 4 Flatten · 5 Paint ·
## 6 Dig Water · 7 Restore · 8 Clear Plants.  Hold left mouse to apply; right
## mouse does the opposite (raise <-> lower, dig <-> fill to the flatten
## height, clear plants <-> let them grow back).
## [ ] or Shift+wheel = brush size, - = or Ctrl+wheel = strength,
## C = paint material, middle mouse = sample height for Flatten, Z = undo stroke.
##
## The client works out each brushed vertex's new value (it knows the base
## terrain), applies it instantly, and sends it to the server, which checks
## permissions and relays it to everyone nearby.

signal changed
signal say(text: String)

enum Tool { RAISE, LOWER, SMOOTH, FLATTEN, PAINT, DIG, RESTORE, CLEAR, GROW }
const TOOL_NAMES := ["Raise", "Lower", "Smooth", "Flatten", "Paint", "Dig Water", "Restore", "Clear Plants"]
const STRENGTHS := [0.5, 1.0, 2.0, 4.0]       # metres per second at brush centre
const TICK := 0.1
const TICK_FAST := 0.05                     # painting / clearing: snappier
const DIG_DEPTH := -1.8                       # river-bed depth: water fills it

var player: LocalPlayer
var world: World
var net: NetClient
var active := false
var tool: int = Tool.RAISE
var radius := 4.0
var strength_idx := 1
var material := 1
var flatten_h := 2.0
var reach := 30.0
var brush_max := 16.0
var min_cm := -4000
var max_cm := 6000

var _ring: MeshInstance3D
var _ring_mat: StandardMaterial3D
var _aim_ok := false
var _aim := Vector3.ZERO
var _tick := 0.0
var _stroke := {}        # "gx,gz" -> [old_h_cm, old_paint] for undo
var _undo: Array = []
var _inverse := false
var _held := false
var _last_stamp := Vector3.ZERO
var _has_last := false


func setup_limits(limits: Dictionary) -> void:
	reach = float(limits.get("terrain_reach", 30.0))
	brush_max = float(limits.get("brush_max", 16))
	min_cm = int(limits.get("terrain_min_cm", -4000))
	max_cm = int(limits.get("terrain_max_cm", 6000))


func toggle() -> void:
	active = not active
	if _ring == null:
		_ring = MeshInstance3D.new()
		_ring_mat = StandardMaterial3D.new()
		_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_ring_mat.no_depth_test = true
		_ring_mat.albedo_color = Color(0.4, 1.0, 0.8)
		_ring.material_override = _ring_mat
		world.add_child(_ring)
	_ring.visible = active
	world.set_show_claims(active)
	_end_stroke()
	changed.emit()


## X: jump straight to the plant-clearing brush (or leave it).
func toggle_clear_brush() -> void:
	if active and tool == Tool.CLEAR:
		toggle()
		return
	if not active:
		toggle()
	tool = Tool.CLEAR
	radius = maxf(radius, 6.0)
	changed.emit()


func status() -> Dictionary:
	return {"active": active, "tool": TOOL_NAMES[tool], "radius": radius, "strength": STRENGTHS[strength_idx],
		"material": WorldChunk.MATERIALS[material], "flatten": flatten_h}


func handle_input(event: InputEvent) -> bool:
	if not active:
		return false
	var shift := Input.is_key_pressed(KEY_SHIFT)
	var ctrl := Input.is_key_pressed(KEY_CTRL)
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var up := mb.button_index == MOUSE_BUTTON_WHEEL_UP
			if shift:
				_resize(1.0 if up else -1.0)
				return true
			if ctrl:
				strength_idx = clampi(strength_idx + (1 if up else -1), 0, STRENGTHS.size() - 1)
				changed.emit()
				return true
			return false
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			return false
		if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_held = true
				_inverse = mb.button_index == MOUSE_BUTTON_RIGHT
				_tick = 0.0
				if tool == Tool.FLATTEN and not _inverse and _aim_ok:
					flatten_h = _sample_height(_aim)   # flatten to where the stroke starts
					changed.emit()
			else:
				_held = false
				_has_last = false
				_end_stroke()
			return true
		if mb.button_index == MOUSE_BUTTON_MIDDLE and mb.pressed and _aim_ok:
			flatten_h = _sample_height(_aim)
			say.emit("Flatten height set to %.1f m." % flatten_h)
			changed.emit()
			return true
		return false
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return false
	var key := (event as InputEventKey).physical_keycode
	if key >= KEY_1 and key <= KEY_8:
		tool = key - KEY_1
	elif key == KEY_BRACKETLEFT:
		_resize(-1.0)
	elif key == KEY_BRACKETRIGHT:
		_resize(1.0)
	elif key == KEY_MINUS:
		strength_idx = maxi(strength_idx - 1, 0)
	elif key == KEY_EQUAL:
		strength_idx = mini(strength_idx + 1, STRENGTHS.size() - 1)
	elif event.is_action_pressed("color_piece"):
		var n := WorldChunk.PAINTABLE
		material = posmod(material - 1 + (n - 1 if shift else 1), n) + 1
		tool = Tool.PAINT
	elif event.is_action_pressed("undo"):
		undo()
	else:
		return false
	changed.emit()
	return true


func _resize(d: float) -> void:
	radius = clampf(radius + d, 2.0, brush_max)
	changed.emit()


func _sample_height(p: Vector3) -> float:
	return world.fast_height(p)


func _ray() -> Dictionary:
	var cam := player.camera
	var center := cam.get_viewport().get_visible_rect().size * 0.5
	var from := cam.project_ray_origin(center)
	var to := from + cam.project_ray_normal(center) * (reach + player.arm.spring_length + 10.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)   # the ground and solid pieces, not water
	var ex: Array[RID] = [player.get_rid()]
	q.exclude = ex
	return player.get_world_3d().direct_space_state.intersect_ray(q)


func _process(delta: float) -> void:
	if not active or world == null or world.gen == null:
		return
	var hit := _ray()
	_aim_ok = false
	if not hit.is_empty():
		_aim = hit["position"]
		var dist := Vector2(_aim.x - player.position.x, _aim.z - player.position.z).length()
		var c: Vector2i = world.local_to_chunk(_aim)[0]
		_aim_ok = dist <= reach and world.can_build(c)
	_draw_ring()
	if _held and _aim_ok:
		_tick -= delta
		if _tick <= 0.0:
			_tick = TICK_FAST if _is_surface_tool() else TICK
			_apply()


## Tools that only change paint (not height): safe to stamp along the
## mouse path so quick sweeps leave no gaps.
func _is_surface_tool() -> bool:
	return tool == Tool.CLEAR or tool == Tool.PAINT


func _draw_ring() -> void:
	if not _aim_ok and _ring.mesh == null:
		return
	_ring_mat.albedo_color = Color(0.4, 1.0, 0.8) if _aim_ok else Color(1.0, 0.35, 0.3)
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var segs := 32
	for k in segs:
		var a0 := TAU * k / segs
		var a1 := TAU * (k + 1) / segs
		for rv in [radius, radius * 0.5]:
			var r: float = rv
			var p0 := _aim + Vector3(cos(a0) * r, 0, sin(a0) * r)
			var p1 := _aim + Vector3(cos(a1) * r, 0, sin(a1) * r)
			p0.y = _sample_height(p0) + 0.25
			p1.y = _sample_height(p1) + 0.25
			im.surface_add_vertex(p0)
			im.surface_add_vertex(p1)
	im.surface_end()
	_ring.mesh = im


## One brush tick. Surface tools stamp along the path since the last tick.
func _apply() -> void:
	var centres: Array = [_aim]
	if _is_surface_tool() and _has_last:
		var dist := Vector2(_aim.x - _last_stamp.x, _aim.z - _last_stamp.z).length()
		var n := mini(int(ceil(dist / maxf(radius * 0.5, 1.0))), 12)
		centres.clear()
		for k in range(1, n + 1):
			centres.append(_last_stamp.lerp(_aim, float(k) / n))
		if centres.is_empty():
			centres.append(_aim)
	_last_stamp = _aim
	_has_last = true
	var out: Array = []
	var seen := {}
	for ctr in centres:
		_apply_at(ctr, out, seen)
	_send(out)


## Compute new values for every vertex under a brush centred at `at`.
func _apply_at(at: Vector3, out: Array, seen: Dictionary) -> void:
	var cl := world.local_to_chunk(at)
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	var cgx := c.x * 16 + int(round(lp.x / 2.0))
	var cgz := c.y * 16 + int(round(lp.z / 2.0))
	var rv := int(ceil(radius / 2.0))
	var step: float = float(STRENGTHS[strength_idx]) * TICK
	var t := tool
	if _inverse:
		match tool:
			Tool.RAISE: t = Tool.LOWER
			Tool.LOWER: t = Tool.RAISE
			Tool.DIG: t = Tool.FLATTEN
			Tool.CLEAR: t = Tool.GROW
	for dz in range(-rv, rv + 1):
		for dx in range(-rv, rv + 1):
			var gx := cgx + dx
			var gz := cgz + dz
			var vp := world.vertex_to_local(gx, gz, 0.0)
			var d := Vector2(vp.x - at.x, vp.z - at.z).length()
			if d > radius:
				continue
			if not world.can_build(world.vertex_chunk(gx, gz)):
				continue
			var f := 0.5 + 0.5 * cos(PI * d / radius)   # soft falloff
			var e := world.vertex_edit(gx, gz)
			var old_cm := int(round(e.x * 100.0))
			var old_p := int(e.y)
			var base := world.vertex_base(gx, gz)
			var cur := base + e.x
			var new_h := cur
			var new_p := old_p
			match t:
				Tool.RAISE: new_h = cur + step * f
				Tool.LOWER: new_h = cur - step * f
				Tool.SMOOTH:
					var avg := 0.0
					for oz in [-1, 0, 1]:
						for ox in [-1, 0, 1]:
							avg += world.vertex_height(gx + ox, gz + oz)
					avg /= 9.0
					new_h = lerpf(cur, avg, clampf(0.25 * f * STRENGTHS[strength_idx], 0.0, 1.0))
				Tool.FLATTEN:
					new_h = move_toward(cur, flatten_h, step * 3.0 * f)
				Tool.DIG:
					new_h = move_toward(cur, DIG_DEPTH, step * 3.0 * f)
					if f > 0.3 and new_p == 0:
						new_p = 1   # sandy banks and bed
				Tool.PAINT:
					if f > 0.3:
						new_p = material
				Tool.RESTORE:
					new_h = move_toward(cur, base, step * 3.0 * f)
					if f > 0.3:
						new_p = 0
				Tool.CLEAR:
					# keep the ground's natural look, just remove wild plants
					if f > 0.15 and old_p == 0:
						new_p = WorldChunk.CLEARED
				Tool.GROW:
					if f > 0.15 and old_p == WorldChunk.CLEARED:
						new_p = 0
			var new_cm := clampi(int(round((new_h - base) * 100.0)), min_cm, max_cm)
			if new_cm == old_cm and new_p == old_p:
				continue
			var key := "%d,%d" % [gx, gz]
			if seen.has(key) and _is_surface_tool():
				continue
			seen[key] = true
			if not _stroke.has(key):
				_stroke[key] = [gx, gz, old_cm, old_p]
			world.set_vertex(gx, gz, new_cm, new_p)
			out.append([gx, gz, new_cm, new_p])


func _send(list: Array) -> void:
	var i := 0
	while i < list.size():
		net.send({"t": "terrain", "v": list.slice(i, i + 500)})
		i += 500


func _end_stroke() -> void:
	if _stroke.is_empty():
		return
	_undo.append(_stroke.values())
	if _undo.size() > 30:
		_undo.pop_front()
	_stroke = {}


func undo() -> void:
	_end_stroke()
	if _undo.is_empty():
		say.emit("Nothing to undo.")
		return
	var list: Array = _undo.pop_back()
	var out: Array = []
	for v in list:
		world.set_vertex(int(v[0]), int(v[1]), int(v[2]), int(v[3]))
		out.append([int(v[0]), int(v[1]), int(v[2]), int(v[3])])
	_send(out)
	say.emit("Undid a terrain stroke (%d points)." % out.size())
