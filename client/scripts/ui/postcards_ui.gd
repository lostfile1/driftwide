class_name PostcardsUI
extends Control
## Postcards on screen:
##  - the "send a postcard" card after a photo (to, note, Send / Keep / Cancel)
##  - the inbox (a tab in the Esc menu): postcards you've been sent
##  - the picker for a Photo Frame: one of your photos, or none

signal send(to: String, note: String)   # send the photo just taken as a postcard
signal keep                              # just put it in my album (for frames)
signal frame_pick(photo: String)        # "" = empty the frame

var open := false               # a dialog is up (the game pauses movement keys)
var cards: Array = []           # [{from, photo, note, at}], newest last
var album: Array = []           # your photo ids
var unread := 0                 # postcards that arrived since you last looked
var _dialog: PanelContainer
var _inbox_box: VBoxContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if Photos.inst:
		Photos.inst.loaded.connect(func(_id: String) -> void: _refresh_textures())


func _label(text: String, size_px: int = 16, col: Color = DriftTheme.INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _photo_rect(id: String, size_px: Vector2) -> TextureRect:
	var r := TextureRect.new()
	r.custom_minimum_size = size_px
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.set_meta("photo", id)
	if Photos.inst:
		r.texture = Photos.inst.get_texture(id)
	return r


## Fill in any pictures that have just arrived.
func _refresh_textures() -> void:
	for n in find_children("*", "TextureRect", true, false):
		var r := n as TextureRect
		if r.texture == null and r.has_meta("photo") and Photos.inst:
			r.texture = Photos.inst.get_texture(str(r.get_meta("photo")))
	if _inbox_box:
		for n in _inbox_box.find_children("*", "TextureRect", true, false):
			var r := n as TextureRect
			if r.texture == null and r.has_meta("photo") and Photos.inst:
				r.texture = Photos.inst.get_texture(str(r.get_meta("photo")))


func _new_dialog(title: String) -> VBoxContainer:
	close()
	open = true
	_dialog = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.14, 0.2, 0.96)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(16)
	_dialog.add_theme_stylebox_override("panel", sb)
	_dialog.set_anchors_preset(Control.PRESET_CENTER)
	_dialog.custom_minimum_size = Vector2(440, 0)
	_dialog.position = Vector2(-220, -230)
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
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED   # back to the game
	open = false


## After a photo: send it to someone, or keep it for a frame.
func open_send(img: Image) -> void:
	var v := _new_dialog("Send a postcard")
	var preview := TextureRect.new()
	preview.texture = ImageTexture.create_from_image(img)
	preview.custom_minimum_size = Vector2(400, 225)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	v.add_child(preview)
	var to := LineEdit.new()
	to.placeholder_text = "to: a player's name (or name#tag)"
	to.max_length = 40
	v.add_child(to)
	var note := LineEdit.new()
	note.placeholder_text = "a note on the back (optional)"
	note.max_length = 200
	v.add_child(note)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var go := func() -> void:
		var who := to.text.strip_edges()
		if who == "":
			to.placeholder_text = "who is it for? (a player's name)"
			to.grab_focus()
			return
		close()
		send.emit(who, note.text.strip_edges())
	var b1 := Button.new()
	b1.text = "Send"
	b1.pressed.connect(go)
	row.add_child(b1)
	var b2 := Button.new()
	b2.text = "Just keep it (for a Photo Frame)"
	b2.pressed.connect(func() -> void:
		close()
		keep.emit())
	row.add_child(b2)
	var b3 := Button.new()
	b3.text = "Cancel"
	b3.pressed.connect(close)
	row.add_child(b3)
	note.text_submitted.connect(func(_t: String) -> void: go.call())
	to.text_submitted.connect(func(_t: String) -> void: note.grab_focus())
	to.grab_focus()


## Pick which of your photos a Photo Frame shows.
func open_picker() -> void:
	var v := _new_dialog("Choose a photo for the frame")
	if album.is_empty():
		v.add_child(_label("Your album is empty. Take a photo in photo mode (F2), then press P to keep it.", 15, DriftTheme.DIM))
	else:
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(0, 300)
		v.add_child(scroll)
		var grid := GridContainer.new()
		grid.columns = 3
		scroll.add_child(grid)
		for i in range(album.size() - 1, -1, -1):        # newest first
			var id := str(album[i])
			var b := Button.new()
			b.custom_minimum_size = Vector2(130, 90)
			var r := _photo_rect(id, Vector2(120, 80))
			r.set_anchors_preset(Control.PRESET_FULL_RECT)
			r.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(r)
			b.pressed.connect(func() -> void:
				close()
				frame_pick.emit(id))
			grid.add_child(b)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var e := Button.new()
	e.text = "Empty the frame"
	e.pressed.connect(func() -> void:
		close()
		frame_pick.emit(""))
	row.add_child(e)
	var c := Button.new()
	c.text = "Cancel"
	c.pressed.connect(close)
	row.add_child(c)


## The Postcards tab of the Esc menu.
func attach_inbox(box: VBoxContainer) -> void:
	_inbox_box = box
	# looking at the tab marks everything read
	box.visibility_changed.connect(func() -> void:
		if box.is_visible_in_tree():
			unread = 0
			_title())
	fill_inbox()


## A new postcard: keep it, and count it as unread unless you're looking.
func add_card(card: Dictionary) -> void:
	cards.append(card)
	if _inbox_box == null or not _inbox_box.is_visible_in_tree():
		unread += 1
	fill_inbox()
	_title()


func _title() -> void:
	if _inbox_box == null:
		return
	var tabs := _inbox_box.get_parent() as TabContainer
	if tabs:
		tabs.set_tab_title(_inbox_box.get_index(), "Postcards" if unread == 0 else "Postcards (%d new)" % unread)


func fill_inbox() -> void:
	if _inbox_box == null:
		return
	for ch in _inbox_box.get_children():
		ch.queue_free()
	if cards.is_empty():
		_inbox_box.add_child(_label("No postcards yet. Take a photo in photo mode (F2) and press P to send one.", 15, DriftTheme.DIM))
		return
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 440)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_inbox_box.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 10)
	scroll.add_child(list)
	for i in range(cards.size() - 1, -1, -1):
		var c: Dictionary = cards[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		list.add_child(row)
		row.add_child(_photo_rect(str(c.get("photo", "")), Vector2(200, 130)))
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(v)
		var when := Time.get_datetime_string_from_unix_time(int(c.get("at", 0))).replace("T", " ").substr(0, 16)
		v.add_child(_label("From " + str(c.get("from", "?")), 16, DriftTheme.SUNSET))
		v.add_child(_label(when + " UTC", 12, DriftTheme.DIM))
		var note := str(c.get("note", ""))
		if note != "":
			v.add_child(_label("\u201c" + note + "\u201d", 15))
