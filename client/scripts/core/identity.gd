class_name Identity
extends RefCounted
## Your player identity is an RSA key pair stored on your own machine.
## There is no central account server: any Driftwide server recognises you
## by your public key's fingerprint. Back up user://identity_key.pem; losing
## it means losing your name, home and builds on every server.

const PATH := "user://identity_key.pem"

var key: CryptoKey
var pub_pem := ""
var der := PackedByteArray()
var fp := PackedByteArray()     # SHA-256 of DER public key
var fp_hex := ""
var _crypto := Crypto.new()


func load_or_create() -> void:
	key = CryptoKey.new()
	if FileAccess.file_exists(PATH) and key.load(PATH, false) == OK:
		pass
	else:
		key = _crypto.generate_rsa(2048)
		key.save(PATH, false)
	pub_pem = key.save_to_string(true)
	var body := ""
	for line in pub_pem.split("\n"):
		var l: String = line.strip_edges()
		if l.is_empty() or l.begins_with("-----"):
			continue
		body += l
	der = Marshalls.base64_to_raw(body)
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(der)
	fp = hc.finish()
	fp_hex = fp.hex_encode()


## Saves a copy of your private key (to move to another computer, or as a
## backup). Returns "" or an error.
func export_to(path: String) -> String:
	if key == null:
		return "No key loaded."
	if key.save(path, false) != OK:
		return "Couldn't write %s." % path
	return ""


## Checks a key file: it must hold an RSA private key. Returns "" or why not.
static func check_file(path: String) -> String:
	var k := CryptoKey.new()
	if k.load(path, false) != OK:
		return "That file isn't a private key (.pem) the game can read."
	var pub := k.save_to_string(true)
	var body := ""
	for line in pub.split("\n"):
		var l: String = line.strip_edges()
		if not l.is_empty() and not l.begins_with("-----"):
			body += l
	# PKIX public keys carry the RSA algorithm id 1.2.840.113549.1.1.1
	if not Marshalls.base64_to_raw(body).hex_encode().contains("2a864886f70d010101"):
		return "That key isn't an RSA key, which Driftwide identities use."
	return ""


## Replaces your identity with the key in `path`, after backing up the
## current one as user://identity_key.backup-<time>.pem. Returns "" or why not.
func import_from(path: String) -> String:
	var why := check_file(path)
	if why != "":
		return why
	if FileAccess.file_exists(PATH):
		var backup := "user://identity_key.backup-%d.pem" % int(Time.get_unix_time_from_system())
		if DirAccess.copy_absolute(ProjectSettings.globalize_path(PATH), ProjectSettings.globalize_path(backup)) != OK:
			return "Couldn't back up your current key, so nothing was changed."
	var k := CryptoKey.new()
	k.load(path, false)
	if k.save(PATH, false) != OK:
		return "Couldn't save the new key."
	load_or_create()
	return ""


func sign_digest(digest: PackedByteArray) -> PackedByteArray:
	return _crypto.sign(HashingContext.HASH_SHA256, digest, key)
