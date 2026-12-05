# libguest_c_demo.so: the guest shell test app's C guest (guest_c_demo.c), linked against libactionui.so, whose
# folder per ABI the app's build passes as ACTIONUI_LIB_DIR (build.gradle.kts).

LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)
LOCAL_MODULE := guest_c_demo
LOCAL_SRC_FILES := guest_c_demo.c
LOCAL_C_INCLUDES := $(LOCAL_PATH)/../../../../../ActionUICAdapter/include \
                    $(LOCAL_PATH)/../../../../../ActionUIAppKitApplication/include
LOCAL_CFLAGS := -std=c11 -Wall -Wextra -Werror -fvisibility=hidden
LOCAL_LDLIBS := -L$(ACTIONUI_LIB_DIR)/$(TARGET_ARCH_ABI) -lactionui
include $(BUILD_SHARED_LIBRARY)
