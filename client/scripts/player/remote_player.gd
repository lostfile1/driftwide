class_name RemotePlayer
extends Node3D
## Another player, smoothly interpolated between 10 Hz server updates.

var id := 0
var display_name := ""
var avatar: Avatar
var avatar_hash := ""
var color_idx := 0
var _target := Vector3.ZERO
var _target_yaw := 0.0
var _has_target := false
var _tag: Label3D
var _bubble: Label3D
var _bubble_time := 0.0
var _talk: Label3D             # shown while their voice is coming through


func setup(p_id: int, p_name: String, p_color: int) -> void:
	id = p_id
	color_idx = p_color
	avatar = Avatar.new()
	add_child(avatar)
	avatar.build_default(p_color)
	_tag = _label(2.6, 48, Color(1, 1, 0.9))
	_bubble = _label(3.1, 40, Color(1, 1, 1))
	_bubble.visible = false
	set_display_name(p_name)


func _label(y: float, size: int, col: Color) -> Label3D:
	var l := Label3D.new()
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.position.y = y
	l.font_size = size
	l.pixel_size = 0.006
	l.outline_size = 10
	l.modulate = col
	l.no_depth_test = false
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	add_child(l)
	return l


func set_display_name(n: String) -> void:
	display_name = n
	_tag.text = n


func say(text: String) -> void:
	_bubble.text = text if text.length() < 60 else text.substr(0, 57) + "..."
	_bubble.visible = true
	_bubble_time = 6.0


func set_state(scene_pos: Vector3, yaw: float, anim: int, face: int = 0) -> void:
	if not _has_target or scene_pos.distance_to(position) > 20.0:
		position = scene_pos
	_target = scene_pos
	_target_yaw = yaw
	_has_target = true
	avatar.set_anim(anim)
	avatar.set_face(face)


## Called when the world origin shifts, so interpolation targets move too.
func on_origin_shift(off: Vector3) -> void:
	_target -= off


func _process(delta: float) -> void:
	if _has_target:
		position = position.lerp(_target, clampf(delta * 10.0, 0.0, 1.0))
		rotation.y = lerp_angle(rotation.y, _target_yaw, clampf(delta * 10.0, 0.0, 1.0))
	if _bubble_time > 0.0:
		_bubble_time -= delta
		if _bubble_time <= 0.0:
			_bubble.visible = false


## Voice chat: a little sign over their head while you can hear them.
func set_talking(on: bool) -> void:
	if _talk == null:
		if not on:
			return
		_talk = _label(2.95, 40, Color(0.55, 1.0, 0.75))
		_talk.text = "((( talking )))"
	_talk.visible = on
