class_name NetClient
extends Node
## Encrypted connection to a Driftwide server.
##
## Transport: TCP + TLS. There's no certificate authority: the first time
## you join a server its certificate is pinned in user://known_servers.cfg
## (trust on first use, like SSH). Every later connection only trusts that
## exact certificate, so nobody can silently impersonate the server.
##
## With an invite code (or a saved/LAN server) we also know the certificate's
## fingerprint up front: the first contact only fetches the certificate,
## checks it against the fingerprint, pins it, and reconnects trusting
## exactly that certificate, all before anything is signed or sent.
##
## Frames: 4-byte big-endian length + JSON. Handshake:
##   server: hello {nonce, bits, cert}
##   client: auth  {pub, name, counter, sig}   (after proof of work)
##   server: welcome {...}  or  denied {reason}

signal status_changed(text: String)
signal welcomed(msg: Dictionary)
signal message(msg: Dictionary)
signal disconnected(reason: String)
signal identity_changed(address: String)

enum State { IDLE, CONNECTING, TLS_HANDSHAKE, WAIT_HELLO, SOLVING, WAIT_WELCOME, PLAYING }

const KNOWN := "user://known_servers.cfg"
const TLS_NAME := "driftwide"

var state := State.IDLE
var identity: Identity
var player_name := ""
var address := ""
var _host := ""
var _repinned := false   # already re-trusted a local server's new certificate this attempt
var expect_fp := ""
var _hello_version := 1      # certificate fingerprint from an invite code ("" = trust on first use)
var _tcp := StreamPeerTCP.new()
var _tls: StreamPeerTLS
var _pinned := ""
var _buf := PackedByteArray()
var _pow: PowSolver
var _nonce := PackedByteArray()
var _bits := 0
var _deny_reason := ""
var _ping_timer := 0.0
var _state_t := 0.0        # seconds in the current connection step
var _last_state := State.IDLE
var _port := 7777
const STEP_TIMEOUT := 15.0


# ------------------------------------------------------------ pinning

static func _key(addr: String) -> String:
	return addr.strip_edges().to_lower().replace(":", "_").replace("[", "").replace("]", "")


static func pinned_cert(addr: String) -> String:
	var cf := ConfigFile.new()
	if cf.load(KNOWN) != OK:
		return ""
	return str(cf.get_value("pins", _key(addr), ""))


static func pin_cert(addr: String, pem: String) -> void:
	var cf := ConfigFile.new()
	cf.load(KNOWN)
	cf.set_value("pins", _key(addr), pem)
	cf.save(KNOWN)


## Invite-code fingerprint of a PEM certificate: first 32 hex digits of the
## SHA-256 of its DER bytes (the server computes the same).
static func cert_fp(pem: String) -> String:
	var body := pem.replace("-----BEGIN CERTIFICATE-----", "").replace("-----END CERTIFICATE-----", "")
	body = body.replace("\n", "").replace("\r", "").strip_edges()
	if body == "":
		return ""
	var der := Marshalls.base64_to_raw(body)
	if der.is_empty():
		return ""
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(der)
	return hc.finish().hex_encode().substr(0, 32)


## SHA-256 of a PEM certificate's DER bytes (the server's identity in logins).
static func cert_sha256(pem: String) -> PackedByteArray:
	var body := pem.replace("-----BEGIN CERTIFICATE-----", "").replace("-----END CERTIFICATE-----", "")
	body = body.replace("\n", "").replace("\r", "").strip_edges()
	if body == "":
		return PackedByteArray()
	var der := Marshalls.base64_to_raw(body)
	if der.is_empty():
		return PackedByteArray()
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(der)
	return hc.finish()


static func fp_matches(fp: String, expected: String) -> bool:
	return expected != "" and fp != "" and fp.begins_with(expected.substr(0, 32))


static func forget_server(addr: String) -> void:
	var cf := ConfigFile.new()
	if cf.load(KNOWN) != OK:
		return
	if cf.has_section_key("pins", _key(addr)):
		cf.erase_section_key("pins", _key(addr))
		cf.save(KNOWN)


# ------------------------------------------------------------ connection

static func _is_loopback(host: String) -> bool:
	var h := host.to_lower()
	return h == "localhost" or h == "::1" or h.begins_with("127.")


