# --- On-device AI (JNI / reflection) ---
-keep class com.google.mediapipe.** { *; }
-dontwarn com.google.mediapipe.**
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**
-keep class com.google.ai.edge.** { *; }
-dontwarn com.google.ai.edge.**
-keep class ai.onnxruntime.** { *; }
-keep class com.google.protobuf.** { *; }
-dontwarn com.google.protobuf.**

# --- Saarthi native core (Pigeon-generated types are looked up by name) ---
-keep class com.example.saarthi_core.** { *; }

# --- Release logging: no verbose/debug/info logcat output from any library or our own Kotlin ---
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
