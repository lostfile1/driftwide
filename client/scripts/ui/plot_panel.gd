class_name PlotPanel
extends PanelContainer
## Plot panel (O): everything /claim, /plot set, /plot welcome and /trust
## do, with buttons. It sends the same chat commands, so the server's rules
## and replies stay in one place. Shows a read-only summary on other
## people's plots, and a Claim button on free land.

signal command(text: String)
signal closed

const MODES := ["owner", "friends", "everyone"]
const MODE_NAMES := ["Just me", "Me and my friends", "Everyone"]
const TIMES := ["", "morning", "noon", "sunset", "night"]
const TIME_NAMES := ["Follow the world clock", "Always morning", "Always noon", "Always sunset", "Always night"]

var chunk := Vector2i.ZERO
var info = null                 # claim info from the server, or null if free

var _body: VBoxContainer
var _title: Label
var _all: CheckBox
var _release_armed := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER)
	custom_minimum_size = Vector2(520, 0)
	visible = false
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	add_child(outer)
	var head := HBoxContainer.new()
	outer.add_child(head)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", DriftTheme.SUNSET)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	var close := Button.new()
	close.text = "Close (O)"
	close.pressed.connect(func() -> void: closed.emit())
	head.add_child(close)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 6)
	outer.add_child(_body)


func _process(_delta: float) -> void:
	if visible:
		var parent := get_parent() as Control
		if parent:
			position = (parent.size - size) * 0.5


func show_for(c: Vector2i, p_info) -> void:
	chunk = c
	info = p_info
	_release_armed = false
	_rebuild()
	visible = true


## A claim update arrived while the panel is open.
func refresh(c: Vector2i, p_info) -> void:
	if visible and c == chunk:
		info = p_info
		_rebuild()


func _say(text: String) -> void:
	command.emit(text)


func _scope() -> String:
	return "all " if _all != null and _all.button_pressed else ""


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", DriftTheme.TEAL)
	l.add_theme_font_size_override("font_size", 14)
	return l


func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", DriftTheme.DIM)
	l.add_theme_font_size_override("font_size", 14)
	l.custom_minimum_size = Vector2(480, 0)
	return l


## A text field with a button that sends "<prefix><text>".
func _field_row(caption: String, value: String, placeholder: String, button: String, max_len: int, prefix_fn: Callable) -> LineEdit:
	_body.add_child(_caption(caption))
	var row := HBoxContainer.new()
	_body.add_child(row)
	var e := LineEdit.new()
	e.text = value
	e.placeholder_text = placeholder
	e.max_length = max_len
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(e)
	var b := Button.new()
	b.text = button
	var send := func() -> void: _say(str(prefix_fn.call()) + e.text.strip_edges())
	b.pressed.connect(send)
	e.text_submitted.connect(func(_t: String) -> void: send.call())
	row.add_child(b)
	return e


func _choice_row(caption: String, names: Array, selected: int, on_pick: Callable) -> void:
	var row := HBoxContainer.new()
	_body.add_child(row)
	var l := _caption(caption)
	l.custom_minimum_size = Vector2(170, 0)
	row.add_child(l)
	var o := OptionButton.new()
	for n in names:
		o.add_item(str(n))
	o.selected = selected
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.item_selected.connect(func(i: int) -> void: on_pick.call(i))
	row.add_child(o)


