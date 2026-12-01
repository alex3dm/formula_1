extends RefCounted

var stop_requested: bool = false

## Test-only route driver. Never sets a pose, velocity, rotation or reset state.
## The same original vehicle controller and real physics run every tick.
static func _v(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])

func _closest(samples: Array, position_: Vector3, hint: int, closed: bool, length: float) -> Dictionary:
	var count := samples.size()
	var best := {"d2": INF, "index": 0, "s": 0.0, "position": Vector3.ZERO, "left": Vector3.ZERO, "width": 0.0}
	var candidates: Array = range(count if closed else count - 1) if hint < 0 else range(hint - 8, hint + 32)
	for candidate in candidates:
		var i := posmod(int(candidate), count) if closed else clampi(int(candidate), 0, count - 2)
		var j := (i + 1) % count
		var a := _v(samples[i]["position"])
		var b := _v(samples[j]["position"])
		var segment := b - a
		var blend := clampf((position_ - a).dot(segment) / maxf(segment.length_squared(), 0.00001), 0.0, 1.0)
		var p := a.lerp(b, blend)
		var d2 := Vector2(p.x - position_.x, p.z - position_.z).length_squared()
		if d2 >= float(best["d2"]):
			continue
		var next_s: float = float(samples[j]["s_m"]) if j > i else length
		var left := _v(samples[i]["left"]).lerp(_v(samples[j]["left"]), blend).normalized()
		var lateral := (position_ - p).dot(left)
		best = {"d2": d2, "index": i, "s": lerpf(float(samples[i]["s_m"]), next_s, blend), "position": p,
			"left": left, "lateral": lateral, "width": float(samples[i]["left_width_m"] if lateral >= 0 else samples[i]["right_width_m"])}
	return best

func _point(samples: Array, distance: float, closed: bool, length: float) -> Vector3:
	var s := fposmod(distance, length) if closed else clampf(distance, 0.0, length)
	var low: int = 0
	var high: int = samples.size() - 1
	while low < high:
		var middle := (low + high + 1) / 2
		if float(samples[middle]["s_m"]) <= s:
			low = middle
		else:
			high = middle - 1
	var next := (low + 1) % samples.size()
	if not closed and low == samples.size() - 1:
		return _v(samples[low]["position"])
	var next_s: float = float(samples[next]["s_m"]) if next > low else length
	var blend := (s - float(samples[low]["s_m"])) / maxf(next_s - float(samples[low]["s_m"]), 0.00001)
	return _v(samples[low]["position"]).lerp(_v(samples[next]["position"]), blend)

func _desired_speed(samples: Array, s: float, closed: bool, length: float) -> float:
	var speed: float = 30.0
	# Plan braking ahead, not only after entering a tight map bend. Curvature
	# spans 8 metres to avoid reacting to the density of historical map nodes.
	for ahead in range(0, 81, 4):
		var a := _point(samples, s + ahead - 4.0, closed, length)
		var b := _point(samples, s + ahead, closed, length)
		var c := _point(samples, s + ahead + 4.0, closed, length)
		var first := b - a
		var second := c - b
		if first.length() < 0.1 or second.length() < 0.1:
			continue
		var curvature := first.angle_to(second) / maxf((first.length() + second.length()) * 0.5, 0.1)
		var corner_speed := clampf(sqrt(3.0 / maxf(curvature, 0.001)), 5.0, 30.0)
		speed = minf(speed, sqrt(corner_speed * corner_speed + 2.0 * 14.0 * float(ahead)))
	return speed

func run_lap(tree: SceneTree, vehicle: TestVehicle, manifest: Dictionary, timeout_seconds: float = 480.0) -> Dictionary:
	var report: Dictionary = await _drive(tree, vehicle, manifest["route_samples"], float(manifest["measured_length_m"]), true, manifest["turns"], timeout_seconds)
	report.track_id = str(manifest.get("circuit_id","sochi-2021"))
	return report

func run_pit(tree: SceneTree, vehicle: TestVehicle, manifest: Dictionary, timeout_seconds: float = 180.0) -> Dictionary:
	var samples: Array = manifest["pit_samples"]
	var report: Dictionary = await _drive(tree, vehicle, samples, float(samples[-1]["s_m"]), false, [], timeout_seconds)
	report.track_id = str(manifest.get("circuit_id","sochi-2021"))
	return report

