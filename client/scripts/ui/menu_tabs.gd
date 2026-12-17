class_name MenuTabs
extends RefCounted
## Builders for the Spots and Players tabs of the Esc menu. They send the
## same chat commands as typing (/spot go, /tp, /kick...), so the server's
## rules and replies stay in one place.


static func _label(text: String, size_px: int = 16, col: Color = DriftTheme.INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", col)
	l.clip_text = true
	return l


static func _btn(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	return b


static func _clear(box: Control) -> void:
	for ch in box.get_children():
		ch.queue_free()


## Spots: shared places, nearest first, with Go and (for yours) Remove.
## spots: [{id, name, owner, c, p}]
static func fill_spots(box: VBoxContainer, spots: Array, me_c: Vector2i, me_l: Vector3, my_name: String,
		can_manage: bool, say: Callable, travel: Callable) -> void:
	_clear(box)
	var add := HBoxContainer.new()
	box.add_child(add)
	var name_edit := LineEdit.new()
	name_edit.placeholder_text = "name this place to share it"
	name_edit.max_length = 32
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.add_child(name_edit)
	var share := func() -> void:
		var n := name_edit.text.strip_edges()
		if n != "":
			say.call("/spot add " + n)
			name_edit.text = ""
	add.add_child(_btn("Share where I stand", share))
	name_edit.text_submitted.connect(func(_t: String) -> void: share.call())

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 330)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	if spots.is_empty():
		list.add_child(_label("No Spots yet. Stand somewhere you love and share it.", 14, DriftTheme.DIM))
		return
	var rows: Array = []
	for s in spots:
		var c: Array = s.get("c", [0, 0])
		var p: Array = s.get("p", [16, 0, 16])
		var dx := float((int(c[0]) - me_c.x) * 32) + float(p[0]) - me_l.x
		var dz := float((int(c[1]) - me_c.y) * 32) + float(p[2]) - me_l.z
		rows.append([sqrt(dx * dx + dz * dz), s])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for r in rows:
		var s: Dictionary = r[1]
		var dist: float = r[0]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		list.add_child(row)
		var txt := VBoxContainer.new()
		txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(txt)
		txt.add_child(_label(str(s.get("name", "?")), 16, DriftTheme.INK))
		var far := ("%.1f km" % (dist / 1000.0)) if dist >= 1000.0 else ("%d m" % int(dist))
		txt.add_child(_label("by %s  ·  %s away" % [str(s.get("owner", "?")), far], 12, DriftTheme.DIM))
		var id := int(s.get("id", 0))
		row.add_child(_btn("Go", func() -> void: travel.call(id)))
		var nm := str(s.get("name", ""))
		if can_manage or str(s.get("owner", "")) == my_name:
			row.add_child(_btn("Remove", func() -> void: say.call("/spot remove " + nm)))


## Players: everyone online, with Visit, and staff tools if you have them.
## players: [{id, name, pre, pc, role, me}]
static func fill_players(box: VBoxContainer, players: Array, roles: Array, can: Callable, say: Callable) -> void:
	_clear(box)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 370)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	var staff := bool(can.call("kick")) or bool(can.call("mute")) or bool(can.call("roles"))
	if staff:
		list.add_child(_label("Staff tools act right away; the server checks who you're allowed to act on.", 12, DriftTheme.DIM))
	for pl in players:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		list.add_child(row)
		var who := str(pl.get("name", "?"))
		var pre := str(pl.get("pre", ""))
		if pre != "":
			var col := Color.from_string(str(pl.get("pc", "#d0d0d0")), Color(0.8, 0.8, 0.8))
			var tag := _label("[%s]" % pre, 15, col)
			tag.clip_text = false
			row.add_child(tag)
		var nl := _label(who + ("  (you)" if bool(pl.get("me", false)) else ""), 15)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(nl)
		if bool(pl.get("me", false)):
			continue
		row.add_child(_btn("Visit", func() -> void: say.call("/tp " + who)))
		if bool(can.call("mute")):
			row.add_child(_btn("Mute", func() -> void: say.call("/mute " + who)))
			row.add_child(_btn("Unmute", func() -> void: say.call("/unmute " + who)))
		if bool(can.call("kick")):
			row.add_child(_btn("Kick", func() -> void: say.call("/kick " + who)))
		if bool(can.call("roles")) and not roles.is_empty():
			var o := OptionButton.new()
			var cur := str(pl.get("role", ""))
			for i in roles.size():
				o.add_item(str(roles[i]))
				if str(roles[i]) == cur:
					o.selected = i
			o.item_selected.connect(func(i: int) -> void: say.call("/role %s %s" % [who, str(roles[i])]))
			row.add_child(o)
