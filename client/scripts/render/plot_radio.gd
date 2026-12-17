class_name PlotRadio
extends Node
## Internet radio for plots: streams an MP3 station over HTTP(S) while you
## stand inside a plot that has one, and stops when you leave.
##
## Godot can't play an endless MP3 stream directly, so the stream is split
## into MP3 frames as it arrives and packed into short clips (a few seconds
## each). Each clip starts with a few frames repeated from the end of the
## previous one, and two players cross-fade over that overlap, so the
## joins don't click. Only MP3 (audio/mpeg) stations are supported; .m3u
## and .pls playlist links are followed to their first stream.

signal status(text: String)

const SEG_SECS := 4.0          # length of each clip
const START_SEGS := 2          # clips buffered before playback starts
const MAX_SEGS := 8            # more than this queued: we're behind, drop the oldest
const OVERLAP_FRAMES := 8      # ~0.2 s repeated at each join for the cross-fade
const TIMEOUT := 12.0
const MAX_REDIRECTS := 4

var url := ""                  # station currently wanted ("" = off)
var volume := 0.7:
	set(v):
		volume = clampf(v, 0.0, 1.0)
var playing: bool:
	get:
		return _active >= 0 and _players[_active].playing

var _players: Array[AudioStreamPlayer] = []
var _active := -1
var _fade := 0.0               # 0..1 progress of the current cross-fade
var _fading := false
var _master := 0.0             # fades the whole radio in and out
var _stopping := false

var _http: HTTPClient
var _requested := false
var _checked := false
var _playlist := false
var _redirects := 0
var _t := 0.0
var _resolve_id := -1
var _target := {}              # {scheme, host, port, path}
var _retry_at := -1.0

var _buf := PackedByteArray()
var _pos := 0
var _frames: Array = []        # [offset, length, seconds] of whole frames in _buf
var _synced := false
var _queue: Array = []         # [{stream, secs, overlap}]
var _failed := {}              # url -> time it failed (no automatic retry for a while)
var _announced := false
const RETRY_AFTER := 30.0


func _ready() -> void:
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.volume_db = -80.0
		add_child(p)
		_players.append(p)


## Start playing a station (or keep playing it if it's already on).
func play(p_url: String, force: bool = false) -> void:
	if p_url == url and not _stopping:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if force:
		_failed.erase(p_url)
	elif _failed.has(p_url) and now - float(_failed[p_url]) < RETRY_AFTER:
		return
	_reset_stream()
	_announced = false
	url = p_url
	_stopping = false
	_redirects = 0
	_open(p_url)


## Fade out and stop.
func stop() -> void:
	if url == "":
		return
	url = ""
	_stopping = true
	_close_http()


func _reset_stream() -> void:
	_close_http()
	for p in _players:
		p.stop()
	_active = -1
	_fading = false
	_master = 0.0
	_buf = PackedByteArray()
	_pos = 0
	_frames.clear()
	_synced = false
	_queue.clear()
	_retry_at = -1.0


func _close_http() -> void:
	if _http:
		_http.close()
		_http = null
	if _resolve_id >= 0:
		IP.erase_resolve_item(_resolve_id)
		_resolve_id = -1


# ------------------------------------------------------------ http

static func parse_url(u: String) -> Dictionary:
	var s := u.strip_edges()
	var scheme := ""
	if s.begins_with("https://"):
		scheme = "https"
		s = s.substr(8)
	elif s.begins_with("http://"):
		scheme = "http"
		s = s.substr(7)
	else:
		return {}
	var slash := s.find("/")
	var hostport := s if slash < 0 else s.substr(0, slash)
	var path := "/" if slash < 0 else s.substr(slash)
	if hostport.contains("@"):
		return {}   # no credentials in URLs
	var host := hostport
	var port := 443 if scheme == "https" else 80
	if hostport.begins_with("["):
		var close := hostport.find("]")
		if close < 0:
			return {}
		host = hostport.substr(1, close - 1)
		if hostport.length() > close + 2:
			port = int(hostport.substr(close + 2))
	elif hostport.count(":") == 1:
		host = hostport.get_slice(":", 0)
		port = int(hostport.get_slice(":", 1))
	if host == "" or port <= 0 or port > 65535:
		return {}
	return {"scheme": scheme, "host": host, "port": port, "path": path}


