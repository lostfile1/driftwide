class_name ServerList
extends RefCounted
## Saved servers (user://servers.cfg) and invite codes.
##
## An invite code is   driftwide://HOST:PORT/CERTFP?n=Server%20Name
## CERTFP is the first 32 hex digits of the SHA-256 of the server's
## certificate. NetClient checks the server against it before signing in.

const FILE := "user://servers.cfg"
const SCHEME := "driftwide://"


static func _key(addr: String) -> String:
	return "s_" + addr.strip_edges().to_lower().replace(":", "_").replace("[", "").replace("]", "").replace(".", "-")


## Every saved server, most recently played first:
## [{address, name, fp, last}]
static func entries() -> Array:
	var cf := ConfigFile.new()
	var out: Array = []
	if cf.load(FILE) != OK:
		return out
	for sec in cf.get_sections():
		out.append({
			"address": str(cf.get_value(sec, "address", "")),
			"name": str(cf.get_value(sec, "name", "")),
			"fp": str(cf.get_value(sec, "fp", "")),
			"last": int(cf.get_value(sec, "last", 0)),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["last"]) > int(b["last"]))
	return out


static func find(addr: String) -> Dictionary:
	for e in entries():
		if _key(str(e["address"])) == _key(addr):
			return e
	return {}


static func remember(addr: String, server_name: String, fp: String) -> void:
	if addr.strip_edges() == "":
		return
	var cf := ConfigFile.new()
	cf.load(FILE)
	var sec := _key(addr)
	cf.set_value(sec, "address", addr.strip_edges())
	cf.set_value(sec, "name", server_name)
	if fp != "":
		cf.set_value(sec, "fp", fp)
	cf.set_value(sec, "last", int(Time.get_unix_time_from_system()))
	cf.save(FILE)


static func remove(addr: String) -> void:
	var cf := ConfigFile.new()
	if cf.load(FILE) != OK:
		return
	if cf.has_section(_key(addr)):
		cf.erase_section(_key(addr))
		cf.save(FILE)


static func make_invite(addr: String, fp: String, server_name: String) -> String:
	var s := SCHEME + addr.strip_edges() + "/" + fp
	if server_name != "":
		s += "?n=" + server_name.uri_encode()
	return s


## {address, fp, name} from an invite code, or {} if it isn't one.
static func parse_invite(text: String) -> Dictionary:
	var t := text.strip_edges()
	if not t.to_lower().begins_with(SCHEME):
		return {}
	t = t.substr(SCHEME.length())
	var server_name := ""
	var q := t.find("?")
	if q >= 0:
		for kv in t.substr(q + 1).split("&"):
			if kv.begins_with("n="):
				server_name = kv.substr(2).replace("+", " ").uri_decode()
		t = t.substr(0, q)
	var slash := t.find("/")
	if slash <= 0:
		return {}
	var addr := t.substr(0, slash)
	var fp := t.substr(slash + 1).trim_suffix("/").to_lower()
	if fp.length() < 32 or fp.length() > 64 or not fp.is_valid_hex_number(false):
		return {}
	return {"address": addr, "fp": fp, "name": server_name}