func _rebuild() -> void:
	for ch in _body.get_children():
		ch.queue_free()
	_all = null
	if not (info is Dictionary):
		_title.text = "Free land"
		_body.add_child(_note("Chunk %d, %d isn't anyone's plot. Claim it to decide who builds here, give it a name, a time of day and a radio station." % [chunk.x, chunk.y]))
		var claim := Button.new()
		claim.text = "Claim this chunk as my plot"
		claim.pressed.connect(func() -> void: _say("/claim"))
		_body.add_child(claim)
		return
	var d: Dictionary = info
	var pname := str(d.get("name", ""))
	if not bool(d.get("mine", false)):
		_title.text = pname if pname != "" else "%s's plot" % str(d.get("owner", "?"))
		var lines: Array = ["Owner: %s" % str(d.get("owner", "?"))]
		lines.append("Building: %s" % _mode_text(str(d.get("build", "friends"))) + ("  (you can build here)" if bool(d.get("can", false)) else ""))
		lines.append("Reshaping the land: %s" % _mode_text(str(d.get("terrain", "friends"))))
		if str(d.get("use", "everyone")) != "everyone":
			lines.append("Doors, lamps and jukeboxes: %s" % _mode_text(str(d["use"])))
		if str(d.get("time", "")) != "":
			lines.append("Time of day: always %s" % str(d["time"]))
		if str(d.get("radio", "")) != "":
			lines.append("Radio: %s  (type /radio to listen)" % str(d["radio"]))
		if str(d.get("welcome", "")) != "":
			lines.append("\"%s\"" % str(d["welcome"]))
		_body.add_child(_note("\n".join(lines)))
		return

	_title.text = pname if pname != "" else "Your plot"
	_body.add_child(_note("Chunk %d, %d. Changes apply to this plot, or to every plot you own if you tick the box." % [chunk.x, chunk.y]))
	_all = CheckBox.new()
	_all.text = "Apply changes to all my plots"
	_body.add_child(_all)
	_field_row("Name (shown to people walking in)", pname, "e.g. Kai's Tiki Bar", "Set", 32,
		func() -> String: return "/plot set %sname " % _scope())
	_field_row("Welcome message", str(d.get("welcome", "")), "a greeting for visitors", "Set", 120,
		func() -> String: return "/plot welcome %s" % _scope())
	_choice_row("Who can build", MODE_NAMES, maxi(MODES.find(str(d.get("build", "friends"))), 0),
		func(i: int) -> void: _say("/plot set %sbuild %s" % [_scope(), MODES[i]]))
	_choice_row("Who can reshape", MODE_NAMES, maxi(MODES.find(str(d.get("terrain", "friends"))), 0),
		func(i: int) -> void: _say("/plot set %sterrain %s" % [_scope(), MODES[i]]))
	_choice_row("Who can use doors, lamps, jukebox", MODE_NAMES, maxi(MODES.find(str(d.get("use", "everyone"))), 0),
		func(i: int) -> void: _say("/plot set %suse %s" % [_scope(), MODES[i]]))
	_choice_row("Time of day", TIME_NAMES, maxi(TIMES.find(str(d.get("time", ""))), 0),
		func(i: int) -> void: _say("/plot set %stime %s" % [_scope(), TIMES[i] if TIMES[i] != "" else "auto"]))
	_field_row("Radio station (MP3 stream link)", str(d.get("radio", "")), "https://... (empty turns it off)", "Set", 300,
		func() -> String: return "/plot set %sradio " % _scope())

	# friends
	_body.add_child(_caption("Friends (can build on all your plots, unless set to Just me)"))
	var friends: Array = d.get("friends", [])
	if friends.is_empty():
		_body.add_child(_note("No friends added yet."))
	for f in friends:
		var row := HBoxContainer.new()
		_body.add_child(row)
		var l := Label.new()
		l.text = str(f)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		var rm := Button.new()
		rm.text = "Remove"
		var who := str(f)
		rm.pressed.connect(func() -> void: _say("/untrust " + who))
		row.add_child(rm)
	_field_row("Add a friend", "", "name or name#tag", "Add", 40, func() -> String: return "/trust ")

	var release := Button.new()
	release.text = "Release this plot"
	release.pressed.connect(func() -> void:
		if _release_armed:
			_say("/unclaim")
			_release_armed = false
		else:
			_release_armed = true
			release.text = "Click again to release it for good")
	_body.add_child(release)


static func _mode_text(m: String) -> String:
	match m:
		"owner":
			return "owner only"
		"everyone":
			return "everyone"
	return "owner and friends"