## Radio never reaches into your own network (a plot owner could otherwise
## make visitors' games poke their routers).
static func is_private_ip(ip: String) -> bool:
	var a := ip.to_lower()
	if a == "" or a == "::1" or a == "::" or a.begins_with("fc") or a.begins_with("fd") or a.begins_with("fe80"):
		return true
	var p := a.split(".")
	if p.size() != 4:
		return false
	var b0 := int(p[0])
	var b1 := int(p[1])
	return b0 == 10 or b0 == 127 or b0 == 0 or (b0 == 192 and b1 == 168) or (b0 == 172 and b1 >= 16 and b1 <= 31) \
		or (b0 == 169 and b1 == 254) or (b0 == 100 and b1 >= 64 and b1 <= 127)


func _open(u: String) -> void:
	_close_http()
	_target = parse_url(u)
	if _target.is_empty():
		_fail("That radio address isn't a valid http(s) link.")
		return
	var host := str(_target["host"])
	if host.to_lower() == "localhost" or host.to_lower().ends_with(".local"):
		_fail("Plot radio can't come from a local address.")
		return
	_t = 0.0
	_requested = false
	_checked = false
	_playlist = false
	if host.is_valid_ip_address():
		_connect_now(host)
	else:
		_resolve_id = IP.resolve_hostname_queue_item(host)


func _connect_now(ip: String) -> void:
	if is_private_ip(ip):
		_fail("Plot radio can't come from a local address.")
		return
	_http = HTTPClient.new()
	var tls: TLSOptions = TLSOptions.client() if str(_target["scheme"]) == "https" else null
	if _http.connect_to_host(str(_target["host"]), int(_target["port"]), tls) != OK:
		_fail("Couldn't reach the radio station.")


func _fail(text: String) -> void:
	_close_http()
	status.emit(text)
	if url != "" and _active >= 0:
		_retry_at = 5.0   # it was playing: try again shortly
	else:
		if url != "":
			_failed[url] = Time.get_ticks_msec() / 1000.0
		url = ""


func _poll_http(delta: float) -> void:
	if _resolve_id >= 0:
		var st := IP.get_resolve_item_status(_resolve_id)
		if st == IP.RESOLVER_STATUS_DONE:
			var ip := IP.get_resolve_item_address(_resolve_id)
			IP.erase_resolve_item(_resolve_id)
			_resolve_id = -1
			_connect_now(ip)
		elif st == IP.RESOLVER_STATUS_ERROR or st == IP.RESOLVER_STATUS_NONE:
			IP.erase_resolve_item(_resolve_id)
			_resolve_id = -1
			_fail("Couldn't find the radio station's server.")
		return
	if _http == null:
		return
	_http.poll()
	var st := _http.get_status()
	match st:
		HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING:
			_t += delta
			if _t > TIMEOUT:
				_fail("The radio station didn't answer.")
		HTTPClient.STATUS_CONNECTED:
			if not _requested:
				_requested = true
				_t = 0.0
				var headers := PackedStringArray(["User-Agent: Driftwide", "Accept: audio/mpeg, audio/*;q=0.8, */*;q=0.5", "Icy-MetaData: 0"])
				_http.request(HTTPClient.METHOD_GET, str(_target["path"]), headers)
			else:
				_fail("The radio stream ended.")
		HTTPClient.STATUS_BODY:
			if not _checked and not _check_response():
				return
			var got := 0
			while _http and _http.get_status() == HTTPClient.STATUS_BODY and got < 256 * 1024:
				_http.poll()
				var chunk := _http.read_response_body_chunk()
				if chunk.is_empty():
					break
				got += chunk.size()
				_buf.append_array(chunk)
			if _playlist:
				_maybe_follow_playlist(false)
			else:
				_parse_frames()
		HTTPClient.STATUS_DISCONNECTED:
			if _playlist:
				_maybe_follow_playlist(true)
			else:
				_fail("The radio stream ended.")
		_:
			_fail("The radio connection failed.")


