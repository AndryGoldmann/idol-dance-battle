class_name TestCase
extends RefCounted
## Minimal assertion helpers for the headless test runner (tests/run_tests.gd).

var failures: Array[String] = []
var checks := 0
var current_test := ""


func fail(msg: String) -> void:
	failures.append("%s: %s" % [current_test, msg])


func assert_true(cond: bool, msg := "expected true") -> void:
	checks += 1
	if not cond:
		fail(msg)


func assert_eq(actual: Variant, expected: Variant, msg := "") -> void:
	checks += 1
	if actual != expected:
		fail("%s expected %s, got %s" % [msg, str(expected), str(actual)])


func assert_near(actual: float, expected: float, tolerance: float, msg := "") -> void:
	checks += 1
	if is_nan(actual) or absf(actual - expected) > tolerance:
		fail("%s expected %.4f +/- %.4f, got %.4f" % [msg, expected, tolerance, actual])