func connect_to(p_address: String, p_name: String, p_identity: Identity, p_expect_fp: String = "") -> void:
	disconnect_now("")
	identity = p_identity
	player_name = p_name
	address = p_address
	expect_fp = p_expect_fp.strip_edges().to_lower()
	var host := p_address
	var port := 7777
	var colon := p_address.rfind(":")
	if colon > 0 and not p_address.ends_with("]"):
		host = p_address.substr(0, colon)
		port = int(p_address.substr(colon + 1))
	host = host.trim_prefix("[").trim_suffix("]")
	_host = host
	var ip := host
	if not host.is_valid_ip_address():
		ip = IP.resolve_hostname(host)
		if ip.is_empty():
			status_changed.emit("Couldn't find a server called '%s'. Check the spelling, or use its IP address." % host)
			return
	_buf.clear()
	_deny_reason = ""
	_port = port
	if _tcp.connect_to_host(ip, port) != OK:
		status_changed.emit("Couldn't connect to %s:%d. Check the address." % [host, port])
		return
	state = State.CONNECTING
	status_changed.emit("Paddling out to %s:%d ..." % [host, port])


func disconnect_now(reason: String) -> void:
	if _pow:
		_pow.cancel()
		_pow = null
	var was := state
	if _tls:
		_tls.disconnect_from_stream()
		_tls = null
	_tcp.disconnect_from_host()
	_tcp = StreamPeerTCP.new()
	state = State.IDLE
	if reason != "":
		_repinned = false
	if was != State.IDLE and reason != "":
		disconnected.emit(reason)


func _start_tls() -> void:
	_pinned = pinned_cert(address)
	if expect_fp != "" and _pinned != "" and not fp_matches(cert_fp(_pinned), expect_fp):
		# the invite code is newer than what we pinned (e.g. the server was
		# reset): drop the old pin; the new certificate is checked on hello
		forget_server(address)
		_pinned = ""
	var opts: TLSOptions
	if _pinned != "":
		var cert := X509Certificate.new()
		if cert.load_from_string(_pinned) != OK:
			forget_server(address)
			_pinned = ""
	if _pinned != "":
		var cert := X509Certificate.new()
		cert.load_from_string(_pinned)
		opts = TLSOptions.client(cert, TLS_NAME)
	else:
		opts = TLSOptions.client_unsafe()   # first contact; pinned on hello
	_tls = StreamPeerTLS.new()
	if _tls.connect_to_stream(_tcp, TLS_NAME, opts) != OK:
		disconnect_now("Couldn't start a secure connection to the server.")
		return
	state = State.TLS_HANDSHAKE
	status_changed.emit("Securing the connection...")


