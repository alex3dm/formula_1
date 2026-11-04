class_name TestHelpers
extends RefCounted

var check_count: int = 0
var failure_count: int = 0

func expect(condition: bool, label: String) -> void:
	check_count += 1
	if not condition:
		failure_count += 1
		print("FAIL: ", label)

static func vector(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