func _drive(tree: SceneTree, vehicle: TestVehicle, samples: Array, length: float, closed: bool, turns: Array, timeout_seconds: float) -> Dictionary:
	var report := {"completed": false, "distance_m": 0.0, "visited_turns": [], "fell_through": false, "resets": 0,
		"failures": [], "trace": [], "elapsed_seconds": 0.0, "maximum_lateral_error_m": 0.0}
	var nearest := _closest(samples, vehicle.global_position, -1, closed, length)
	var initial_reset_count: int = vehicle.get_reset_count()
	var start_s: float = nearest["s"]
	var last_s := start_s
	var advance: float = 0.0
	var last_motion_advance: float = 0.0
	var last_motion_time: float = 0.0
	var airborne: float = 0.0
	var previous := vehicle.global_position
	var origin := previous
	var turn_index: int = 0
	var tick: int = 0
	while float(report["elapsed_seconds"]) < timeout_seconds and not stop_requested:
		var dt := vehicle.get_physics_process_delta_time()
		var position_ := vehicle.global_position
		var step := position_.distance_to(previous)
		if not position_.is_finite() or not vehicle.velocity.is_finite():
			report["failures"].append("Non-finite physical state")
			break
		var reset_delta: int = vehicle.get_reset_count() - initial_reset_count
		if reset_delta > 0:
			report["resets"] = reset_delta
			report["failures"].append("Vehicle reset during route (actual reset counter)")
			break
		if step > vehicle.maximum_forward_speed * dt + 0.25:
			report["resets"] += 1
			report["failures"].append("Discontinuous motion/reset detected")
			break
		report["distance_m"] += step
		previous = position_
		nearest = _closest(samples, position_, int(nearest["index"]), closed, length)
		var delta_s: float = float(nearest["s"]) - last_s
		if closed and delta_s < -length * 0.5:
			delta_s += length
		if closed and delta_s > length * 0.5:
			delta_s -= length
		advance += delta_s
		last_s = float(nearest["s"])
		report["maximum_lateral_error_m"] = maxf(float(report["maximum_lateral_error_m"]), absf(float(nearest["lateral"])))
		if position_.y < (nearest["position"] as Vector3).y - 0.10:
			report["fell_through"] = true
			report["failures"].append("Below accepted driving surface")
		if absf(float(nearest["lateral"])) > float(nearest["width"]) - 0.9:
			report["failures"].append("Vehicle footprint left driving corridor at s=%.2f" % last_s)
		airborne = 0.0 if vehicle.is_on_floor() else airborne + dt
		if airborne > 0.75:
			report["failures"].append("Lost physical road contact")
		for i in range(vehicle.get_slide_collision_count()):
			var contact := vehicle.get_slide_collision(i)
			# Godot can report a shallow, receding internal triangle-edge
			# contact on the supporting road. It is not a barrier collision;
			# corridor/contact/progress checks still catch a real driving fault.
			if contact.get_normal().y < 0.5 and contact.get_collider().get_meta("extras", {}).get("generator_part") != "road":
				report["failures"].append("Wall/edge contact at s=%.2f normal=%s point=%s collider=%s extras=%s" % [
					last_s, contact.get_normal(), contact.get_position(), contact.get_collider(), contact.get_collider().get_meta("extras", {})])
		if advance > last_motion_advance + 0.25:
			last_motion_time = float(report["elapsed_seconds"])
			last_motion_advance = advance
		if float(report["elapsed_seconds"]) - last_motion_time > 6.0:
			var contacts: Array = []
			for i in range(vehicle.get_slide_collision_count()):
				var hit := vehicle.get_slide_collision(i)
				contacts.append({"normal": str(hit.get_normal()), "position": str(hit.get_position()),
					"collider": str(hit.get_collider()), "extras": hit.get_collider().get_meta("extras", {})})
			report["last_contacts"] = contacts
			report["failures"].append("Stuck/no forward progress at s=%.3f position=%s speed=%.3f floor=%s" % [
				last_s, position_, vehicle.get_speed_kph(), vehicle.is_on_floor()])
		while turn_index < turns.size():
			var target_advance := fposmod(float(turns[turn_index]["s_m"]) - start_s, length)
			if advance < target_advance:
				break
			report["visited_turns"].append(int(turns[turn_index]["id"]))
			turn_index += 1
		if tick % 30 == 0 or not report["failures"].is_empty():
			report["trace"].append({"tick": tick, "s_m": last_s, "advance_m": advance, "position": [position_.x, position_.y, position_.z],
				"speed_kph": vehicle.get_speed_kph(), "on_floor": vehicle.is_on_floor()})
		if not report["failures"].is_empty():
			break
		if (closed and advance >= length and position_.distance_to(origin) < 3.0) or (not closed and advance >= length - start_s - 1.0):
			report["completed"] = true
			break
		var speed := vehicle.get_speed_kph() / 3.6
		var lookahead := clampf(3.0 + speed * 0.35, 3.0, 12.0)
		var target := _point(samples, last_s + lookahead, closed, length)
		var local := vehicle.global_transform.affine_inverse() * target
		var angle := atan2(2.0 * 2.8 * local.x, maxf(local.x * local.x + local.z * local.z, 0.1))
		var steering := clampf(angle * (1.0 + speed / 30.0) / 0.55, -1.0, 1.0)
		var target_speed := _desired_speed(samples, last_s, closed, length)
		var throttle := clampf((target_speed - speed) * 0.4, -1.0, 1.0)
		vehicle.set_controls(throttle, steering)
		report["elapsed_seconds"] += dt
		tick += 1
		await tree.physics_frame
	vehicle.set_controls(0.0, 0.0)
	report["cancelled"] = stop_requested and not report["completed"]
	if not report["completed"] and not report["cancelled"] and report["failures"].is_empty():
		report["failures"].append("Route timeout")
	return report
