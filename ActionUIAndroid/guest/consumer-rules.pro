# libactionui.so looks these up by name (JNI_OnLoad in src/main/cpp/actionui_guest_jni.c). Nothing in Kotlin calls
# most of the bridge methods, so a minified app would otherwise strip or rename them and C guests could not call in.
-keep class com.abracode.actionui.guest.ActionUIGuestNative {
    public static *** *(...);
    native <methods>;
}
-keep class com.abracode.actionui.guest.ActionUIGuestActivity
