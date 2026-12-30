class_name GameUI
extends CanvasLayer
## All 2D interface, built in code. Glossy mid-2000s panels in sunset
## orange and lagoon teal, drawn crisp at full resolution over the chunky
## low-res 3D view.

signal connect_pressed(address: String, player_name: String, avatar_path: String)
signal chat_submitted(text: String)
signal forget_pressed(address: String)
signal piece_chosen(kind: int)
signal color_chosen(idx: int)
signal text_entered(text: String)
signal settings_changed(settings: Dictionary)
signal resume_pressed
signal disconnect_pressed
signal quit_pressed
signal invite_pressed
signal local_pressed(player_name: String, avatar_path: String)
signal reconnect_pressed
signal export_key(path: String)
signal import_key(path: String)
signal menu_command(text: String)      # a chat command from a menu button
signal travel_spot(id: int)
signal remove_server(address: String)

const TEAL := Color(0.25, 0.85, 0.85)
const SUNSET := Color(1.0, 0.62, 0.25)

var chat_open := false
var _root: Control
var _title: Control
var _addr: LineEdit
var _name: LineEdit
var _avatar_path: LineEdit
var _status: Label
var _fp_label: Label
var _hud: Control
var _coords: Label
var _position: Label         # F4: coordinates readout
var _event_line: Label       # the next event, counting down
var _talk_label: Label       # voice chat: shown while you hold the talk key
var events: Array = []       # upcoming events from the server
var _events_t := 0.0
var coords_visible: bool:
	get:
		return _position != null and _position.visible
var _server_label: Label
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _stamina: ProgressBar
var _stamina_box: Control
var _build_label: Label
var _toast: Label
var _use_hint: Label
var _toast_t := 0.0
var _panels := {}
var _players_text: RichTextLabel
var _journal_text: RichTextLabel
var _journal_landmarks := ""
var _journal_collection := ""
var _file_dialog: FileDialog
var _uncharted_label: Label
var _forget: Button
var _saved_box: VBoxContainer
var _lan_box: VBoxContainer
var _invite_note: Label
var _reconnect: Button
var _key_dialog: FileDialog
var _perf: Label
var perf_visible: bool:
	get:
		return _perf != null and _perf.visible
var _name_preview: Label
var _tag := ""
var _catalog: PanelContainer
var _swatches: Array = []
var _prompt: PanelContainer
var _prompt_title: Label
var _prompt_edit: LineEdit
var catalog_open := false
var pause_open := false
var _pause: PanelContainer
var _spots_box: VBoxContainer
var _players_box: VBoxContainer
var _menu_key := ""
var plot_panel: PlotPanel
var plot_open: bool:
	get:
		return plot_panel != null and plot_panel.visible
var _opts := {}          # control widgets by setting key
var _settings := {}
var prompt_open := false
var postcards: PostcardsUI       # the postcard card, inbox tab and frame picker
var visitors: VisitorsUI         # guestbooks and the portal question


func _ready() -> void:
	layer = 10
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = DriftTheme.make()
	add_child(_root)
	_build_title()
	_build_hud()
	postcards = PostcardsUI.new()
	_root.add_child(postcards)
	visitors = VisitorsUI.new()
	_root.add_child(visitors)


# ------------------------------------------------------------ styling

func _panel_style(alpha := 0.82) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.12, 0.17, alpha)
	sb.border_color = TEAL
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 6
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _panel(alpha := 0.82) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _panel_style(alpha))
	return p


func _label(text: String, size := 16, col := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 4)
	return l


func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 18)
	var n := StyleBoxFlat.new()
	n.bg_color = SUNSET
	n.set_corner_radius_all(14)
	n.border_color = Color(1, 0.9, 0.6)
	n.set_border_width_all(2)
	n.content_margin_left = 18
	n.content_margin_right = 18
	n.content_margin_top = 6
	n.content_margin_bottom = 6
	var h := n.duplicate() as StyleBoxFlat
	h.bg_color = SUNSET.lightened(0.2)
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", h)
	b.add_theme_color_override("font_color", Color(0.15, 0.07, 0.02))
	b.add_theme_color_override("font_hover_color", Color(0.15, 0.07, 0.02))
	return b


func _field(parent: Control, caption: String, value: String) -> LineEdit:
	parent.add_child(_label(caption, 14, TEAL))
	var e := LineEdit.new()
	e.text = value
	e.custom_minimum_size = Vector2(380, 32)
	parent.add_child(e)
	return e


# ------------------------------------------------------------ title screen

