class_name PhotoMode
extends Node
## Photo mode (F2): the HUD disappears and a free camera takes over.
## WASD / Space / Ctrl fly, Shift faster, mouse look, wheel zooms (field of
## view), Q/E tilt, left click or F12 saves a picture, Esc or F2 leaves.
## After a picture, P turns it into a postcard (or keeps it for a Photo
## Frame). F12 also takes a normal screenshot any time.

signal exited
signal saved(path: String)
signal postcard(img: Image)     # P after a picture: send it or keep it

const DIR := "user://screenshots"

var world: World
var player: LocalPlayer
var ui: CanvasLayer
var active := false
var _cam: Camera3D
var _yaw := 0.0
var _pitch := 0.0
var _avatar_was_visible := true
var _hint: Label
var _hint_layer: CanvasLayer
var _hint_t := 0.0
var last_image: Image           # the latest picture, for P


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	_hint_layer = CanvasLayer.new()
	_hint_layer.layer = 20
	add_child(_hint_layer)
	_hint = Label.new()
	_hint.position = Vector2(16, 12)
	_hint.add_theme_font_size_override("font_size", 16)
	_hint.add_theme_color_override("font_outline_color", Color.BLACK)
	_hint.add_theme_constant_override("outline_size", 5)
	_hint.visible = false
	_hint_layer.add_child(_hint)


func enter() -> void:
	if active or player == null:
		return
	active = true
	_cam = Camera3D.new()
	world.add_child(_cam)
	_cam.global_transform = player.camera.global_transform
	_cam.fov = player.camera.fov
	_cam.far = player.camera.far
	var e := _cam.global_transform.basis.get_euler()
	_pitch = e.x
	_yaw = e.y
	_cam.current = true
	_avatar_was_visible = player.avatar.visible
	player.avatar.visible = true      # show yourself in your photos
	ui.visible = false
	_say("PHOTO MODE   WASD/Space/Ctrl fly · Shift fast · wheel zoom · Q/E tilt · click or F12 save · Esc exit")


func exit() -> void:
	if not active:
		return
	active = false
	player.camera.current = true
	player.avatar.visible = _avatar_was_visible
	if _cam:
		_cam.queue_free()
		_cam = null
	ui.visible = true
	_hint.visible = false
	exited.emit()


func _say(t: String) -> void:
	_hint.text = t
	_hint.visible = true
	_hint.modulate.a = 1.0
	_hint_t = 4.0


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		var sens := player.mouse_sens
		_yaw -= mm.relative.x * sens
		_pitch = clampf(_pitch - mm.relative.y * sens * (-1.0 if player.invert_y else 1.0), -1.55, 1.55)
	elif event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_P:
		if last_image != null:
			postcard.emit(last_image)
		else:
			_say("Take a picture first (click or F12), then press P to send it as a postcard.")
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP: _cam.fov = clampf(_cam.fov - 3.0, 15.0, 110.0)
			MOUSE_BUTTON_WHEEL_DOWN: _cam.fov = clampf(_cam.fov + 3.0, 15.0, 110.0)
			MOUSE_BUTTON_LEFT: snapshot()


func _process(delta: float) -> void:
	if _hint_t > 0.0:
		_hint_t -= delta
		_hint.modulate.a = clampf(_hint_t, 0.0, 1.0)
	if not active or _cam == null:
		return
	var roll := _cam.rotation.z
	if Input.is_key_pressed(KEY_Q):
		roll += delta * 0.8
	if Input.is_key_pressed(KEY_E):
		roll -= delta * 0.8
	_cam.rotation = Vector3(_pitch, _yaw, roll)
	var iv := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var up := (1.0 if Input.is_action_pressed("jump") else 0.0) - (1.0 if Input.is_action_pressed("dive") else 0.0)
	var speed := 18.0 if Input.is_action_pressed("sprint") else 5.0
	var b := _cam.global_transform.basis
	var move := (b * Vector3(iv.x, 0, iv.y)) + Vector3.UP * up
	_cam.position += move * speed * delta
	# keep the free camera within reach so the world around it stays loaded
	var off := _cam.position - player.position
	if off.length() > 120.0:
		_cam.position = player.position + off.normalized() * 120.0


## Save what's on screen (without the photo-mode hint) as a PNG.
func snapshot() -> void:
	var hint_on := _hint.visible
	_hint.visible = false
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/driftwide_%s.png" % [DIR, Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")]
	img.save_png(path)
	last_image = img
	_hint.visible = hint_on
	_say("Saved " + ProjectSettings.globalize_path(path) + "   ·   P: send it as a postcard, or keep it for a Photo Frame")
	saved.emit(path)
