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


func sign_digest(digest: PackedByteArray) -> PackedByteArray:
	return _crypto.sign(HashingContext.HASH_SHA256, digest, key)
