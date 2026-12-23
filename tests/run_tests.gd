extends SceneTree
## Headless test runner. Usage:
##   godot --headless --path . -s res://tests/run_tests.gd
## Runs every test_*() method of every res://tests/test_*.gd script; exit code 1 on failure.


func _initialize() -> void:
	_run.call_deferred()  # Once the autoloads are in the tree, so tests can open scenes.


func _run() -> void:
	var files: Array[String] = []
	for f in DirAccess.get_files_at("res://tests"):
		if f.begins_with("test_") and f.ends_with(".gd") and f != "test_case.gd":
			files.append(f)
	files.sort()
	var total_checks := 0
	var total_tests := 0
	var all_failures: Array[String] = []
	for f in files:
		var script: GDScript = load("res://tests/" + f)
		if script == null or not script.can_instantiate():
			all_failures.append("%s: failed to load (parse error?)" % f)
			continue
		for method in script.get_script_method_list():
			var method_name: String = method["name"]
			if not method_name.begins_with("test_"):
				continue
			var instance: TestCase = script.new()
			instance.current_test = "%s::%s" % [f.get_basename(), method_name]
			instance.call(method_name)
			total_tests += 1
			total_checks += instance.checks
			all_failures.append_array(instance.failures)
	for failure in all_failures:
		printerr("FAIL ", failure)
	print("Ran %d tests (%d checks) from %d files: %s" % [
		total_tests, total_checks, files.size(), "ALL PASSED" if all_failures.is_empty() else "%d FAILED" % all_failures.size()])
	quit(0 if all_failures.is_empty() else 1)
