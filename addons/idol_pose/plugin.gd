@tool
extends EditorPlugin
## Registers the Android export plugin that packages the IdolPose AAR and its dependencies.

var _export_plugin: IdolPoseExportPlugin


func _enter_tree() -> void:
	_export_plugin = IdolPoseExportPlugin.new()
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	remove_export_plugin(_export_plugin)
	_export_plugin = null


class IdolPoseExportPlugin extends EditorExportPlugin:
	const PLUGIN_NAME := "IdolPose"
	## Keep in sync with android_plugin/plugin/build.gradle.kts.
	const DEPENDENCIES: Array[String] = [
		"androidx.core:core:1.13.1",
		"androidx.camera:camera-core:1.4.2",
		"androidx.camera:camera-camera2:1.4.2",
		"androidx.camera:camera-lifecycle:1.4.2",
		"androidx.lifecycle:lifecycle-runtime:2.8.7",
		"com.google.mediapipe:tasks-vision:0.10.35",
	]

	func _get_name() -> String:
		return PLUGIN_NAME

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
		# Paths are relative to res://addons/.
		var aar := "idol_pose/bin/IdolPose-%s.aar" % ("debug" if debug else "release")
		if not FileAccess.file_exists("res://addons/" + aar):
			push_warning("IdolPose: %s not found. Build android_plugin first (see README). The APK will run without camera tracking." % aar)
			return PackedStringArray()
		return PackedStringArray([aar])

	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(DEPENDENCIES)
