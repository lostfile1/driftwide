class_name VisitorsUI
extends Control
## Windows for visiting: a Guestbook's pages (read and sign), and the
## "leave for another server?" question at a Portal.

signal book_sign(c: Array, id: int, text: String)
signal book_clear(c: Array, id: int)
signal travel(address: String)

var open := false
var _dialog: PanelContainer
var _book := {}                 # the book on screen: c, id


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _label(text: String, size_px: int = 16, col: Color = DriftTheme.INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _new_dialog(title: String, width: float = 460.0) -> VBoxContainer:
	close()
	open = true
	_dialog = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.14, 0.2, 0.96)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(16)
	_dialog.add_theme_stylebox_override("panel", sb)
	_dialog.set_anchors_preset(Control.PRESET_CENTER)
	_dialog.custom_minimum_size = Vector2(width, 0)
	_dialog.position = Vector2(-width * 0.5, -240)
	_dialog.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dialog)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_dialog.add_child(v)
	var t := _label(title, 22, DriftTheme.SUNSET)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return v


func close() -> void:
	if _dialog:
		_dialog.queue_free()
		_dialog = null
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	open = false
	_book = {}


func _button(row: HBoxContainer, text: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(f)
	row.add_child(b)
	return b


static func ago(at: float, now: float) -> String:
	var d := maxf(0.0, now - at)
	if d < 90.0:
		return "just now"
	if d < 3600.0:
		return "%d min ago" % int(d / 60.0)
	if d < 86400.0 * 2.0:
		return "%d h ago" % int(d / 3600.0)
	return "%d days ago" % int(d / 86400.0)


## A guestbook from the server: {c, id, entries [{by, at, text}] newest
## first, owner, can_clear, now}. Opens it, or refreshes the one on screen.
func show_guestbook(msg: Dictionary) -> void:
	var c: Array = msg.get("c", [0, 0])
	var id := int(msg.get("id", 0))
	var draft := ""
	if _dialog and not _book.is_empty():
		if int(_book.get("id", -1)) != id:
			return   # a reply for a book you've since closed
		var old := _dialog.find_child("Note", true, false) as LineEdit
		if old:
			draft = old.text
	var keeper := str(msg.get("owner", ""))
	var v := _new_dialog("Guestbook" + ((" of " + keeper) if keeper != "" else ""))
	_book = {"c": c, "id": id}
	var entries: Array = msg.get("entries", [])
	var now := float(msg.get("now", Time.get_unix_time_from_system()))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 260)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	if entries.is_empty():
		list.add_child(_label("No one has signed yet. Be the first!", 15, DriftTheme.INK.darkened(0.25)))
	for e in entries:
		list.add_child(_label("%s  ·  %s" % [str(e.get("by", "?")), ago(float(e.get("at", 0)), now)], 13, DriftTheme.SUNSET.lightened(0.2)))
		list.add_child(_label(str(e.get("text", "")), 16))
	var note := LineEdit.new()
	note.name = "Note"
	note.placeholder_text = "leave a message (up to 140 letters)"
	note.max_length = 140
	note.text = draft
	v.add_child(note)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var go := func() -> void:
		var t := note.text.strip_edges()
		if t == "":
			note.grab_focus()
			return
		note.text = ""
		book_sign.emit(c, id, t)
	_button(row, "Sign", go)
	if bool(msg.get("can_clear", false)):
		_button(row, "Clear the book", func() -> void: book_clear.emit(c, id))
	_button(row, "Close", close)
	note.text_submitted.connect(func(_t: String) -> void: go.call())
	note.grab_focus()


## At a Portal: leave for another server?
func ask_portal(address: String) -> void:
	var v := _new_dialog("Portal")
	v.add_child(_label("This portal leads to another Driftwide server:", 16))
	var a := _label(address, 20, Color(0.55, 0.95, 1.0))
	a.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(a)
	v.add_child(_label("You'll leave this server and join that one, with the same key, name and avatar. " +
		"It's run by someone else, with its own rules. To come back, type /back there (or pick this server from your list).", 14, DriftTheme.INK.darkened(0.15)))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var b := _button(row, "Step through", func() -> void:
		close()
		travel.emit(address))
	_button(row, "Stay here", close)
	b.grab_focus()
