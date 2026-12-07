extends SceneTree
## テスト実行:
##   godot --headless --path . -s res://tests/run_tests.gd


func _initialize() -> void:
	var total := 0
	var failed := 0
	var dir := DirAccess.open("res://tests")
	var files := PackedStringArray()
	for f in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd") and f != "test_case.gd":
			files.append(f)
	files.sort()

	for f in files:
		var script: GDScript = load("res://tests/" + f)
		if script == null or not script.can_instantiate():
			total += 1
			failed += 1
			print("  FAIL  ", f, " (スクリプトを読み込めません)")
			continue
		var inst: TestCase = script.new()
		for m in inst.get_method_list():
			var name: String = m["name"]
			if not name.begins_with("test_"):
				continue
			total += 1
			inst.current_test = "%s::%s" % [f.get_basename(), name]
			var before := inst.failures.size()
			inst.call(name)
			if inst.failures.size() > before:
				failed += 1
				print("  FAIL  ", inst.current_test)
				for i in range(before, inst.failures.size()):
					print("        ", inst.failures[i])
			else:
				print("  ok    ", inst.current_test)

	print("\n%d tests, %d failed" % [total, failed])
	quit(1 if failed > 0 else 0)
