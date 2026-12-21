class_name Photos
extends Node
## Photos from the server (postcards and Photo Frames), fetched once by id
## and kept as textures. Anything can ask for one with get_texture(); when
## it arrives, `loaded` fires and any frames waiting for it are filled in.
##
## Also turns a screenshot into the small JPEG that gets uploaded.

signal loaded(id: String)

const MAX_W := 360              # postcards are small on purpose (and PS2-ish)
const MAX_BYTES := 90 * 1024

static var inst: Photos

var net: NetClient
var _tex := {}                  # id -> ImageTexture, or false when the photo is gone
var _asked := {}                # id -> true while a request is out
var _waiting := {}              # id -> [MeshInstance3D, ...] frames to fill in


func _enter_tree() -> void:
	inst = self


func _exit_tree() -> void:
	if inst == self:
		inst = null


## The texture for a photo, or null while it's on its way (it's asked for).
func get_texture(id: String) -> ImageTexture:
	if id == "":
		return null
	var t = _tex.get(id)
	if t is ImageTexture:
		return t
	if t == null and not _asked.has(id) and net != null:
		_asked[id] = true
		net.send({"t": "photo_get", "photo": id})
	return null


## Show a photo on a frame's picture (now, or when it arrives).
func show_on(picture: MeshInstance3D, id: String) -> void:
	if picture == null:
		return
	picture.set_meta("photo", id)
	var t := get_texture(id)
	_paint(picture, t, id)
	if t == null and id != "" and not (_tex.get(id) is bool):
		var list: Array = _waiting.get(id, [])
		list.append(weakref(picture))
		_waiting[id] = list


func _paint(picture: MeshInstance3D, t: ImageTexture, id: String) -> void:
	var m := picture.material_override as StandardMaterial3D
	if m == null:
		m = StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		picture.material_override = m
	m.albedo_texture = t
	# empty frame: pale card; waiting or gone: a soft grey
	m.albedo_color = Color.WHITE if t != null else (Color(0.93, 0.9, 0.82) if id == "" else Color(0.55, 0.55, 0.58))


func on_photo(msg: Dictionary) -> void:
	var id := str(msg.get("photo", ""))
	_asked.erase(id)
	if bool(msg.get("gone", false)):
		_tex[id] = false
	else:
		var img := Image.new()
		if img.load_jpg_from_buffer(Marshalls.base64_to_raw(str(msg.get("img", "")))) != OK:
			_tex[id] = false
		else:
			_tex[id] = ImageTexture.create_from_image(img)
	var t = _tex[id]
	for w in _waiting.get(id, []):
		var pic = (w as WeakRef).get_ref()
		if pic != null and is_instance_valid(pic) and str((pic as Node).get_meta("photo", "")) == id:
			_paint(pic as MeshInstance3D, t if t is ImageTexture else null, id)
	_waiting.erase(id)
	loaded.emit(id)


## A screenshot as a small JPEG for the server (base64), or "" if it can't
## be made small enough.
static func to_jpeg_b64(src: Image) -> String:
	var img := src.duplicate() as Image
	img.convert(Image.FORMAT_RGB8)
	if img.get_width() > MAX_W:
		var h := int(round(float(img.get_height()) * MAX_W / img.get_width()))
		img.resize(MAX_W, maxi(1, h), Image.INTERPOLATE_BILINEAR)
	for q in [0.8, 0.65, 0.5, 0.35]:
		var buf := img.save_jpg_to_buffer(q)
		if buf.size() <= MAX_BYTES:
			return Marshalls.raw_to_base64(buf)
	return ""
