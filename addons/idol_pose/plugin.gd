@tool
extends EditorPlugin
## Registers the Android export plugin that packages the IdolPose AAR and its dependencies, and adds
## Project > Tools > Download the Otomusu songs.

const SongDownloader := preload("song_downloader.gd")
const MENU_ITEM := "Download the Otomusu songs"

var _export_plugin: IdolPoseExportPlugin
var _downloader: SongDownloader


func _enter_tree() -> void:
	_export_plugin = IdolPoseExportPlugin.new()
	add_export_plugin(_export_plugin)
	add_tool_menu_item(MENU_ITEM, _download_songs)


func _exit_tree() -> void:
	remove_tool_menu_item(MENU_ITEM)
	remove_export_plugin(_export_plugin)
	_export_plugin = null


func _download_songs() -> void:
	if _downloader != null:
		return  # Already downloading.
	print("Downloading the Otomusu songs...")
	_downloader = SongDownloader.new()
	add_child(_downloader)
	var result: String = await _downloader.run()
	_downloader.queue_free()
	_downloader = null
	EditorInterface.get_resource_filesystem().scan()
	print(result)
	var dialog := AcceptDialog.new()
	dialog.title = MENU_ITEM
	dialog.dialog_text = result
	dialog.visibility_changed.connect(func() -> void:
		if not dialog.visible:
			dialog.queue_free())
	EditorInterface.popup_dialog_centered(dialog)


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
		"com.google.android.libraries.ads.mobile.sdk:ads-mobile-sdk:1.7.0",
	]

	func _get_name() -> String:
		return PLUGIN_NAME

	func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		for song in SongDownloader.missing_songs():
			push_warning("%s is not in the project, so it won't be in the game. Use Project > Tools > %s." % [song["title"], MENU_ITEM])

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

	## Google's ad library asks for the phone's advertising ID. The game only shows ads that aren't
	## personalized, so it gives that permission up: Android then hides the ID from the whole app.
	func _get_android_manifest_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		return '<uses-permission android:name="com.google.android.gms.permission.AD_ID" tools:node="remove" />\n'
