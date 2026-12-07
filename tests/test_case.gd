class_name TestCase
extends RefCounted
## 最小限のテスト基底クラス。test_ で始まるメソッドが自動実行される。

var failures: PackedStringArray = PackedStringArray()
var current_test: String = ""


func _fail(msg: String) -> void:
	failures.append("%s: %s" % [current_test, msg])


func assert_true(cond: bool, msg := "expected true") -> void:
	if not cond:
		_fail(msg)


func assert_false(cond: bool, msg := "expected false") -> void:
	if cond:
		_fail(msg)


func assert_eq(actual: Variant, expected: Variant, msg := "") -> void:
	if actual != expected:
		_fail("expected %s, got %s %s" % [str(expected), str(actual), msg])


func assert_almost(actual: float, expected: float, eps := 1e-6, msg := "") -> void:
	if absf(actual - expected) > eps:
		_fail("expected %f ± %g, got %f %s" % [expected, eps, actual, msg])


func assert_not_null(v: Variant, msg := "expected non-null") -> void:
	if v == null:
		_fail(msg)


func load_sample(name: String) -> PCMesh:
	var m := ObjImporter.load_file("res://samples/%s" % name)
	assert_not_null(m, "failed to load %s: %s" % [name, ObjImporter.last_error])
	return m
