class_name Garden
## Garden pieces (Palm Sapling, Flower Seeds, Veggie Patch) grow over real
## time. The server only says when each was planted; how grown it looks comes
## from that and the server's clock, so everyone sees the same thing.

static var offset := 0.0           # server unix time minus ours
static var grow_secs := 86400.0    # how long full growth takes on this server


static func sync(server_now: float) -> void:
	if server_now > 0.0:
		offset = server_now - Time.get_unix_time_from_system()


static func now() -> float:
	return Time.get_unix_time_from_system() + offset


static func fraction(planted: float) -> float:
	if planted <= 0.0:
		return 1.0
	return clampf((now() - planted) / maxf(grow_secs, 60.0), 0.0, 1.0)


## 0 seed, 1 sprout, 2 growing, 3 fully grown
static func stage(planted: float) -> int:
	var f := fraction(planted)
	if f >= 1.0:
		return 3
	if f >= 0.45:
		return 2
	if f >= 0.1:
		return 1
	return 0


static func time_left_text(planted: float) -> String:
	var left := maxf(0.0, planted + grow_secs - now())
	if left <= 0.0:
		return "fully grown"
	var h := int(left / 3600.0)
	var m := int(fmod(left, 3600.0) / 60.0)
	if h > 0:
		return "fully grown in %d h %d min" % [h, m]
	return "fully grown in %d min" % maxi(1, m)
