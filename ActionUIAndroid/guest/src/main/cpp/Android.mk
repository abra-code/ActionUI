# libactionui.so: ActionUI's C interface on Android (actionui_guest_jni.c), for app logic in C or Rust. Built with
# ndk-build, which comes with the NDK. The headers are the ones every platform uses, from this repository.

LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)
LOCAL_MODULE := actionui
LOCAL_SRC_FILES := actionui_guest_jni.c
LOCAL_C_INCLUDES := $(LOCAL_PATH)/../../../../../ActionUICAdapter/include \
                    $(LOCAL_PATH)/../../../../../ActionUIAppKitApplication/include
# Only the C interface and the JNI functions are exported (EXPORT and JNIEXPORT in the source).
LOCAL_CFLAGS := -std=c11 -Wall -Wextra -Werror -fvisibility=hidden
LOCAL_LDLIBS := -llog -ldl
include $(BUILD_SHARED_LIBRARY)