func _build_title() -> void:
	_title = Control.new()
	_title.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_title)
	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.02, 0.08, 0.12, 0.35)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_title.add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	center.add_child(box)
	var logo := _label("DRIFTWIDE", 64, SUNSET)
	logo.add_theme_constant_override("outline_size", 12)
	logo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(logo)
	var sub := _label("endless tropical lands  ·  explore  ·  build  ·  hang out", 16, Color(1, 0.95, 0.85))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 12)
	box.add_child(cols)
	var p := _panel()
	cols.add_child(p)
	var form := VBoxContainer.new()
	form.add_theme_constant_override("separation", 4)
	p.add_child(form)
	_addr = _field(form, "Server address or invite code", "127.0.0.1:7777")
	_addr.placeholder_text = "host:port, or paste a driftwide:// invite"
	_invite_note = _label("", 13, Color(0.6, 1.0, 0.75))
	_invite_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_invite_note.custom_minimum_size = Vector2(380, 0)
	_invite_note.visible = false
	form.add_child(_invite_note)
	_addr.text_changed.connect(func(_t: String) -> void: _update_invite_note())
	_name = _field(form, "Nickname", "Islander")
	_name.max_length = 16
	_name_preview = _label("", 13, Color(0.8, 0.9, 0.95))
	form.add_child(_name_preview)
	_name.text_changed.connect(func(_t: String) -> void: _update_name_preview())
	form.add_child(_label("Custom avatar (.glb, optional)", 14, TEAL))
	var row := HBoxContainer.new()
	form.add_child(row)
	_avatar_path = LineEdit.new()
	_avatar_path.custom_minimum_size = Vector2(290, 32)
	_avatar_path.placeholder_text = "leave empty for the default islander"
	row.add_child(_avatar_path)
	var browse := Button.new()
	browse.text = "Browse..."
	browse.pressed.connect(_on_browse)
	row.add_child(browse)
	var go := _button("Set Sail")
	go.pressed.connect(func() -> void:
		var nick := _name.text.strip_edges()
		if not is_valid_nick(nick):
			set_status("Nicknames are 2-16 letters, digits, _ or -.")
			return
		connect_pressed.emit(_addr.text.strip_edges(), nick, _avatar_path.text.strip_edges()))
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	form.add_child(buttons)
	buttons.add_child(go)
	var local := _button("Play locally")
	local.tooltip_text = "Your own private island on this computer, no setup needed"
	local.pressed.connect(func() -> void:
		var nick := _name.text.strip_edges()
		if not is_valid_nick(nick):
			set_status("Nicknames are 2-16 letters, digits, _ or -.")
			return
		local_pressed.emit(nick, _avatar_path.text.strip_edges()))
	buttons.add_child(local)
	_status = _label("", 14, Color(1, 0.95, 0.7))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(380, 0)
	form.add_child(_status)
	_reconnect = Button.new()
	_reconnect.visible = false
	_reconnect.pressed.connect(func() -> void:
		_reconnect.visible = false
		reconnect_pressed.emit())
	form.add_child(_reconnect)
	_forget = Button.new()
	_forget.text = "Forget server (trust its new certificate next time)"
	_forget.visible = false
	_forget.pressed.connect(func() -> void:
		_forget.visible = false
		forget_pressed.emit(str(_forget.get_meta("addr", ""))))
	form.add_child(_forget)
	_fp_label = _label("", 12, Color(0.75, 0.85, 0.9))
	_fp_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_fp_label.custom_minimum_size = Vector2(380, 0)
	form.add_child(_fp_label)
	var copy := Button.new()
	copy.text = "Copy my key fingerprint"
	copy.pressed.connect(func() -> void: DisplayServer.clipboard_set(_fp_label.get_meta("fp", "")))
	# your key is your identity on every server: let people back it up and move it
	var keys := HBoxContainer.new()
	keys.add_theme_constant_override("separation", 8)
	var save_key := Button.new()
	save_key.text = "Save my key..."
	save_key.tooltip_text = "Back up your identity, or move it to another computer.\nAnyone with this file can play as you: keep it private."
	var load_key := Button.new()
	load_key.text = "Use a saved key..."
	load_key.tooltip_text = "Become the identity in a saved key file (your current key is backed up first)."
	keys.add_child(save_key)
	keys.add_child(load_key)
	_key_dialog = FileDialog.new()
	_key_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_key_dialog.filters = PackedStringArray(["*.pem ; Driftwide key"])
	_key_dialog.size = Vector2i(760, 480)
	_key_dialog.theme = _root.theme
	add_child(_key_dialog)
	_key_dialog.file_selected.connect(func(path: String) -> void:
		if _key_dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
			export_key.emit(path)
		else:
			import_key.emit(path))
	save_key.pressed.connect(func() -> void:
		_key_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_key_dialog.title = "Save your key (keep this file private)"
		_key_dialog.current_file = "driftwide-key.pem"
		_key_dialog.popup_centered())
	load_key.pressed.connect(func() -> void:
		_key_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_key_dialog.title = "Choose a saved Driftwide key"
		_key_dialog.popup_centered())
	form.add_child(copy)
	form.add_child(keys)

	# saved servers and servers on this network
	var sp := _panel()
	sp.custom_minimum_size = Vector2(340, 0)
	cols.add_child(sp)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 4)
	sp.add_child(sv)
	sv.add_child(_label("Your servers", 18, SUNSET))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(320, 230)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sv.add_child(scroll)
	_saved_box = VBoxContainer.new()
	_saved_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_saved_box)
	sv.add_child(_label("On your network", 18, SUNSET))
	_lan_box = VBoxContainer.new()
	sv.add_child(_lan_box)
	set_lan([])

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = PackedStringArray(["*.glb ; Binary glTF"])
	_file_dialog.size = Vector2i(800, 500)
	_file_dialog.file_selected.connect(func(path: String) -> void: _avatar_path.text = path)
	_file_dialog.theme = _root.theme
	add_child(_file_dialog)


