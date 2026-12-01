-keep class com.dexterous.** { *; }
-keep class sk.fourq.otaupdate.** { *; }
-keep class io.flutter.plugins.** { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep <methods>;
}
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**