class_name PowSolver
extends RefCounted
## Hashcash-style proof of work, solved on a background thread.
## Find counter so SHA256(nonce || fingerprint || counter_le64) starts with
## `bits` zero bits. Cheap for one player joining, expensive for bot floods.

var _thread: Thread
var _mutex := Mutex.new()
var _cancel := false
var tries := 0
var result := -1
var done := false


func start(nonce: PackedByteArray, fp: PackedByteArray, bits: int) -> void:
	_thread = Thread.new()
	_thread.start(_run.bind(nonce + fp, bits))


func cancel() -> void:
	_mutex.lock()
	_cancel = true
	_mutex.unlock()
	if _thread and _thread.is_started():
		_thread.wait_to_finish()


func finish() -> void:
	if _thread and _thread.is_started():
		_thread.wait_to_finish()


static func leading_zero_bits(h: PackedByteArray) -> int:
	var n := 0
	for b in h:
		if b == 0:
			n += 8
			continue
		var x: int = b
		while x < 128:
			n += 1
			x <<= 1
		return n
	return n


func _run(prefix: PackedByteArray, bits: int) -> void:
	var counter := 0
	var cb := PackedByteArray()
	cb.resize(8)
	var hc := HashingContext.new()
	while true:
		if counter % 4096 == 0:
			_mutex.lock()
			tries = counter
			var stop := _cancel
			_mutex.unlock()
			if stop:
				return
		cb.encode_u64(0, counter)
		hc.start(HashingContext.HASH_SHA256)
		hc.update(prefix)
		hc.update(cb)
		if leading_zero_bits(hc.finish()) >= bits:
			_mutex.lock()
			result = counter
			done = true
			_mutex.unlock()
			return
		counter += 1


func get_tries() -> int:
	_mutex.lock()
	var t := tries
	_mutex.unlock()
	return t


func is_done() -> bool:
	_mutex.lock()
	var d := done
	_mutex.unlock()
	return d


static func counter_bytes(counter: int) -> PackedByteArray:
	var cb := PackedByteArray()
	cb.resize(8)
	cb.encode_u64(0, counter)
	return cb