static func is_valid_nick(s: String) -> bool:
	if s.length() < 2 or s.length() > 16:
		return false
	for ch in s:
		if not (ch == "_" or ch == "-" or (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")):
			return false
	return true


func _update_name_preview() -> void:
	var nick := _name.text.strip_edges()
	if is_valid_nick(nick):
		_name_preview.text = "You'll appear as  %s#%s  (the tag comes from your key, so nobody can copy it)" % [nick, _tag]
	else:
		_name_preview.text = "2-16 letters, digits, _ or -"


func _on_browse() -> void:
	_file_dialog.popup_centered()


func show_title(fp_hex: String, settings: Dictionary) -> void:
	_title.visible = true
	_hud.visible = false
	_fp_label.text = "Your key fingerprint: " + fp_hex
	_fp_label.set_meta("fp", fp_hex)
	_tag = fp_hex.substr(0, 6)
	_addr.text = str(settings.get("address", _addr.text))
	_update_invite_note()
	_name.text = str(settings.get("name", _name.text))
	_update_name_preview()
	_avatar_path.text = str(settings.get("avatar", ""))


func _update_invite_note() -> void:
	var inv := ServerList.parse_invite(_addr.text)
	_invite_note.visible = not inv.is_empty()
	if not inv.is_empty():
		var nm := str(inv["name"]) if str(inv["name"]) != "" else str(inv["address"])
		_invite_note.text = "Invite to %s: its identity will be checked against the code." % nm


## The form's nickname and avatar, for joining from the server lists.
func _join(code: String) -> void:
	var nick := _name.text.strip_edges()
	if not is_valid_nick(nick):
		set_status("Pick a nickname first: 2-16 letters, digits, _ or -.")
		return
	connect_pressed.emit(code, nick, _avatar_path.text.strip_edges())


func _server_row(parent: Control, title: String, detail: String, code: String, removable: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var txt := VBoxContainer.new()
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(txt)
	var t := _label(title, 15, Color(1, 0.97, 0.9))
	t.clip_text = true
	t.custom_minimum_size = Vector2(180, 0)
	txt.add_child(t)
	var d := _label(detail, 12, Color(0.7, 0.82, 0.88))
	d.clip_text = true
	d.custom_minimum_size = Vector2(180, 0)
	txt.add_child(d)
	var join := Button.new()
	join.text = "Join"
	join.pressed.connect(func() -> void: _join(code))
	row.add_child(join)
	if removable != "":
		var rm := Button.new()
		rm.text = "x"
		rm.tooltip_text = "Remove from your servers"
		rm.pressed.connect(func() -> void: remove_server.emit(removable))
		row.add_child(rm)


## Saved servers: [{address, name, fp, last}]
func set_saved(list: Array) -> void:
	for c in _saved_box.get_children():
		c.queue_free()
	if list.is_empty():
		var l := _label("Servers you join are saved here.\nPaste an invite code on the left to add one.", 13, Color(0.7, 0.82, 0.88))
		_saved_box.add_child(l)
		return
	for e in list:
		var addr := str(e["address"])
		var nm := str(e["name"]) if str(e["name"]) != "" else addr
		var when := ""
		if int(e["last"]) > 0:
			when = "  ·  " + Time.get_date_string_from_unix_time(int(e["last"]))
		var code := ServerList.make_invite(addr, str(e["fp"]), nm) if str(e["fp"]) != "" else addr
		_server_row(_saved_box, nm, addr + when, code, addr)


## LAN servers: [{address, name, players, max, fp, motd}]
func set_lan(list: Array) -> void:
	for c in _lan_box.get_children():
		c.queue_free()
	if list.is_empty():
		_lan_box.add_child(_label("Looking for servers on this network...", 13, Color(0.7, 0.82, 0.88)))
		return
	for e in list:
		var addr := str(e["address"])
		var code := ServerList.make_invite(addr, str(e["fp"]), str(e["name"])) if str(e["fp"]) != "" else addr
		var who := "%d/%d online" % [int(e["players"]), int(e["max"])]
		_server_row(_lan_box, str(e["name"]), "%s  ·  %s" % [addr, who], code, "")


func set_status(t: String) -> void:
	_status.text = t


func toggle_perf() -> void:
	_perf.visible = not _perf.visible


func set_perf(text: String) -> void:
	_perf.text = text


## Offers a one-click way back after an unexpected disconnect ("" hides it).
func show_reconnect(label: String) -> void:
	_reconnect.visible = label != ""
	_reconnect.text = "Reconnect to " + label


func show_forget(addr: String) -> void:
	_forget.set_meta("addr", addr)
	_forget.visible = true


# ------------------------------------------------------------ HUD

func _build_hud() -> void:
	_hud = Control.new()
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.visible = false
	_root.add_child(_hud)

	var tl := VBoxContainer.new()
	tl.position = Vector2(14, 10)
	_hud.add_child(tl)
	_server_label = _label("", 18, SUNSET)
	tl.add_child(_server_label)
	_coords = _label("", 14, Color(0.9, 0.95, 1.0))
	tl.add_child(_coords)
	_position = _label("", 14, Color(1.0, 0.92, 0.6))
	_position.visible = false
	_position.add_theme_constant_override("outline_size", 5)
	_position.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	tl.add_child(_position)
	_event_line = _label("", 14, Color(1.0, 0.72, 0.85))
	_event_line.visible = false
	_event_line.add_theme_constant_override("outline_size", 5)
	_event_line.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	tl.add_child(_event_line)
	_talk_label = _label("Talking (people within 40 m hear you)", 15, Color(0.55, 1.0, 0.75))
	_talk_label.visible = false
	_talk_label.add_theme_constant_override("outline_size", 5)
	_talk_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	tl.add_child(_talk_label)
	_perf = _label("", 13, Color(0.75, 1.0, 0.75))
	_perf.visible = false
	tl.add_child(_perf)

	var cross := _label("+", 22, Color(1, 1, 1, 0.7))
	cross.set_anchors_preset(Control.PRESET_CENTER)
	cross.position -= Vector2(6, 14)
	_hud.add_child(cross)
	# "F  Sit" / "F  Open the door": what pressing F would do right now
	_use_hint = _label("", 17, Color(1.0, 0.95, 0.82))
	_use_hint.set_anchors_preset(Control.PRESET_CENTER)
	_use_hint.custom_minimum_size = Vector2(400, 0)
	_use_hint.position = Vector2(-200, 40)
	_use_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_use_hint.add_theme_constant_override("outline_size", 6)
	_use_hint.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	_hud.add_child(_use_hint)

	_stamina_box = VBoxContainer.new()
	_stamina_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_stamina_box.position = Vector2(-160, 14)
	_stamina_box.custom_minimum_size = Vector2(320, 0)
	_stamina_box.visible = false
	_hud.add_child(_stamina_box)
	_uncharted_label = _label("UNCHARTED WATERS · swim at your own risk", 16, Color(1, 0.55, 0.45))
	_uncharted_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stamina_box.add_child(_uncharted_label)
	_stamina = ProgressBar.new()
	_stamina.max_value = 1.0
	_stamina.show_percentage = false
	_stamina.custom_minimum_size = Vector2(320, 14)
	var fill := StyleBoxFlat.new()
	fill.bg_color = SUNSET
	fill.set_corner_radius_all(6)
	_stamina.add_theme_stylebox_override("fill", fill)
	var sbg := StyleBoxFlat.new()
	sbg.bg_color = Color(0, 0, 0, 0.5)
	sbg.set_corner_radius_all(6)
	_stamina.add_theme_stylebox_override("background", sbg)
	_stamina_box.add_child(_stamina)

	var chat := VBoxContainer.new()
	chat.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	chat.position = Vector2(12, -250)
	chat.custom_minimum_size = Vector2(520, 230)
	chat.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(chat)
	_chat_log = RichTextLabel.new()
	_chat_log.bbcode_enabled = true
	_chat_log.scroll_following = true
	_chat_log.custom_minimum_size = Vector2(520, 190)
	_chat_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chat_log.add_theme_constant_override("outline_size", 4)
	_chat_log.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_chat_log.add_theme_font_size_override("normal_font_size", 15)
	chat.add_child(_chat_log)
	_chat_input = LineEdit.new()
	_chat_input.placeholder_text = "Say something (Enter to send, Esc to cancel, /help for commands)"
	_chat_input.visible = false
	_chat_input.max_length = 240
	_chat_input.text_submitted.connect(_on_chat_submit)
	_chat_input.focus_exited.connect(close_chat)
	chat.add_child(_chat_input)

	_build_label = _label("", 16, Color(1, 1, 0.85))
	_build_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_build_label.position = Vector2(-260, -48)
	_build_label.custom_minimum_size = Vector2(520, 0)
	_build_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hud.add_child(_build_label)

	_toast = _label("", 26, SUNSET)
	_toast.set_anchors_preset(Control.PRESET_CENTER)
	_toast.position = Vector2(-400, -140)
	_toast.custom_minimum_size = Vector2(800, 0)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_constant_override("outline_size", 8)
	_hud.add_child(_toast)

	_players_text = _make_side_panel("players", "Online")
	_journal_text = _make_side_panel("journal", "Explorer's Journal")
	var help := _make_side_panel("help", "How to play")
	help.text = """[b]WASD[/b] move   [b]Shift[/b] run   [b]Space[/b] jump / swim up   [b]Ctrl[/b] dive
[b]Double-tap Space[/b] fly (Space up, Ctrl down, Shift fast; land to stop)
[b]Hold Space while falling[/b] glide (W faster, S slower, Ctrl dive; let go to drop)
[b]F[/b] use: sit on seats, open doors, switch lamps and fires, play the jukebox, choose a frame's photo; at the water's edge, fish
   ride a zipline (posts of the same colour link up), water a garden, sign a guestbook, step through a portal
   play an instrument: then [b]1-8[/b] play notes (F or Esc stops)
[b]Hold Y[/b] talk: voice chat to players within 40 m (volume in Settings)
[b]M[/b] mini map zoom / hide   [b]O[/b] plot panel   [b]Esc[/b] menu: settings, Spots, players
[b]F2[/b] photo mode (take a picture, then [b]P[/b] sends it as a postcard)   [b]F12[/b] screenshot   [b]F3[/b] performance info   [b]F4[/b] coordinates (Ctrl+F4 copies a /goto)
[b]Mouse[/b] look   [b]Wheel[/b] zoom   [b]V[/b] first person
[b]T[/b] or [b]Enter[/b] chat   [b]Tab[/b] who's online   [b]J[/b] journal
[b]1 2 3[/b] wave / dance / sit   [b]4 5 6[/b] happy / angry / surprised face
[b]B[/b] build mode, then [b]G[/b] catalog (64 pieces)  [b]Q/E[/b] piece  [b]R[/b] rotate 15° (Shift back)  [b]C[/b] colour
   [b]LMB[/b] place  [b]RMB[/b] remove  [b]MMB[/b] pick  [b]N[/b] grid size  [b]Shift+wheel[/b] height  [b]Z[/b] undo
   [b]P[/b] paint  [b]K[/b] copy an area (two clicks)  [b]L[/b] paste  /bp save|load NAME blueprints  /bp send NAME PLAYER
   Aim at a piece and the new one snaps flush against it.
[b]H[/b] terrain mode: [b]1-8[/b] raise / lower / smooth / flatten / paint / dig water / restore / clear plants
   hold [b]LMB[/b] to sculpt, [b]RMB[/b] for the opposite, [b][ ][/b] brush size, [b]- =[/b] strength, [b]C[/b] ground material, [b]Z[/b] undo
   Dig below sea level and water flows in: make ponds, canals and moats.
   [b]X[/b] plant-clearing brush: sweep with LMB to clear wild plants, RMB regrows, [b][ ][/b] or Shift+wheel size, X again to stop.
Everyone appears as [b]nickname#tag[/b]; the tag comes from your key. [b]/name[/b] changes your nickname.
   When two people share a nickname, use the tag: [b]/w Kai#3fa91c hi[/b]
[b]/claim[/b] makes the chunk your plot, [b]/trust name[/b] lets friends build there
[b]/landmark make NAME[/b] hides a landmark on your plot: no marker, others find it by walking up to it
[b]/event 30 Beach party[/b] posts an event where you stand (30 min; or 2h, 1d, now)  /event list  /event go N
[b]/back[/b] returns through the last portal you took
[b]/heart[/b] gives the plot you're on a heart  [b]/showcase[/b] the most-loved builds  /showcase go N
[b]/pet parrot[/b] a critter from your journal follows you (birds, hermit crab, sea turtle)  /pet off
[b]F1[/b] this help

Glowing landmarks are scattered across the islands: find them first and
your name goes in everyone's journal. Past the charted world lie
[color=#ff8c70]Uncharted Waters[/color]: nothing there is saved, and the
current will drag you under if your stamina runs out."""


func _make_side_panel(key: String, caption: String) -> RichTextLabel:
	var p := _panel(0.88)
	p.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	p.position = Vector2(-440, -220)
	p.custom_minimum_size = Vector2(420, 440)
	p.visible = false
	_hud.add_child(p)
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(_label(caption, 20, SUNSET))
	var t := RichTextLabel.new()
	t.bbcode_enabled = true
	t.size_flags_vertical = Control.SIZE_EXPAND_FILL
	t.add_theme_font_size_override("normal_font_size", 14)
	v.add_child(t)
	_panels[key] = p
	return t


func add_to_hud(n: Control) -> void:
	_hud.add_child(n)


func show_hud(server_name: String) -> void:
	_title.visible = false
	_hud.visible = true
	_server_label.text = server_name


func toggle_panel(key: String) -> void:
	for k in _panels:
		_panels[k].visible = (k == key) and not _panels[k].visible


func set_coords(t: String) -> void:
	_coords.text = t


func show_coords(on: bool) -> void:
	if _position:
		_position.visible = on


func set_position_info(t: String) -> void:
	if _position:
		_position.text = t


func set_stamina(v: float, shown: bool) -> void:
	_stamina_box.visible = shown
	_stamina.value = v


func set_build(st: Dictionary) -> void:
	if not bool(st.get("active", false)):
		_build_label.text = ""
		if catalog_open:
			toggle_catalog()
		return
	var grid: float = st["grid"]
	var gtxt := "free" if grid <= 0.0 else ("%sm" % str(grid))
	var line1 := ""
	match str(st["tool"]):
		"Place": line1 = "%s  ·  %d°  ·  %s" % [Pieces.piece_name(int(st["kind"])), int(st["rot"]) * 15, Pieces.COLOR_NAMES[int(st["color"])]]
		"Paint": line1 = "PAINT with %s  (click pieces)" % Pieces.COLOR_NAMES[int(st["color"])]
		"Select": line1 = "COPY: click the second corner" if bool(st["sel"]) else "COPY: click one corner of the area"
		"Paste": line1 = "PASTE %d pieces  ·  R turns it" % int(st["clip"])
	var y: float = st["y"]
	_build_label.text = "BUILD  ·  %s  ·  grid %s%s\nG catalog  Q/E piece  R rotate  C colour  N grid  Shift+wheel height  P paint  K copy  L paste  Z undo  MMB pick  B exit" % [
		line1, gtxt, ("  ·  height %+.2fm" % y) if absf(y) > 0.001 else ""]
	for i in _swatches.size():
		(_swatches[i] as Button).button_pressed = i == int(st["color"])


func set_terrain(st: Dictionary) -> void:
	var extra := ""
	match str(st["tool"]):
		"Paint": extra = "  ·  %s" % st["material"]
		"Flatten": extra = "  ·  to %.1f m (MMB samples)" % float(st["flatten"])
	_build_label.text = "TERRAIN  ·  %s%s  ·  brush %d m  ·  strength %s\n1 Raise  2 Lower  3 Smooth  4 Flatten  5 Paint  6 Dig Water  7 Restore  8 Clear Plants   LMB apply  RMB opposite   [ ] size   - = strength   C material   Z undo   H exit" % [
		str(st["tool"]), extra, int(st["radius"]), str(st["strength"])]


func _build_catalog() -> void:
	_catalog = _panel(0.92)
	_catalog.set_anchors_preset(Control.PRESET_CENTER)
	_catalog.position = Vector2(-330, -240)
	_catalog.custom_minimum_size = Vector2(660, 480)
	_catalog.visible = false
	_hud.add_child(_catalog)
	var v := VBoxContainer.new()
	_catalog.add_child(v)
	v.add_child(_label("Build Catalog", 22, SUNSET))
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(tabs)
	for ci in Pieces.CATEGORIES.size():
		var scroll := ScrollContainer.new()
		scroll.name = Pieces.CATEGORIES[ci]
		tabs.add_child(scroll)
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 8)
		scroll.add_child(grid)
		for k in Pieces.kinds_in(ci):
			var b := Button.new()
			b.text = Pieces.piece_name(k)
			b.custom_minimum_size = Vector2(200, 40)
			b.pressed.connect(func() -> void:
				piece_chosen.emit(k)
				toggle_catalog())
			grid.add_child(b)
	v.add_child(_label("Colour", 16, TEAL))
	var row := HBoxContainer.new()
	v.add_child(row)
	for i in Pieces.COLORS.size():
		var sw := Button.new()
		sw.toggle_mode = true
		sw.custom_minimum_size = Vector2(34, 34)
		sw.tooltip_text = Pieces.COLOR_NAMES[i]
		var sb := StyleBoxFlat.new()
		sb.bg_color = Pieces.COLORS[i]
		sb.set_corner_radius_all(6)
		var sbp := sb.duplicate() as StyleBoxFlat
		sbp.set_border_width_all(3)
		sbp.border_color = Color.WHITE
		sw.add_theme_stylebox_override("normal", sb)
		sw.add_theme_stylebox_override("hover", sbp)
		sw.add_theme_stylebox_override("pressed", sbp)
		sw.pressed.connect(func() -> void: color_chosen.emit(i))
		row.add_child(sw)
		_swatches.append(sw)


func toggle_catalog() -> void:
	if _catalog == null:
		_build_catalog()
	catalog_open = not catalog_open
	_catalog.visible = catalog_open


# ------------------------------------------------------------ pause / settings

const RENDER_HEIGHTS := [180, 240, 360, 480]
const WOBBLE := ["Off", "Subtle", "Classic PS2"]


func _build_pause() -> void:
	_pause = _panel(0.94)
	_pause.set_anchors_preset(Control.PRESET_CENTER)
	_pause.position = Vector2(-280, -300)
	_pause.custom_minimum_size = Vector2(560, 600)
	_pause.visible = false
	_root.add_child(_pause)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	_pause.add_child(outer)
	var t := _label("Paused", 28, SUNSET)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(t)
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(tabs)
	var v := VBoxContainer.new()
	v.name = "Settings"
	v.add_theme_constant_override("separation", 6)
	tabs.add_child(v)
	_spots_box = VBoxContainer.new()
	_spots_box.name = "Spots"
	tabs.add_child(_spots_box)
	_players_box = VBoxContainer.new()
	_players_box.name = "Players"
	tabs.add_child(_players_box)
	var inbox := VBoxContainer.new()
	inbox.name = "Postcards"
	tabs.add_child(inbox)
	postcards.attach_inbox(inbox)
	_opts["mouse_sens"] = _slider(v, "Mouse sensitivity", 1, 20, 1)
	_opts["invert_y"] = _check(v, "Invert mouse Y")
	_opts["fov"] = _slider(v, "Field of view", 55, 100, 1)
	_opts["render_height"] = _choice(v, "Resolution", ["180 lines (extra chunky)", "240 lines (PS2)", "360 lines", "480 lines (sharp)"])
	_opts["wobble"] = _choice(v, "Vertex wobble", WOBBLE)
	_opts["dither"] = _check(v, "Colour dithering")
	_opts["volume"] = _slider(v, "Master volume", 0, 100, 1)
	_opts["ambience"] = _slider(v, "Ambience volume", 0, 100, 1)
	_opts["sfx_volume"] = _slider(v, "Effects volume", 0, 100, 1)
	_opts["view_distance"] = _choice(v, "View distance", ["Short (fastest)", "Medium", "Full (server's)"])
	_opts["plant_detail"] = _choice(v, "Plants drawn", ["All", "Half", "Few (fastest)"])
	_opts["radio_mode"] = _choice(v, "Plot radio", ["Off", "Ask first (/radio)", "Always play"])
	_opts["radio_volume"] = _slider(v, "Radio volume", 0, 100, 1)
	_opts["voice_volume"] = _slider(v, "Voice chat volume (0: off)", 0, 100, 1)
	var inv := Button.new()
	inv.text = "Copy invite code (for friends)"
	inv.pressed.connect(func() -> void: invite_pressed.emit())
	v.add_child(inv)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	outer.add_child(row)
	var resume := _button("Resume")
	resume.pressed.connect(func() -> void: resume_pressed.emit())
	row.add_child(resume)
	var disc := _button("Disconnect")
	disc.pressed.connect(func() -> void: disconnect_pressed.emit())
	row.add_child(disc)
	var quit := _button("Quit")
	quit.pressed.connect(func() -> void: quit_pressed.emit())
	row.add_child(quit)
	outer.add_child(_label("Esc resumes · O plot panel · F2 photo mode · F12 screenshot · M mini map", 12, Color(0.75, 0.85, 0.9)))


func _row(parent: Control, caption: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	var l := _label(caption, 15, Color(0.9, 0.95, 1))
	l.custom_minimum_size = Vector2(170, 0)
	h.add_child(l)
	parent.add_child(h)
	return h


func _slider(parent: Control, caption: String, lo: float, hi: float, step: float) -> HSlider:
	var h := _row(parent, caption)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(230, 24)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(func(_v: float) -> void: _emit_settings())
	h.add_child(s)
	return s


func _check(parent: Control, caption: String) -> CheckBox:
	var h := _row(parent, caption)
	var c := CheckBox.new()
	c.toggled.connect(func(_on: bool) -> void: _emit_settings())
	h.add_child(c)
	return c


func _choice(parent: Control, caption: String, items: Array) -> OptionButton:
	var h := _row(parent, caption)
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.item_selected.connect(func(_i: int) -> void: _emit_settings())
	h.add_child(o)
	return o


var _loading_settings := false

func _emit_settings() -> void:
	if _loading_settings:
		return
	_settings = {
		"mouse_sens": (_opts["mouse_sens"] as HSlider).value * 0.0005,
		"invert_y": (_opts["invert_y"] as CheckBox).button_pressed,
		"fov": (_opts["fov"] as HSlider).value,
		"render_height": RENDER_HEIGHTS[(_opts["render_height"] as OptionButton).selected],
		"wobble": (_opts["wobble"] as OptionButton).selected,
		"dither": (_opts["dither"] as CheckBox).button_pressed,
		"volume": (_opts["volume"] as HSlider).value,
		"ambience": (_opts["ambience"] as HSlider).value,
		"sfx_volume": (_opts["sfx_volume"] as HSlider).value,
		"radio_mode": (_opts["radio_mode"] as OptionButton).selected,
		"view_distance": (_opts["view_distance"] as OptionButton).selected,
		"plant_detail": (_opts["plant_detail"] as OptionButton).selected,
		"radio_volume": (_opts["radio_volume"] as HSlider).value,
		"voice_volume": (_opts["voice_volume"] as HSlider).value,
	}
	settings_changed.emit(_settings)


func show_pause(s: Dictionary) -> void:
	if _pause == null:
		_build_pause()
	_loading_settings = true
	(_opts["mouse_sens"] as HSlider).value = float(s.get("mouse_sens", 0.004)) / 0.0005
	(_opts["invert_y"] as CheckBox).button_pressed = bool(s.get("invert_y", false))
	(_opts["fov"] as HSlider).value = float(s.get("fov", 70))
	(_opts["render_height"] as OptionButton).selected = maxi(RENDER_HEIGHTS.find(int(s.get("render_height", 240))), 0)
	(_opts["wobble"] as OptionButton).selected = clampi(int(s.get("wobble", 2)), 0, 2)
	(_opts["dither"] as CheckBox).button_pressed = bool(s.get("dither", true))
	(_opts["volume"] as HSlider).value = float(s.get("volume", 80))
	(_opts["ambience"] as HSlider).value = float(s.get("ambience", 100))
	(_opts["sfx_volume"] as HSlider).value = float(s.get("sfx_volume", 80))
	(_opts["radio_mode"] as OptionButton).selected = clampi(int(s.get("radio_mode", 1)), 0, 2)
	(_opts["view_distance"] as OptionButton).selected = clampi(int(s.get("view_distance", 2)), 0, 2)
	(_opts["plant_detail"] as OptionButton).selected = clampi(int(s.get("plant_detail", 0)), 0, 2)
	(_opts["radio_volume"] as HSlider).value = float(s.get("radio_volume", 70))
	(_opts["voice_volume"] as HSlider).value = float(s.get("voice_volume", 80))
	_loading_settings = false
	pause_open = true
	_pause.visible = true


## Fills the Spots and Players tabs. Only rebuilds when something changed,
## so open drop-downs aren't reset under the mouse.
func set_menu_data(spots: Array, me_c: Vector2i, me_l: Vector3, my_name: String, players: Array, roles: Array, can: Callable) -> void:
	if _pause == null:
		_build_pause()
	var key := JSON.stringify([spots, [floori(me_c.x / 8.0), floori(me_c.y / 8.0)], players, roles, can.call("kick"), can.call("mute"), can.call("roles"), can.call("manage_spots")])
	if key == _menu_key:
		return
	_menu_key = key
	var say := func(text: String) -> void: menu_command.emit(text)
	var go := func(id: int) -> void: travel_spot.emit(id)
	MenuTabs.fill_spots(_spots_box, spots, me_c, me_l, my_name, bool(can.call("manage_spots")), say, go)
	MenuTabs.fill_players(_players_box, players, roles, can, say)


func toggle_plot_panel(c: Vector2i, info) -> void:
	if plot_panel == null:
		plot_panel = PlotPanel.new()
		_root.add_child(plot_panel)
		plot_panel.command.connect(func(text: String) -> void: menu_command.emit(text))
		plot_panel.closed.connect(func() -> void: plot_panel.visible = false)
	if plot_panel.visible:
		plot_panel.visible = false
	else:
		plot_panel.show_for(c, info)


func hide_pause() -> void:
	pause_open = false
	if _pause:
		_pause.visible = false


func _build_prompt() -> void:
	_prompt = _panel(0.95)
	_prompt.set_anchors_preset(Control.PRESET_CENTER)
	_prompt.position = Vector2(-220, -60)
	_prompt.custom_minimum_size = Vector2(440, 0)
	_prompt.visible = false
	_hud.add_child(_prompt)
	var v := VBoxContainer.new()
	_prompt.add_child(v)
	_prompt_title = _label("", 18, SUNSET)
	v.add_child(_prompt_title)
	_prompt_edit = LineEdit.new()
	_prompt_edit.max_length = 60
	_prompt_edit.placeholder_text = "Enter to place, Esc to cancel"
	_prompt_edit.text_submitted.connect(func(t: String) -> void:
		close_prompt()
		if t.strip_edges() != "":
			text_entered.emit(t))
	v.add_child(_prompt_edit)


func ask_text(title: String) -> void:
	if _prompt == null:
		_build_prompt()
	prompt_open = true
	_prompt_title.text = title
	_prompt_edit.text = ""
	_prompt.visible = true
	_prompt_edit.grab_focus()


func close_prompt() -> void:
	if _prompt:
		prompt_open = false
		_prompt.visible = false
		_prompt_edit.release_focus()


func set_use_hint(t: String) -> void:
	if _use_hint and _use_hint.text != t:
		_use_hint.text = t


func toast(t: String) -> void:
	_toast.text = t
	_toast_t = 5.0
	_toast.modulate.a = 1.0


func set_players(names: Array, max_players: int = 0) -> void:
	var head := "[color=#ffb060]%d%s online[/color]\n" % [names.size(), ("/%d" % max_players) if max_players > 0 else ""]
	_players_text.text = head + "\n".join(names)


func set_journal(entries: Array) -> void:
	var lines: Array = []
	var made: Array = []
	for e in entries:
		var c: Array = e.get("c", [0, 0])
		if str(e.get("type", "")) == "made":
			# hidden by another player: who made it, and how to get back
			made.append("[color=#9fe0c0]%s[/color]\n   made by %s · /landmark go %s" % [e.get("name", "?"), e.get("made_by", "?"), e.get("name", "")])
		else:
			lines.append("[color=#ffb060]%s[/color]\n   chunk %d, %d · first found by %s" % [e.get("name", "?"), int(c[0]), int(c[1]), e.get("first_by", "?")])
	_journal_landmarks = "You haven't found any landmarks yet. Look for the glow." if lines.is_empty() else "\n".join(lines)
	if not made.is_empty():
		_journal_landmarks += "\n\n[b]Hidden by players[/b]\n" + "\n".join(made)
	_show_journal()


## The collection half of the journal: what you've spotted, and hints for
## what you haven't (press F when you see a critter or flower).
func set_collection(seen: Array, on: bool = true, caught: Dictionary = {}) -> void:
	var lines: Array = ["[b]Collection[/b]  %d of %d spotted   [color=#9fb4c8](F to note one down)[/color]" % [seen.size(), Wildlife.SPECIES.size()]]
	if not on:
		lines[0] = "[b]Collection[/b]  %d of %d spotted   [color=#9fb4c8](critters are turned off on this server; your journal is kept)[/color]" % [seen.size(), Wildlife.SPECIES.size()]
	for cat in Wildlife.CATS:
		var row: Array = []
		for sp in Wildlife.SPECIES:
			if sp["cat"] != cat:
				continue
			if seen.has(sp["id"]):
				var times := int(caught.get(sp["id"], 0))
				row.append("[color=#ffb060]%s[/color]" % sp["name"] + ("  [color=#9fb4c8]×%d[/color]" % times if times > 0 else ""))
			elif float(sp.get("min", 0.0)) > 0.0:
				row.append("[color=#7d8a96]??? (far out, %d km+)[/color]" % int(float(sp["min"]) / 1000.0))
			elif bool(sp.get("night", false)):
				row.append("[color=#7d8a96]??? (after dark)[/color]")
			else:
				row.append("[color=#7d8a96]???[/color]")
		lines.append("[color=#c8e6ff]%s:[/color] %s" % [Wildlife.CAT_NAMES[cat], ", ".join(row)])
	_journal_collection = "\n".join(lines)
	_show_journal()


func _show_journal() -> void:
	var parts: Array = []
	if _journal_collection != "":
		parts.append(_journal_collection)
	parts.append("[b]Landmarks[/b]\n" + _journal_landmarks)
	_journal_text.text = "\n\n".join(parts)


# ------------------------------------------------------------ chat

func open_chat(prefix := "") -> void:
	chat_open = true
	_chat_input.visible = true
	_chat_input.text = prefix
	_chat_input.grab_focus()
	_chat_input.caret_column = prefix.length()


func close_chat() -> void:
	chat_open = false
	_chat_input.release_focus()
	_chat_input.visible = false


func _on_chat_submit(t: String) -> void:
	if t.strip_edges() != "":
		chat_submitted.emit(t)
	close_chat()


func add_chat(kind: String, from: String, text: String, pre: String = "", pre_color: String = "") -> void:
	var safe := text.replace("[", "[lb]")
	var who := from.replace("[", "[lb]")
	var tag_at := who.rfind("#")
	if tag_at > 0:
		# nickname in the line's colour, #tag softer
		who = "%s[color=#8aa0aa]%s[/color]" % [who.substr(0, tag_at), who.substr(tag_at)]
	if pre != "":
		# role prefix, e.g. [Mod], in the role's colour
		var pc := pre_color if pre_color.is_valid_html_color() else "#d0d0d0"
		who = "[color=%s][lb]%s][/color] %s" % [pc, pre.replace("[", "[lb]"), who]
	var line := ""
	match kind:
		"say": line = "[color=#9ff3f0]%s:[/color] %s" % [who, safe]
		"shout": line = "[color=#ffb060][b]%s shouts:[/b][/color] %s" % [who, safe]
		"whisper": line = "[color=#e0a0ff][i]%s whispers: %s[/i][/color]" % [who, safe]
		"emote": line = "[color=#c8f0a0]* %s %s[/color]" % [who, safe]
		"event": line = "[color=#ffd24a][b]%s[/b][/color]" % safe
		_: line = "[color=#b0c4cc]%s[/color]" % safe
	_chat_log.append_text(line + "\n")


func _process(delta: float) -> void:
	if _toast_t > 0.0:
		_toast_t -= delta
		_toast.modulate.a = clampf(_toast_t, 0.0, 1.0)


# ------------------------------------------------------------ events

func set_events(list: Array) -> void:
	events = list
	_events_t = 0.0


static func until_text(secs: float) -> String:
	if secs <= 0.0:
		return "happening now"
	if secs < 3600.0:
		return "in %d min" % maxi(1, ceili(secs / 60.0))
	if secs < 48.0 * 3600.0:
		return "in %dh %02dm" % [int(secs / 3600.0), int(fmod(secs, 3600.0) / 60.0)]
	return "in %d days" % int(secs / 86400.0)


## The soonest event in the next day, counting down (once a second).
func tick_events(delta: float) -> void:
	_events_t -= delta
	if _events_t > 0.0 or _event_line == null:
		return
	_events_t = 1.0
	var now := Garden.now()
	var best = null
	for e in events:
		var at := float(e.get("at", 0))
		if at - now < 86400.0 and (best == null or at < float(best.get("at", 0))):
			best = e
	if best == null:
		_event_line.visible = false
		return
	_event_line.visible = true
	_event_line.text = "Event: %s, %s  (/event go %d)" % [str(best.get("title", "")),
		until_text(float(best.get("at", 0)) - now), int(best.get("id", 0))]


func set_talking(on: bool) -> void:
	if _talk_label:
		_talk_label.visible = on
