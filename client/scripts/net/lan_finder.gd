class_name LanFinder
extends Node
## Finds Driftwide servers on your local network while the title screen
## is up: broadcasts a small UDP packet to port 7777 every few seconds and
## lists whoever answers.

signal found(servers: Array)   # [{address, name, players, max, fp, motd}]

const PORT := 7777
const MAGIC := "DWLAN1"
const SIZE := 64               # servers ignore smaller requests
const EVERY := 3.0
const FORGET_AFTER := 10.0

var scanning := false:
	set(v):
		scanning = v
		if v:
			_t = 0.0
		else:
			_close()

var _udp: PacketPeerUDP
var _t := 0.0
var _seen := {}                # address -> [info, time]


func _open() -> bool:
	if _udp:
		return true
	_udp = PacketPeerUDP.new()
	_udp.set_broadcast_enabled(true)
	if _udp.bind(0) != OK:
		_udp = null
		return false
	return true


func _close() -> void:
	if _udp:
		_udp.close()
		_udp = null


func _process(delta: float) -> void:
	if not scanning:
		return
	_t -= delta
	if _t <= 0.0:
		_t = EVERY
		if _open():
			var req := MAGIC.to_ascii_buffer()
			req.resize(SIZE)
			_udp.set_dest_address("255.255.255.255", PORT)
			_udp.put_packet(req)
		_prune()
	if _udp == null:
		return
	var changed := false
	while _udp.get_available_packet_count() > 0:
		var pkt := _udp.get_packet()
		var ip := _udp.get_packet_ip()
		var data = JSON.parse_string(pkt.get_string_from_utf8())
		if not (data is Dictionary) or str(data.get("t", "")) != "dw_lan":
			continue
		var host := ("[%s]" % ip) if ip.contains(":") else ip
		var addr := "%s:%d" % [host, int(data.get("port", PORT))]
		_seen[addr] = [{
			"address": addr,
			"name": str(data.get("name", "Driftwide server")).left(48),
			"players": int(data.get("players", 0)),
			"max": int(data.get("max", 0)),
			"fp": str(data.get("fp", "")).to_lower(),
			"motd": str(data.get("motd", "")).left(80),
		}, Time.get_ticks_msec() / 1000.0]
		changed = true
	if changed:
		_emit()


func _prune() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var gone := false
	for k in _seen.keys():
		if now - float(_seen[k][1]) > FORGET_AFTER:
			_seen.erase(k)
			gone = true
	if gone:
		_emit()


func _emit() -> void:
	var list: Array = []
	for k in _seen:
		list.append(_seen[k][0])
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]) < str(b["name"]))
	found.emit(list)


func _exit_tree() -> void:
	_close()