## Returns false if it handled the response another way (redirect/error).
func _check_response() -> bool:
	_checked = true
	var code := _http.get_response_code()
	var hdr := {}
	var raw := _http.get_response_headers_as_dictionary()
	for k in raw:
		hdr[str(k).to_lower()] = str(raw[k])
	if code >= 300 and code < 400 and hdr.has("location"):
		_redirects += 1
		if _redirects > MAX_REDIRECTS:
			_fail("The radio link redirects too many times.")
			return false
		var loc := str(hdr["location"])
		if loc.begins_with("/"):
			loc = "%s://%s:%d%s" % [_target["scheme"], _target["host"], int(_target["port"]), loc]
		_open(loc)
		return false
	if code != 200:
		_fail("The radio station said %d." % code)
		return false
	var ctype := str(hdr.get("content-type", "")).to_lower()
	if ctype.contains("mpegurl") or ctype.contains("scpls") or ctype.begins_with("text/") or ctype.contains("x-mpegurl"):
		_playlist = true
		_buf = PackedByteArray()
	elif ctype != "" and not (ctype.contains("mpeg") or ctype.contains("mp3") or ctype.contains("octet-stream")):
		_fail("This station isn't MP3 (%s); plot radio only plays MP3 streams." % ctype)
		return false
	return true


func _maybe_follow_playlist(ended: bool) -> void:
	if _buf.size() > 64 * 1024:
		_fail("That radio link is a playlist that's too big.")
		return
	var text := _buf.get_string_from_utf8()
	for line in text.split("\n"):
		var l := line.strip_edges()
		var eq := l.find("=")
		if l.to_lower().begins_with("file") and eq > 0:
			l = l.substr(eq + 1).strip_edges()   # .pls: File1=http://...
		if l.begins_with("http://") or l.begins_with("https://"):
			_redirects += 1
			if _redirects > MAX_REDIRECTS:
				_fail("The radio playlist loops.")
				return
			_buf = PackedByteArray()
			_open(l)
			return
	if ended:
		_fail("The radio playlist has no stream in it.")


# ------------------------------------------------------------ MP3 frames

