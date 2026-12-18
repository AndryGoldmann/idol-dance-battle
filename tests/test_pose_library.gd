extends TestCase


func test_default_library_loads() -> void:
	var lib := PoseLibrary.new()
	assert_true(lib.load_file(PoseLibrary.DEFAULT_PATH), "loads without errors: %s" % str(lib.errors))
	assert_true(lib.order.size() >= 30, "at least 30 poses incl. mirrors, got %d" % lib.order.size())
	for d in 3:
		assert_true(lib.ids_for_difficulty(d).size() >= 8, "enough poses for difficulty %d" % d)


func test_mirrors_are_paired() -> void:
	var lib := PoseLibrary.load_default()
	for id in lib.order:
		var mirror: String = lib.get_pose(id)["mirror_of"]
		if mirror.is_empty():
			continue
		assert_true(lib.has_pose(mirror), "%s mirror %s exists" % [id, mirror])
		assert_eq(lib.get_pose(mirror)["mirror_of"], id, "mirror of mirror")
		assert_near(lib.distance(id, mirror) if id != mirror else 0.0, lib.distance(mirror, id), 0.001)


func test_rejects_face_or_finger_bones() -> void:
	var lib := PoseLibrary.new()
	lib.load_data({"poses": [{"id": "bad", "bones": {"nose": 0, "l_index_finger": 10, "torso": 0}}]})
	assert_eq(lib.errors.size(), 2, "two unknown bones reported")
	assert_true(lib.has_pose("bad"), "valid bones still loaded")
