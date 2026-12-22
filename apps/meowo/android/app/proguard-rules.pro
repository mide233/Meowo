# Meowo Android R8 / ProGuard rules

# Preserve Meowo application, activity, and native MethodChannel bridges.
-keep class app.meowo.MainActivity { *; }
-keep class app.meowo.MeowoApplication { *; }
-keep class app.meowo.AudioNoteBridge { *; }
-keep class app.meowo.AudioNoteBridge$* { *; }

# Preserve AndroidX FileProvider declared in AndroidManifest.xml.
-keep class androidx.core.content.FileProvider { *; }

# Preserve Flutter embedding and plugin registries.
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Preserve all native JNI entry points and classes holding them.
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}
-keepclassmembers class * {
    @androidx.annotation.Keep *;
}
-keep @androidx.annotation.Keep class * { *; }

# Flutter's PlayStoreDeferredComponentManager references optional Play Core APIs.
-dontwarn com.google.android.play.core.**
