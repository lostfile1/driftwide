class_name DriftTheme
extends RefCounted
## One look for every menu: deep-sea glass panels, chunky rounded buttons
## with a bright rim (that late-2000s gloss), sunset-orange highlights.
## Applied to the UI root, so every control inherits it; "primary" buttons
## (Set Sail, Resume...) use the orange variant from GameUI._button().

const TEAL := Color(0.25, 0.85, 0.85)
const SUNSET := Color(1.0, 0.62, 0.25)
const DEEP := Color(0.04, 0.12, 0.17)
const INK := Color(0.96, 0.98, 1.0)
const DIM := Color(0.7, 0.82, 0.88)


static func _box(bg: Color, border: Color, radius: int, bw: int = 2, pad_x: int = 10, pad_y: int = 5) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.border_width_top = bw + 1          # brighter-looking top rim
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	sb.anti_aliasing = true
	return sb


static func make() -> Theme:
	var t := Theme.new()
	t.default_font_size = 16

	# labels: white with a dark outline, readable over any sky
	t.set_color("font_color", "Label", INK)
	t.set_color("font_outline_color", "Label", Color(0, 0, 0, 0.85))
	t.set_constant("outline_size", "Label", 4)

	# panels
	var panel := _box(Color(DEEP, 0.9), TEAL, 10, 2, 14, 10)
	panel.shadow_color = Color(0, 0, 0, 0.45)
	panel.shadow_size = 6
	t.set_stylebox("panel", "PanelContainer", panel)
	t.set_stylebox("panel", "Panel", panel)

	# buttons: glassy teal
	var bn := _box(Color(0.1, 0.32, 0.4), Color(0.55, 0.95, 0.95), 12)
	var bh := _box(Color(0.14, 0.45, 0.55), Color(0.8, 1.0, 1.0), 12)
	var bp := _box(Color(0.06, 0.22, 0.28), TEAL, 12)
	var bd := _box(Color(0.12, 0.16, 0.18), Color(0.35, 0.42, 0.45), 12)
	var bf := _box(Color(0, 0, 0, 0), SUNSET, 12)
	bf.draw_center = false
	for cls in ["Button", "OptionButton", "CheckBox", "CheckButton"]:
		t.set_stylebox("normal", cls, bn if cls == "Button" or cls == "OptionButton" else StyleBoxEmpty.new())
		t.set_stylebox("hover", cls, bh if cls == "Button" or cls == "OptionButton" else StyleBoxEmpty.new())
		t.set_stylebox("pressed", cls, bp if cls == "Button" or cls == "OptionButton" else StyleBoxEmpty.new())
		t.set_stylebox("disabled", cls, bd if cls == "Button" or cls == "OptionButton" else StyleBoxEmpty.new())
		t.set_stylebox("focus", cls, bf)
		t.set_color("font_color", cls, INK)
		t.set_color("font_hover_color", cls, Color(1, 1, 0.9))
		t.set_color("font_pressed_color", cls, SUNSET)
		t.set_color("font_disabled_color", cls, Color(0.55, 0.6, 0.62))
		t.set_color("font_outline_color", cls, Color(0, 0, 0, 0.7))
		t.set_constant("outline_size", cls, 3)

	# text fields
	var le := _box(Color(0.02, 0.07, 0.1, 0.95), Color(0.2, 0.55, 0.6), 6, 2, 8, 4)
	var lf := _box(Color(0.02, 0.07, 0.1, 0.95), SUNSET, 6, 2, 8, 4)
	t.set_stylebox("normal", "LineEdit", le)
	t.set_stylebox("focus", "LineEdit", lf)
	t.set_stylebox("read_only", "LineEdit", le)
	t.set_color("font_color", "LineEdit", INK)
	t.set_color("font_placeholder_color", "LineEdit", Color(0.55, 0.65, 0.7))
	t.set_color("caret_color", "LineEdit", SUNSET)
	t.set_color("selection_color", "LineEdit", Color(SUNSET, 0.4))

	# drop-down menus
	var pm := _box(Color(DEEP, 0.98), TEAL, 8, 2, 6, 6)
	t.set_stylebox("panel", "PopupMenu", pm)
	t.set_stylebox("hover", "PopupMenu", _box(Color(0.14, 0.45, 0.55), Color(0, 0, 0, 0), 6, 0, 6, 2))
	t.set_color("font_color", "PopupMenu", INK)
	t.set_color("font_hover_color", "PopupMenu", Color(1, 1, 0.9))

	# sliders
	var track := _box(Color(0.02, 0.07, 0.1), Color(0.2, 0.55, 0.6), 4, 1, 0, 3)
	var fill := _box(SUNSET, SUNSET.lightened(0.3), 4, 1, 0, 3)
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)

	# scroll bars
	var sb_bg := _box(Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 4, 0, 3, 3)
	var sb_grab := _box(Color(0.2, 0.6, 0.65), Color(0.5, 0.9, 0.9), 4, 1, 3, 3)
	for cls in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", cls, sb_bg)
		t.set_stylebox("grabber", cls, sb_grab)
		t.set_stylebox("grabber_highlight", cls, sb_grab)
		t.set_stylebox("grabber_pressed", cls, sb_grab)

	# tabs
	var tab_on := _box(Color(0.1, 0.32, 0.4), TEAL, 8, 2, 14, 5)
	var tab_off := _box(Color(0.03, 0.1, 0.14, 0.9), Color(0.15, 0.4, 0.45), 8, 2, 14, 5)
	var tab_hover := _box(Color(0.08, 0.25, 0.32), Color(0.3, 0.7, 0.75), 8, 2, 14, 5)
	t.set_stylebox("tab_selected", "TabContainer", tab_on)
	t.set_stylebox("tab_unselected", "TabContainer", tab_off)
	t.set_stylebox("tab_hovered", "TabContainer", tab_hover)
	t.set_stylebox("panel", "TabContainer", _box(Color(0, 0, 0, 0.15), Color(0.15, 0.4, 0.45), 8, 1, 10, 8))
	t.set_color("font_selected_color", "TabContainer", SUNSET)
	t.set_color("font_unselected_color", "TabContainer", DIM)
	t.set_color("font_hovered_color", "TabContainer", INK)

	# tooltips
	t.set_stylebox("panel", "TooltipPanel", _box(Color(DEEP, 0.96), SUNSET, 6, 1, 8, 4))
	t.set_color("font_color", "TooltipLabel", INK)

	# rich text (chat, journal, help)
	t.set_color("default_color", "RichTextLabel", INK)
	t.set_color("font_outline_color", "RichTextLabel", Color(0, 0, 0, 0.8))
	t.set_constant("outline_size", "RichTextLabel", 3)
	return t
