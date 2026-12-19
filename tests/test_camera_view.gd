extends TestCase
## Camera view / Creator mode: settings migration, LIVE badge rules, camera image plumbing.

var lib := PoseLibrary.load_default()


func _jpeg_datagram(w: int, h: int, flags: int) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.2, 0.6, 0.9))
	var out := UdpPoseProvider.PREVIEW_MAGIC.to_ascii_buffer()
	out.append(flags)
	out.append_array(img.save_jpg_to_buffer(0.8))
	return out


func test_old_show_camera_setting_migrates() -> void:
	var game_state: GDScript = load("res://autoload/game_state.gd")
	var off := {"camera_view": 1}
	game_state.call("migrate_settings", off, false)
	assert_eq(off["camera_view"], 0, "show_camera = false -> camera view Off")
	var on := {"camera_view": 1}
	game_state.call("migrate_settings", on, true)
	assert_eq(on["camera_view"], 1, "show_camera = true keeps the default")
	var never := {"camera_view": 2}
	game_state.call("migrate_settings", never, null)
	assert_eq(never["camera_view"], 2, "no old key: untouched")


func test_live_needs_a_fresh_real_camera() -> void:
	var pose_service: GDScript = load("res://autoload/pose_service.gd")
	assert_true(pose_service.call("is_live_preview", 30, false), "fresh real image is live")
	assert_true(not pose_service.call("is_live_preview", 30, true), "test picture is never live")
	assert_true(not pose_service.call("is_live_preview", -1, false), "no image yet")
	assert_true(not pose_service.call("is_live_preview", 5000, false), "frozen camera is not live")


func test_camera_view_widths() -> void:
	var pose_service: GDScript = load("res://autoload/pose_service.gd")
	var widths: Array = pose_service.get("PREVIEW_WIDTHS")
	var names: Array = pose_service.get("CAMERA_VIEW_NAMES")
	assert_eq(widths.size(), names.size(), "one width per camera view")
	assert_eq(widths[0], 0, "Off asks for no image")
	assert_true(widths[2] >= 360, "Creator mode gets full-rate, full-size images")


func test_badge_never_claims_live_without_camera() -> void:
	var stage: GDScript = load("res://scenes/dance_stage.gd")
	var demo: Dictionary = stage.call("camera_badge_state", true, true, true)
	assert_eq(demo["text"], "DEMO DANCER", "demo always says demo")
	assert_true(not demo["live"], "demo is never live")
	var live: Dictionary = stage.call("camera_badge_state", false, true, true)
	assert_eq(live["text"], "LIVE CAMERA")
	assert_true(live["live"])
	assert_eq(stage.call("camera_badge_state", false, false, true)["text"], "TEST CAMERA")
	assert_eq(stage.call("camera_badge_state", false, false, false)["text"], "NO CAMERA")


func test_android_frame_must_match_its_size() -> void:
	var data := PackedByteArray()
	data.resize(4 * 3 * 4)
	var img := AndroidPoseProvider.image_from_rgba(PackedInt32Array([4, 3]), data)
	assert_true(img != null, "RGBA frame decodes")
	if img != null:
		assert_eq(img.get_size(), Vector2i(4, 3))
		assert_eq(img.get_format(), Image.FORMAT_RGBA8)
	assert_true(AndroidPoseProvider.image_from_rgba(PackedInt32Array([4, 4]), data) == null, "size mismatch")
	assert_true(AndroidPoseProvider.image_from_rgba(PackedInt32Array(), data) == null, "no size")
	data.resize(4 * 3 * 3)
	assert_true(AndroidPoseProvider.image_from_rgba(PackedInt32Array([4, 3]), data) == null, "old RGB8 layout")


func test_udp_camera_image_datagram() -> void:
	var real := _jpeg_datagram(48, 64, 0)
	var img := UdpPoseProvider.parse_preview_packet(real)
	assert_true(img != null, "JPEG datagram decodes")
	if img != null:
		assert_eq(img.get_size(), Vector2i(48, 64))
	assert_true(not UdpPoseProvider.preview_is_synthetic_packet(real), "real camera flag")
	assert_true(UdpPoseProvider.preview_is_synthetic_packet(_jpeg_datagram(8, 8, 1)), "test picture flag")
	var wrong := real.duplicate()
	wrong[0] = 0x58
	assert_true(UdpPoseProvider.parse_preview_packet(wrong) == null, "wrong magic")
	assert_true(UdpPoseProvider.parse_preview_packet(real.slice(0, 5)) == null, "header only")
	assert_true(UdpPoseProvider.parse_preview_packet("not a jpeg".to_utf8_buffer()) == null, "garbage")


func test_provider_preview_texture_follows_images() -> void:
	var p := PoseProvider.new()
	var a := Image.create(4, 3, false, Image.FORMAT_RGBA8)
	p._set_preview_image(a)
	assert_true(p.get_preview_texture() == null, "no texture while no image is wanted")
	assert_true(p.get_preview_image() == null, "no image while none is wanted")
	p.set_preview_width(180)
	var tex := p.get_preview_texture()
	assert_true(tex != null, "texture once wanted")
	if tex != null:
		assert_eq(Vector2i(tex.get_size()), Vector2i(4, 3))
	assert_true(p.get_preview_image() == a, "newest image")
	assert_true(p.preview_age_msec() >= 0, "age known")
	assert_true(not p.preview_is_synthetic(), "real by default")
	p._set_preview_image(Image.create(8, 6, false, Image.FORMAT_RGB8), true)
	tex = p.get_preview_texture()
	if tex != null:
		assert_eq(Vector2i(tex.get_size()), Vector2i(8, 6), "new size, new texture")
	assert_true(p.preview_is_synthetic(), "test picture remembered")
	p._clear_preview()
	assert_true(p.get_preview_texture() == null and p.preview_age_msec() == -1, "cleared")
	p.set_preview_width(-5)
	assert_eq(p.preview_width, 0, "negative width clamps to 0")
	p.free()


func test_judge_reports_best_moments() -> void:
	var chart := ChoreographyGenerator.generate(lib, 120.0, 0.0, 30.0, 1, 5, 8, "t", "t")
	var judge := Judge.new(chart, lib)
	var dancer := SimulatedDancer.new(lib, chart, 1.0, 3)
	var last := {}
	var problems := []
	judge.best_moment.connect(func(index: int, value: float) -> void:
		if value <= float(last.get(index, -1.0)):
			problems.append("move %d: %.3f after %.3f" % [index, value, last[index]])
		last[index] = value)
	var t := 0.0
	while t < chart.last_move_end() + 1.0:
		judge.update(t, dancer.update(t, 1.0 / 30.0))
		t += 1.0 / 30.0
	judge.finish()
	assert_eq(problems.size(), 0, "best only ever improves: %s" % str(problems))
	assert_eq(last.size(), chart.moves.size(), "a best moment for every move")