const BR1 := [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
const BR2 := [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
const SR := [[11025, 12000, 8000], [0, 0, 0], [22050, 24000, 16000], [44100, 48000, 32000]]


## [length in bytes, seconds] of the MP3 (Layer III) frame at i, or [0, 0].
@warning_ignore("integer_division")
static func frame_at(b: PackedByteArray, i: int) -> Array:
	if i + 4 > b.size() or b[i] != 0xFF or (b[i + 1] & 0xE0) != 0xE0:
		return [0, 0.0]
	var ver := (b[i + 1] >> 3) & 3          # 3 = MPEG1, 2 = MPEG2, 0 = MPEG2.5
	var layer := (b[i + 1] >> 1) & 3        # 1 = Layer III
	var bri := (b[i + 2] >> 4) & 15
	var sri := (b[i + 2] >> 2) & 3
	if ver == 1 or layer != 1 or bri == 0 or bri == 15 or sri == 3:
		return [0, 0.0]
	var sr: int = SR[ver][sri]
	var pad := (b[i + 2] >> 1) & 1
	if ver == 3:
		var br: int = BR1[bri]
		return [144000 * br / sr + pad, 1152.0 / sr]
	var br2: int = BR2[bri]
	return [72000 * br2 / sr + pad, 576.0 / sr]


func _parse_frames() -> void:
	while _pos + 4 <= _buf.size():
		var f := frame_at(_buf, _pos)
		var n: int = f[0]
		if n <= 4:
			_pos += 1
			_synced = false
			continue
		if _pos + n > _buf.size():
			break
		if not _synced:
			# lock on only where the next frame also starts: avoids false syncs
			if _pos + n + 4 > _buf.size():
				break
			if int(frame_at(_buf, _pos + n)[0]) <= 4:
				_pos += 1
				continue
			_synced = true
		_frames.append([_pos, n, float(f[1])])
		_pos += n
	var secs := 0.0
	for fr in _frames:
		secs += float(fr[2])
	while secs >= SEG_SECS + OVERLAP_FRAMES * 0.03 and _frames.size() > OVERLAP_FRAMES * 2:
		var before := _frames.size()
		secs = _cut_segment()
		if _frames.size() >= before:
			break   # nothing was cut (can't happen, but never spin)
	if _buf.size() > 4 * 1024 * 1024:
		_reset_stream()   # something is badly wrong with this stream
		_fail("The radio stream isn't MP3.")


## Packs about SEG_SECS of frames into a clip. The clip's last few frames
## are also kept as the start of the next clip (the cross-fade overlap), and
## anything after the clip stays queued for the next one.
func _cut_segment() -> float:
	var data := PackedByteArray()
	var secs := 0.0
	var overlap := 0.0
	var first_overlap := not _queue.is_empty() or _active >= 0
	var take := 0
	while take < _frames.size():
		var fr: Array = _frames[take]
		data.append_array(_buf.slice(int(fr[0]), int(fr[0]) + int(fr[1])))
		secs += float(fr[2])
		if first_overlap and take < OVERLAP_FRAMES:
			overlap += float(fr[2])
		take += 1
		if secs - overlap >= SEG_SECS:
			break
	var stream := AudioStreamMP3.new()
	stream.data = data
	_queue.append({"stream": stream, "secs": secs, "overlap": overlap})
	if _queue.size() > MAX_SEGS:
		_queue.pop_front()
	# the next clip starts OVERLAP_FRAMES before this one ended
	var from := maxi(take - OVERLAP_FRAMES, 0)
	var rest: Array = _frames.slice(from)
	var base: int = int(rest[0][0])
	_buf = _buf.slice(base)
	_pos -= base
	_frames.clear()
	var left := 0.0
	for fr in rest:
		_frames.append([int(fr[0]) - base, int(fr[1]), float(fr[2])])
		left += float(fr[2])
	return left


# ------------------------------------------------------------ playback

func _process(delta: float) -> void:
	if _retry_at >= 0.0:
		_retry_at -= delta
		if _retry_at < 0.0 and url != "":
			var u := url
			url = ""
			play(u, true)
		return
	_poll_http(delta)

	_master = move_toward(_master, 0.0 if _stopping else 1.0, delta / (0.5 if _stopping else 1.5))
	if _stopping and _master <= 0.0:
		_reset_stream()
		_stopping = false
		return

	if _active < 0:
		if _queue.size() >= START_SEGS:
			_start_next(false)
	else:
		var cur := _players[_active]
		var pos := cur.get_playback_position() + AudioServer.get_time_since_last_mix()
		var length := cur.stream.get_length() if cur.stream else 0.0
		if not _fading and not _queue.is_empty():
			var ov: float = _queue[0]["overlap"]
			if length - pos <= ov:
				_start_next(true)
		if not cur.playing and not _fading:
			_active = -1   # ran dry: wait for more of the stream
			if not _queue.is_empty():
				_start_next(false)
	_apply_volumes(delta)


func _start_next(crossfade: bool) -> void:
	var seg: Dictionary = _queue.pop_front()
	var nxt := 0 if _active == 1 else 1
	if _active < 0:
		nxt = 0
	var p := _players[nxt]
	p.stream = seg["stream"]
	p.play()
	if not _announced:
		_announced = true
		status.emit("now playing from %s." % str(_target.get("host", "")))
	if crossfade and _active >= 0:
		_fading = true
		_fade = 0.0
		p.set_meta("fade_len", maxf(float(seg["overlap"]), 0.05))
		p.set_meta("from", _active)
	else:
		_fading = false
		for q in _players:
			if q != p:
				q.stop()
	_active = nxt


func _apply_volumes(delta: float) -> void:
	var gain := volume * _master
	if _active < 0:
		return
	var cur := _players[_active]
	if _fading:
		_fade = minf(_fade + delta / float(cur.get_meta("fade_len", 0.2)), 1.0)
		var old := _players[int(cur.get_meta("from", 0))]
		old.volume_db = linear_to_db(maxf(gain * (1.0 - _fade), 0.0001))
		cur.volume_db = linear_to_db(maxf(gain * _fade, 0.0001))
		if _fade >= 1.0:
			_fading = false
			old.stop()
	else:
		cur.volume_db = linear_to_db(maxf(gain, 0.0001))