func send(msg: Dictionary) -> void:
	if _tls == null or (state != State.PLAYING and str(msg.get("t", "")) != "auth"):
		return
	var body := JSON.stringify(msg).to_utf8_buffer()
	var n := body.size()
	var frame := PackedByteArray([(n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255])
	frame.append_array(body)
	_tls.put_data(frame)


func _process(delta: float) -> void:
	if state == State.IDLE:
		return
	if state != _last_state:
		_last_state = state
		_state_t = 0.0
	_state_t += delta
	if state != State.PLAYING and state != State.SOLVING and _state_t > STEP_TIMEOUT:
		match state:
			State.CONNECTING:
				disconnect_now("Couldn't reach %s:%d. Check the address, that the server is running, and that its port is open (forwarded on the host's router for internet play)." % [_host, _port])
			State.WAIT_WELCOME:
				disconnect_now("The server didn't answer after you signed in. Try again in a moment.")
			_:
				disconnect_now("The server at %s:%d didn't answer like a Driftwide server. Is the address and port right, and is it up to date?" % [_host, _port])
		return
	_tcp.poll()
	var st := _tcp.get_status()
	if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
		var why := _deny_reason
		if why == "":
			if state == State.CONNECTING:
				why = "Nobody answered at %s:%d. Is the server running, and is the port right?" % [_host, _port]
			elif state == State.PLAYING:
				why = "Lost the connection to the server. Its computer may have gone offline, or your internet dropped."
			else:
				why = "The connection closed while joining. The server may be restarting; try again."
		disconnect_now(why)
		return
	if st == StreamPeerTCP.STATUS_CONNECTING:
		return
	if state == State.CONNECTING:
		_start_tls()
		return

	_tls.poll()
	var ts := _tls.get_status()
	if ts == StreamPeerTLS.STATUS_HANDSHAKING:
		return
	if ts != StreamPeerTLS.STATUS_CONNECTED:
		if state == State.TLS_HANDSHAKE and _pinned != "" and _is_loopback(_host) and not _repinned:
			# A server on this very computer can't be impersonated over the
			# network; a new certificate just means fresh server data (e.g. a
			# newly unzipped copy). Trust it and reconnect.
			var addr := address
			var who := player_name
			var id := identity
			var want := expect_fp
			forget_server(addr)
			disconnect_now("")
			_repinned = true
			connect_to(addr, who, id, want)
			status_changed.emit("Your local server has a new certificate (fresh server data), so it's trusted again. Connecting...")
			return
		if state == State.TLS_HANDSHAKE and _pinned != "":
			var addr := address
			disconnect_now("This server's identity has CHANGED since you last joined. Someone may be impersonating it, or its owner reset it. Ask the owner for a new invite code (that fixes it safely), or use \"Forget server\" only if you trust the change.")
			identity_changed.emit(addr)
		else:
			var why := _deny_reason
			if why == "":
				why = "Couldn't make a secure connection. Is this a Driftwide server, and is it up to date?" if state == State.TLS_HANDSHAKE else "Lost the connection to the server."
			disconnect_now(why)
		return
	if state == State.TLS_HANDSHAKE:
		state = State.WAIT_HELLO
		status_changed.emit("Connected securely. Waiting for the island's greeting...")

	var avail := _tls.get_available_bytes()
	if avail > 0:
		var res := _tls.get_partial_data(avail)
		if res[0] == OK:
			_buf.append_array(res[1])
	while _buf.size() >= 4:
		var n := (_buf[0] << 24) | (_buf[1] << 16) | (_buf[2] << 8) | _buf[3]
		if n > 4 * 1024 * 1024:
			disconnect_now("Server sent an oversized message.")
			return
		if _buf.size() < 4 + n:
			break
		var body := _buf.slice(4, 4 + n)
		_buf = _buf.slice(4 + n)
		var parsed = JSON.parse_string(body.get_string_from_utf8())
		if parsed is Dictionary:
			_handle(parsed)
		if state == State.IDLE:
			return
	if state == State.SOLVING and _pow:
		if _pow.is_done():
			_send_auth(_pow.result)
		else:
			status_changed.emit("Proving you're not a flood of bots... %d hashes (difficulty %d bits)" % [_pow.get_tries(), _bits])
	if state == State.PLAYING:
		_ping_timer += delta
		if _ping_timer > 15.0:
			_ping_timer = 0.0
			send({"t": "ping"})


func _handle(msg: Dictionary) -> void:
	var t := str(msg.get("t", ""))
	match t:
		"hello":
			if state != State.WAIT_HELLO:
				return
			var cert := str(msg.get("cert", ""))
			if _pinned == "":
				if not cert.begins_with("-----BEGIN CERTIFICATE-----"):
					disconnect_now("The server didn't send a certificate.")
					return
				if expect_fp != "" and not fp_matches(cert_fp(cert), expect_fp):
					disconnect_now("This server's certificate does NOT match the invite code. Someone may be impersonating it, or the code is out of date: ask for a new one.")
					return
				# pin it, then reconnect trusting exactly this certificate, so
				# the encrypted channel itself is verified before we sign in
				pin_cert(address, cert)
				var addr := address
				var who := player_name
				var id := identity
				var want := expect_fp
				disconnect_now("")
				connect_to(addr, who, id, want)
				status_changed.emit("Server certificate %s. Connecting securely..." % ("matches the invite code" if want != "" else "saved"))
				return
			_nonce = Marshalls.base64_to_raw(str(msg.get("nonce", "")))
			_hello_version = int(msg.get("v", 1))
			_bits = int(msg.get("bits", 18))
			if _nonce.size() != 16 or _bits > 32:
				disconnect_now("Server sent a bad challenge.")
				return
			state = State.SOLVING
			_pow = PowSolver.new()
			_pow.start(_nonce, identity.fp, _bits)
		"welcome":
			_repinned = false
			state = State.PLAYING
			status_changed.emit("")
			welcomed.emit(msg)
		"denied":
			_deny_reason = "The server didn't let you in: " + str(msg.get("reason", "no reason given")) + "."
		_:
			if state == State.PLAYING:
				message.emit(msg)


func _send_auth(counter: int) -> void:
	_pow.finish()
	_pow = null
	# The signature names this server (the SHA-256 of the certificate our TLS
	# connection was just verified against), so a dishonest server can't pass
	# our login on to another one. Servers older than v2 use the old form.
	var v2 := _hello_version >= 2
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(("DW2" if v2 else "DW1").to_ascii_buffer())
	hc.update(_nonce)
	hc.update(identity.fp)
	hc.update(PowSolver.counter_bytes(counter))
	if v2:
		var sid := cert_sha256(_pinned)
		if sid.is_empty():
			disconnect_now("Couldn't confirm the server's identity before signing in.")
			return
		hc.update(sid)
	var sig := identity.sign_digest(hc.finish())
	state = State.WAIT_WELCOME
	status_changed.emit("Signing in with your key...")
	send({"t": "auth", "av": 2 if v2 else 1, "pub": identity.pub_pem, "name": player_name, "counter": counter, "sig": Marshalls.raw_to_base64(sig)})
