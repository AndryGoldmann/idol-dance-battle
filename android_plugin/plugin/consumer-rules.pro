# Godot finds the plugin class by name from the manifest.
-keep class com.idoldancebattle.pose.** { *; }
# MediaPipe uses JNI and protobuf reflection.
-keep class com.google.mediapipe.** { *; }
-keep class com.google.protobuf.** { *; }
-dontwarn com.google.mediapipe.**
