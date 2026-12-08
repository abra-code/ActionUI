// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  actionui_guest_jni.c
//  ActionUI's C interface on Android (libactionui.so), for app logic in C or Rust (a guest)
//
//  The functions of ActionUIC.h and ActionUIApp.h, the same names as on Apple systems, Linux and Windows,
//  over the Kotlin library through JNI (ActionUIGuestNative.kt, which does the work on ActionUIModel):
//  - JNI_OnLoad caches the Java VM, the bridge class and its methods: a thread the guest started has no class
//    loader to find them with. ActionUIGuestActivity loads this library before the guest's.
//  - Strings cross as UTF-16 (NewString / GetStringChars), converted here from and to UTF-8, so text outside
//    the Basic Multilingual Plane (emoji) survives; JNI's "modified UTF-8" would not carry it.
//  - The last error is per thread. A call that fails records the bridge's message; a call that succeeds
//    clears it.
//  - Action handlers, the logger, the lifecycle handlers and main-thread callbacks are kept here and called
//    from the bridge's native methods, on the main thread.
//  - What Android does not have (the menu bar, panels, the remote server, host windows) logs a warning and
//    returns false or NULL, as the Linux and Windows hosts do for what they lack.
//

#include <ActionUIC.h>
#include <ActionUIApp.h>

#include <android/log.h>
#include <dlfcn.h>
#include <errno.h>
#include <jni.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LOG_TAG "ActionUI"
#define EXPORT __attribute__((visibility("default")))
#define BRIDGE_CLASS "com/abracode/actionui/guest/ActionUIGuestNative"

static JavaVM *javaVM = NULL;
static jclass bridge = NULL;

// The bridge's methods, looked up once in JNI_OnLoad (ActionUIGuestNative.kt; kept by consumer-rules.pro).
static struct {
    jmethodID takeError, version, log, forwardLog;
    jmethodID registerAction, unregisterAction, setDefaultAction;
    jmethodID setValueString, getValueString, setValueJSON, getValueJSON, appendText;
    jmethodID setPropertyJSON, getPropertyJSON, setStateJSON, getStateJSON, setStateString, getStateString;
    jmethodID setRowsJSON, getRowsJSON, clearRows, columnCount;
    jmethodID selectRowByIndex, selectRowWithContent, clearSelection;
    jmethodID presentModal, dismissModal, presentAlert, dismissDialog, presentToast, dismissToast;
    jmethodID setConfigurationJSON, configurationJSON, runOnMain;
    jmethodID presentWindow, closeWindow, setResourceFolder, resourceFolder, dataFolder, readResource;
    jmethodID getPreference, setPreference;
} m;

// MARK: - Threads

static bool onMainThread(void) {
    // An app process's main thread is the one whose thread ID is the process ID.
    return gettid() == getpid();
}

static pthread_key_t detachKey;
static pthread_once_t detachKeyOnce = PTHREAD_ONCE_INIT;

static void detachThread(void *unused) {
    (void)unused;
    if (javaVM != NULL) {
        (*javaVM)->DetachCurrentThread(javaVM);
    }
}

static void makeDetachKey(void) {
    pthread_key_create(&detachKey, detachThread);
}

/// The calling thread's JNIEnv, attaching a guest's thread to the VM on its first call (detached when the
/// thread ends). NULL before JNI_OnLoad or when the thread cannot be attached.
static JNIEnv *currentEnv(void) {
    if (javaVM == NULL) {
        return NULL;
    }
    JNIEnv *env = NULL;
    jint status = (*javaVM)->GetEnv(javaVM, (void **)&env, JNI_VERSION_1_6);
    if (status == JNI_OK) {
        return env;
    }
    if (status != JNI_EDETACHED) {
        return NULL;
    }
    if ((*javaVM)->AttachCurrentThread(javaVM, &env, NULL) != JNI_OK) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "could not attach a thread to the Java VM");
        return NULL;
    }
    pthread_once(&detachKeyOnce, makeDetachKey);
    pthread_setspecific(detachKey, env);
    return env;
}

// MARK: - The last error (per thread)

static _Thread_local char *lastError = NULL;

static void setErrorOwned(char *message) {
    free(lastError);
    lastError = message;
}

static void setError(const char *format, ...) __attribute__((format(printf, 1, 2)));

static void setError(const char *format, ...) {
    char *message = NULL;
    va_list arguments;
    va_start(arguments, format);
    if (vasprintf(&message, format, arguments) < 0) {
        message = NULL;
    }
    va_end(arguments);
    setErrorOwned(message);
}

static void clearLastError(void) {
    setErrorOwned(NULL);
}

// MARK: - Strings

/// A Java string from UTF-8; a byte sequence that is not UTF-8 becomes U+FFFD. NULL for NULL.
static jstring newString(JNIEnv *env, const char *utf8) {
    if (utf8 == NULL) {
        return NULL;
    }
    size_t length = strlen(utf8);
    // At most one UTF-16 unit per byte: a 4-byte sequence makes 2 units.
    jchar *units = malloc((length + 1) * sizeof(jchar));
    if (units == NULL) {
        return NULL;
    }
    const unsigned char *bytes = (const unsigned char *)utf8;
    size_t count = 0;
    size_t index = 0;
    while (index < length) {
        uint32_t code = bytes[index];
        size_t extra = 0;
        uint32_t minimum = 0;
        if (code < 0x80) {
            extra = 0;
        } else if ((code & 0xE0) == 0xC0) {
            code &= 0x1F;
            extra = 1;
            minimum = 0x80;
        } else if ((code & 0xF0) == 0xE0) {
            code &= 0x0F;
            extra = 2;
            minimum = 0x800;
        } else if ((code & 0xF8) == 0xF0) {
            code &= 0x07;
            extra = 3;
            minimum = 0x10000;
        } else {
            units[count++] = 0xFFFD;
            index += 1;
            continue;
        }
        bool valid = index + extra < length;
        for (size_t next = 1; valid && next <= extra; next++) {
            if ((bytes[index + next] & 0xC0) != 0x80) {
                valid = false;
            } else {
                code = (code << 6) | (bytes[index + next] & 0x3F);
            }
        }
        if (!valid || code < minimum || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) {
            units[count++] = 0xFFFD;
            index += 1;
            continue;
        }
        index += extra + 1;
        if (code >= 0x10000) {
            code -= 0x10000;
            units[count++] = (jchar)(0xD800 + (code >> 10));
            units[count++] = (jchar)(0xDC00 + (code & 0x3FF));
        } else {
            units[count++] = (jchar)code;
        }
    }
    jstring string = (*env)->NewString(env, units, (jsize)count);
    free(units);
    return string;
}

/// A malloc'd UTF-8 copy of a Java string (an unpaired surrogate becomes U+FFFD). NULL for NULL.
static char *copyString(JNIEnv *env, jstring string) {
    if (string == NULL) {
        return NULL;
    }
    jsize length = (*env)->GetStringLength(env, string);
    const jchar *units = (*env)->GetStringChars(env, string, NULL);
    if (units == NULL) {
        return NULL;
    }
    // At most 3 bytes per unit (a surrogate pair, 2 units, makes 4).
    char *utf8 = malloc((size_t)length * 3 + 1);
    if (utf8 == NULL) {
        (*env)->ReleaseStringChars(env, string, units);
        return NULL;
    }
    size_t count = 0;
    for (jsize index = 0; index < length; index++) {
        uint32_t code = units[index];
        if (code >= 0xD800 && code <= 0xDBFF && index + 1 < length &&
            units[index + 1] >= 0xDC00 && units[index + 1] <= 0xDFFF) {
            code = 0x10000 + ((code - 0xD800) << 10) + (units[index + 1] - 0xDC00);
            index += 1;
        } else if (code >= 0xD800 && code <= 0xDFFF) {
            code = 0xFFFD;
        }
        if (code < 0x80) {
            utf8[count++] = (char)code;
        } else if (code < 0x800) {
            utf8[count++] = (char)(0xC0 | (code >> 6));
            utf8[count++] = (char)(0x80 | (code & 0x3F));
        } else if (code < 0x10000) {
            utf8[count++] = (char)(0xE0 | (code >> 12));
            utf8[count++] = (char)(0x80 | ((code >> 6) & 0x3F));
            utf8[count++] = (char)(0x80 | (code & 0x3F));
        } else {
            utf8[count++] = (char)(0xF0 | (code >> 18));
            utf8[count++] = (char)(0x80 | ((code >> 12) & 0x3F));
            utf8[count++] = (char)(0x80 | ((code >> 6) & 0x3F));
            utf8[count++] = (char)(0x80 | (code & 0x3F));
        }
    }
    utf8[count] = '\0';
    (*env)->ReleaseStringChars(env, string, units);
    return utf8;
}

static char *duplicate(const char *text) {
    return text == NULL ? NULL : strdup(text);
}

static void deleteLocal(JNIEnv *env, jobject object) {
    if (object != NULL) {
        (*env)->DeleteLocalRef(env, object);
    }
}

// MARK: - Calling the bridge

/// Records a pending Java exception as the last error and clears it. True when there was one.
static bool takeException(JNIEnv *env, const char *what) {
    if (!(*env)->ExceptionCheck(env)) {
        return false;
    }
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    // Drops what the bridge recorded for this thread before it threw, so a later call does not report it.
    jstring recorded = (jstring)(*env)->CallStaticObjectMethod(env, bridge, m.takeError);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
    }
    deleteLocal(env, recorded);
    setError("%s: the Kotlin library threw (see the log)", what);
    return true;
}

/// After a call: the bridge's message for a failed call, else no error.
static void collectError(JNIEnv *env) {
    jstring message = (jstring)(*env)->CallStaticObjectMethod(env, bridge, m.takeError);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return;
    }
    setErrorOwned(copyString(env, message));
    deleteLocal(env, message);
}

/// The env for a call, or NULL with the error set (the library was not loaded by the activity).
static JNIEnv *callEnv(const char *what) {
    JNIEnv *env = currentEnv();
    if (env == NULL || bridge == NULL) {
        setError("%s: ActionUI is not loaded (ActionUIGuestActivity loads libactionui.so)", what);
        return NULL;
    }
    return env;
}

static bool callBool(JNIEnv *env, const char *what, jmethodID method, ...) {
    va_list arguments;
    va_start(arguments, method);
    jboolean result = (*env)->CallStaticBooleanMethodV(env, bridge, method, arguments);
    va_end(arguments);
    if (takeException(env, what)) {
        return false;
    }
    collectError(env);
    return result == JNI_TRUE;
}

static jlong callLong(JNIEnv *env, const char *what, jlong onFailure, jmethodID method, ...) {
    va_list arguments;
    va_start(arguments, method);
    jlong result = (*env)->CallStaticLongMethodV(env, bridge, method, arguments);
    va_end(arguments);
    if (takeException(env, what)) {
        return onFailure;
    }
    collectError(env);
    return result;
}

static void callVoid(JNIEnv *env, const char *what, jmethodID method, ...) {
    va_list arguments;
    va_start(arguments, method);
    (*env)->CallStaticVoidMethodV(env, bridge, method, arguments);
    va_end(arguments);
    if (!takeException(env, what)) {
        collectError(env);
    }
}

/// A call that returns a String: a malloc'd UTF-8 copy, or NULL.
static char *callString(JNIEnv *env, const char *what, jmethodID method, ...) {
    va_list arguments;
    va_start(arguments, method);
    jstring result = (jstring)(*env)->CallStaticObjectMethodV(env, bridge, method, arguments);
    va_end(arguments);
    if (takeException(env, what)) {
        return NULL;
    }
    collectError(env);
    char *copy = copyString(env, result);
    deleteLocal(env, result);
    return copy;
}

/// False, with the error set, when a required string is NULL.
static bool required(const char *what, const char *value, const char *name) {
    if (value != NULL) {
        return true;
    }
    setError("%s: %s must not be NULL", what, name);
    return false;
}

/// For what Android does not have: a warning in the log and the last error.
static void notOnAndroid(const char *what) {
    setError("%s is not available on Android", what);
    __android_log_print(ANDROID_LOG_WARN, LOG_TAG, "%s is not available on Android", what);
}

// MARK: - Loading

typedef struct {
    const char *name;
    const char *signature;
    jmethodID *method;
} BridgeMethod;

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)reserved;
    JNIEnv *env = NULL;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        return JNI_ERR;
    }
    jclass found = (*env)->FindClass(env, BRIDGE_CLASS);
    if (found == NULL) {
        (*env)->ExceptionClear(env);
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "libactionui: no %s (is the :guest module in the app?)", BRIDGE_CLASS);
        return JNI_ERR;
    }
    bridge = (*env)->NewGlobalRef(env, found);
    (*env)->DeleteLocalRef(env, found);

#define S "Ljava/lang/String;"
    const BridgeMethod methods[] = {
        {"takeError", "()" S, &m.takeError},
        {"version", "()" S, &m.version},
        {"log", "(" S "I)V", &m.log},
        {"forwardLog", "(Z)V", &m.forwardLog},
        {"registerAction", "(" S ")Z", &m.registerAction},
        {"unregisterAction", "(" S ")Z", &m.unregisterAction},
        {"setDefaultAction", "(Z)Z", &m.setDefaultAction},
        {"setValueString", "(" S "JJ" S ")Z", &m.setValueString},
        {"getValueString", "(" S "JJ)" S, &m.getValueString},
        {"setValueJSON", "(" S "JJ" S ")Z", &m.setValueJSON},
        {"getValueJSON", "(" S "JJ)" S, &m.getValueJSON},
        {"appendText", "(" S "J" S ")Z", &m.appendText},
        {"setPropertyJSON", "(" S "J" S S ")Z", &m.setPropertyJSON},
        {"getPropertyJSON", "(" S "J" S ")" S, &m.getPropertyJSON},
        {"setStateJSON", "(" S "J" S S ")Z", &m.setStateJSON},
        {"getStateJSON", "(" S "J" S ")" S, &m.getStateJSON},
        {"setStateString", "(" S "J" S S ")Z", &m.setStateString},
        {"getStateString", "(" S "J" S ")" S, &m.getStateString},
        {"setRowsJSON", "(" S "J" S "Z)Z", &m.setRowsJSON},
        {"getRowsJSON", "(" S "J)" S, &m.getRowsJSON},
        {"clearRows", "(" S "J)Z", &m.clearRows},
        {"columnCount", "(" S "J)J", &m.columnCount},
        {"selectRowByIndex", "(" S "JJ)Z", &m.selectRowByIndex},
        {"selectRowWithContent", "(" S "J" S "J)J", &m.selectRowWithContent},
        {"clearSelection", "(" S "J)Z", &m.clearSelection},
        {"presentModal", "(" S S "I" S ")Z", &m.presentModal},
        {"dismissModal", "(" S ")Z", &m.dismissModal},
        {"presentAlert", "(" S S S S "Z)Z", &m.presentAlert},
        {"dismissDialog", "(" S ")Z", &m.dismissDialog},
        {"presentToast", "(" S S "D" S S ")Z", &m.presentToast},
        {"dismissToast", "(" S ")Z", &m.dismissToast},
        {"setConfigurationJSON", "(" S ")Z", &m.setConfigurationJSON},
        {"configurationJSON", "()" S, &m.configurationJSON},
        {"runOnMain", "(JJ)V", &m.runOnMain},
        {"presentWindow", "(" S S S S ")Z", &m.presentWindow},
        {"closeWindow", "(" S ")Z", &m.closeWindow},
        {"setResourceFolder", "(" S ")Z", &m.setResourceFolder},
        {"resourceFolder", "()" S, &m.resourceFolder},
        {"dataFolder", "()" S, &m.dataFolder},
        {"readResource", "(" S ")[B", &m.readResource},
        {"getPreference", "(" S ")" S, &m.getPreference},
        {"setPreference", "(" S S ")Z", &m.setPreference},
    };
#undef S
    for (size_t index = 0; index < sizeof(methods) / sizeof(methods[0]); index++) {
        *methods[index].method = (*env)->GetStaticMethodID(env, bridge, methods[index].name, methods[index].signature);
        if (*methods[index].method == NULL) {
            (*env)->ExceptionClear(env);
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "libactionui: no method %s %s on the bridge",
                                methods[index].name, methods[index].signature);
            return JNI_ERR;
        }
    }
    javaVM = vm;
    return JNI_VERSION_1_6;
}

// MARK: - Version, errors, strings, logging

EXPORT char *actionUIGetVersion(void) {
    JNIEnv *env = callEnv("actionUIGetVersion");
    return env == NULL ? NULL : callString(env, "actionUIGetVersion", m.version);
}

EXPORT char *actionUIGetLastError(void) {
    return duplicate(lastError);
}

EXPORT void actionUIClearError(void) {
    clearLastError();
}

EXPORT void actionUIFreeString(char *str) {
    free(str);
}

static pthread_mutex_t tableLock = PTHREAD_MUTEX_INITIALIZER;
static ActionUILoggerCallback loggerCallback = NULL;

EXPORT void actionUISetLogger(ActionUILoggerCallback callback) {
    JNIEnv *env = callEnv("actionUISetLogger");
    if (env == NULL) {
        return;
    }
    pthread_mutex_lock(&tableLock);
    loggerCallback = callback;
    pthread_mutex_unlock(&tableLock);
    callVoid(env, "actionUISetLogger", m.forwardLog, callback != NULL ? JNI_TRUE : JNI_FALSE);
}

EXPORT void actionUILog(const char *message, ActionUILogLevel level) {
    JNIEnv *env = callEnv("actionUILog");
    if (env == NULL || message == NULL) {
        return;
    }
    jstring text = newString(env, message);
    callVoid(env, "actionUILog", m.log, text, (jint)level);
    deleteLocal(env, text);
}

JNIEXPORT void JNICALL Java_com_abracode_actionui_guest_ActionUIGuestNative_nativeLog(JNIEnv *env, jclass type, jstring message, jint level) {
    (void)type;
    pthread_mutex_lock(&tableLock);
    ActionUILoggerCallback callback = loggerCallback;
    pthread_mutex_unlock(&tableLock);
    if (callback == NULL) {
        return;
    }
    char *text = copyString(env, message);
    callback(text != NULL ? text : "", (ActionUILogLevel)level);
    free(text);
}

// MARK: - Action handlers

typedef struct {
    char *actionID;
    ActionUIActionHandler handler;
} ActionEntry;

static ActionEntry *actions = NULL;
static size_t actionCount = 0;
static ActionUIActionHandler defaultHandler = NULL;

/// The handler for actionID, or the default one; the caller holds tableLock.
static ActionUIActionHandler handlerFor(const char *actionID) {
    for (size_t index = 0; index < actionCount; index++) {
        if (strcmp(actions[index].actionID, actionID) == 0) {
            return actions[index].handler;
        }
    }
    return defaultHandler;
}

EXPORT bool actionUIRegisterActionHandler(const char *actionID, ActionUIActionHandler handler) {
    if (!required("actionUIRegisterActionHandler", actionID, "actionID")) {
        return false;
    }
    if (handler == NULL) {
        return actionUIUnregisterActionHandler(actionID);
    }
    JNIEnv *env = callEnv("actionUIRegisterActionHandler");
    if (env == NULL) {
        return false;
    }
    pthread_mutex_lock(&tableLock);
    bool replaced = false;
    for (size_t index = 0; index < actionCount; index++) {
        if (strcmp(actions[index].actionID, actionID) == 0) {
            actions[index].handler = handler;
            replaced = true;
        }
    }
    if (!replaced) {
        ActionEntry *grown = realloc(actions, (actionCount + 1) * sizeof(ActionEntry));
        char *copy = strdup(actionID);
        if (grown == NULL || copy == NULL) {
            free(copy);
            if (grown != NULL) {
                actions = grown;
            }
            pthread_mutex_unlock(&tableLock);
            setError("actionUIRegisterActionHandler: out of memory");
            return false;
        }
        actions = grown;
        actions[actionCount].actionID = copy;
        actions[actionCount].handler = handler;
        actionCount += 1;
    }
    pthread_mutex_unlock(&tableLock);
    jstring id = newString(env, actionID);
    bool registered = callBool(env, "actionUIRegisterActionHandler", m.registerAction, id);
    deleteLocal(env, id);
    return registered;
}

EXPORT bool actionUIUnregisterActionHandler(const char *actionID) {
    if (!required("actionUIUnregisterActionHandler", actionID, "actionID")) {
        return false;
    }
    JNIEnv *env = callEnv("actionUIUnregisterActionHandler");
    if (env == NULL) {
        return false;
    }
    pthread_mutex_lock(&tableLock);
    for (size_t index = 0; index < actionCount; index++) {
        if (strcmp(actions[index].actionID, actionID) == 0) {
            free(actions[index].actionID);
            actions[index] = actions[actionCount - 1];
            actionCount -= 1;
            break;
        }
    }
    pthread_mutex_unlock(&tableLock);
    jstring id = newString(env, actionID);
    bool unregistered = callBool(env, "actionUIUnregisterActionHandler", m.unregisterAction, id);
    deleteLocal(env, id);
    return unregistered;
}

EXPORT void actionUISetDefaultActionHandler(ActionUIActionHandler handler) {
    JNIEnv *env = callEnv("actionUISetDefaultActionHandler");
    if (env == NULL) {
        return;
    }
    pthread_mutex_lock(&tableLock);
    defaultHandler = handler;
    pthread_mutex_unlock(&tableLock);
    callBool(env, "actionUISetDefaultActionHandler", m.setDefaultAction, handler != NULL ? JNI_TRUE : JNI_FALSE);
}

EXPORT void actionUIRemoveDefaultActionHandler(void) {
    actionUISetDefaultActionHandler(NULL);
}

JNIEXPORT void JNICALL Java_com_abracode_actionui_guest_ActionUIGuestNative_nativeAction(
    JNIEnv *env, jclass type, jstring actionID, jstring windowUUID, jlong viewID, jlong viewPartID, jstring contextJSON) {
    (void)type;
    char *action = copyString(env, actionID);
    if (action == NULL) {
        return;
    }
    pthread_mutex_lock(&tableLock);
    ActionUIActionHandler handler = handlerFor(action);
    pthread_mutex_unlock(&tableLock);
    if (handler != NULL) {
        char *window = copyString(env, windowUUID);
        char *context = copyString(env, contextJSON);
        handler(action, window != NULL ? window : "", (int64_t)viewID, (int64_t)viewPartID, context);
        free(window);
        free(context);
    }
    free(action);
}

// MARK: - Values

EXPORT bool actionUISetElementValueString(const char *windowUUID, int64_t viewID, int64_t viewPartID,
                                          const char *valueString, const char *contentType) {
    (void)contentType;  // the element's own value type decides how the text is read, as on the other platforms
    const char *what = "actionUISetElementValueString";
    if (!required(what, windowUUID, "windowUUID") || !required(what, valueString, "valueString")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring value = newString(env, valueString);
    bool set = callBool(env, what, m.setValueString, window, (jlong)viewID, (jlong)viewPartID, value);
    deleteLocal(env, window);
    deleteLocal(env, value);
    return set;
}

EXPORT char *actionUIGetElementValueString(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *contentType) {
    (void)contentType;
    const char *what = "actionUIGetElementValueString";
    if (!required(what, windowUUID, "windowUUID")) {
        return NULL;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return NULL;
    }
    jstring window = newString(env, windowUUID);
    char *value = callString(env, what, m.getValueString, window, (jlong)viewID, (jlong)viewPartID);
    deleteLocal(env, window);
    return value;
}

EXPORT bool actionUISetStringValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *value) {
    return actionUISetElementValueString(windowUUID, viewID, viewPartID, value, NULL);
}

EXPORT char *actionUIGetStringValue(const char *windowUUID, int64_t viewID, int64_t viewPartID) {
    return actionUIGetElementValueString(windowUUID, viewID, viewPartID, NULL);
}

EXPORT bool actionUISetIntValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, int64_t value) {
    char text[32];
    snprintf(text, sizeof(text), "%lld", (long long)value);
    return actionUISetElementValueString(windowUUID, viewID, viewPartID, text, NULL);
}

EXPORT bool actionUISetDoubleValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, double value) {
    char text[40];
    snprintf(text, sizeof(text), "%.17g", value);
    return actionUISetElementValueString(windowUUID, viewID, viewPartID, text, NULL);
}

EXPORT bool actionUISetBoolValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, bool value) {
    return actionUISetElementValueString(windowUUID, viewID, viewPartID, value ? "true" : "false", NULL);
}

/// The value's text, or NULL with the error set (no value is an error for a typed getter).
static char *valueText(const char *what, const char *windowUUID, int64_t viewID, int64_t viewPartID) {
    char *text = actionUIGetElementValueString(windowUUID, viewID, viewPartID, NULL);
    if (text == NULL && lastError == NULL) {
        setError("%s: element %lld has no value", what, (long long)viewID);
    }
    return text;
}

EXPORT bool actionUIGetIntValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, int64_t *outValue) {
    const char *what = "actionUIGetIntValue";
    if (outValue == NULL) {
        setError("%s: outValue must not be NULL", what);
        return false;
    }
    char *text = valueText(what, windowUUID, viewID, viewPartID);
    if (text == NULL) {
        return false;
    }
    char *end = NULL;
    errno = 0;
    long long parsed = strtoll(text, &end, 10);
    bool whole = end != text && *end == '\0' && errno != ERANGE;
    if (!whole) {
        // A Double value with no fraction, such as "3.0", reads as an integer too. The range check comes first:
        // converting a double outside int64 (or NaN) to an integer is undefined.
        double number = strtod(text, &end);
        whole = end != text && *end == '\0' && number >= -9223372036854775808.0 && number < 9223372036854775808.0 &&
                number == (double)(long long)number;
        parsed = whole ? (long long)number : 0;
    }
    if (!whole) {
        setError("%s: element %lld's value '%s' is not an integer", what, (long long)viewID, text);
    } else {
        *outValue = (int64_t)parsed;
    }
    free(text);
    return whole;
}

EXPORT bool actionUIGetDoubleValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, double *outValue) {
    const char *what = "actionUIGetDoubleValue";
    if (outValue == NULL) {
        setError("%s: outValue must not be NULL", what);
        return false;
    }
    char *text = valueText(what, windowUUID, viewID, viewPartID);
    if (text == NULL) {
        return false;
    }
    char *end = NULL;
    double parsed = strtod(text, &end);
    bool number = end != text && *end == '\0';
    if (!number) {
        setError("%s: element %lld's value '%s' is not a number", what, (long long)viewID, text);
    } else {
        *outValue = parsed;
    }
    free(text);
    return number;
}

EXPORT bool actionUIGetBoolValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, bool *outValue) {
    const char *what = "actionUIGetBoolValue";
    if (outValue == NULL) {
        setError("%s: outValue must not be NULL", what);
        return false;
    }
    char *text = valueText(what, windowUUID, viewID, viewPartID);
    if (text == NULL) {
        return false;
    }
    bool known = strcmp(text, "true") == 0 || strcmp(text, "false") == 0;
    if (!known) {
        setError("%s: element %lld's value '%s' is not a boolean", what, (long long)viewID, text);
    } else {
        *outValue = strcmp(text, "true") == 0;
    }
    free(text);
    return known;
}

EXPORT bool actionUISetElementValueJSON(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *valueJSON) {
    const char *what = "actionUISetElementValueJSON";
    if (!required(what, windowUUID, "windowUUID") || !required(what, valueJSON, "valueJSON")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring json = newString(env, valueJSON);
    bool set = callBool(env, what, m.setValueJSON, window, (jlong)viewID, (jlong)viewPartID, json);
    deleteLocal(env, window);
    deleteLocal(env, json);
    return set;
}

EXPORT char *actionUIGetElementValueJSON(const char *windowUUID, int64_t viewID, int64_t viewPartID) {
    const char *what = "actionUIGetElementValueJSON";
    if (!required(what, windowUUID, "windowUUID")) {
        return NULL;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return NULL;
    }
    jstring window = newString(env, windowUUID);
    char *json = callString(env, what, m.getValueJSON, window, (jlong)viewID, (jlong)viewPartID);
    deleteLocal(env, window);
    return json;
}

EXPORT bool actionUIAppendElementText(const char *windowUUID, int64_t viewID, const char *text) {
    const char *what = "actionUIAppendElementText";
    if (!required(what, windowUUID, "windowUUID") || !required(what, text, "text")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring appended = newString(env, text);
    bool done = callBool(env, what, m.appendText, window, (jlong)viewID, appended);
    deleteLocal(env, window);
    deleteLocal(env, appended);
    return done;
}

// MARK: - Properties and state

/// The shape every "set by name" call shares: window, ID, a name and a value, all required.
static bool setNamed(const char *what, jmethodID method, const char *windowUUID, int64_t viewID,
                     const char *name, const char *nameLabel, const char *value, const char *valueLabel) {
    if (!required(what, windowUUID, "windowUUID") || !required(what, name, nameLabel) || !required(what, value, valueLabel)) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring jname = newString(env, name);
    jstring jvalue = newString(env, value);
    bool set = callBool(env, what, method, window, (jlong)viewID, jname, jvalue);
    deleteLocal(env, window);
    deleteLocal(env, jname);
    deleteLocal(env, jvalue);
    return set;
}

static char *getNamed(const char *what, jmethodID method, const char *windowUUID, int64_t viewID,
                      const char *name, const char *nameLabel) {
    if (!required(what, windowUUID, "windowUUID") || !required(what, name, nameLabel)) {
        return NULL;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return NULL;
    }
    jstring window = newString(env, windowUUID);
    jstring jname = newString(env, name);
    char *value = callString(env, what, method, window, (jlong)viewID, jname);
    deleteLocal(env, window);
    deleteLocal(env, jname);
    return value;
}

EXPORT bool actionUISetElementPropertyJSON(const char *windowUUID, int64_t viewID, const char *propertyName, const char *valueJSON) {
    return setNamed("actionUISetElementPropertyJSON", m.setPropertyJSON, windowUUID, viewID,
                    propertyName, "propertyName", valueJSON, "valueJSON");
}

EXPORT char *actionUIGetElementPropertyJSON(const char *windowUUID, int64_t viewID, const char *propertyName) {
    return getNamed("actionUIGetElementPropertyJSON", m.getPropertyJSON, windowUUID, viewID, propertyName, "propertyName");
}

EXPORT bool actionUISetElementStateJSON(const char *windowUUID, int64_t viewID, const char *key, const char *valueJSON) {
    return setNamed("actionUISetElementStateJSON", m.setStateJSON, windowUUID, viewID, key, "key", valueJSON, "valueJSON");
}

EXPORT char *actionUIGetElementStateJSON(const char *windowUUID, int64_t viewID, const char *key) {
    return getNamed("actionUIGetElementStateJSON", m.getStateJSON, windowUUID, viewID, key, "key");
}

EXPORT bool actionUISetElementStateFromString(const char *windowUUID, int64_t viewID, const char *key, const char *value) {
    return setNamed("actionUISetElementStateFromString", m.setStateString, windowUUID, viewID, key, "key", value, "value");
}

EXPORT char *actionUIGetElementStateString(const char *windowUUID, int64_t viewID, const char *key) {
    return getNamed("actionUIGetElementStateString", m.getStateString, windowUUID, viewID, key, "key");
}

// MARK: - Rows and selection

static bool setRows(const char *what, const char *windowUUID, int64_t viewID, const char *rowsJSON, bool append) {
    if (!required(what, windowUUID, "windowUUID") || !required(what, rowsJSON, "rowsJSON")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring rows = newString(env, rowsJSON);
    bool set = callBool(env, what, m.setRowsJSON, window, (jlong)viewID, rows, append ? JNI_TRUE : JNI_FALSE);
    deleteLocal(env, window);
    deleteLocal(env, rows);
    return set;
}

EXPORT bool actionUISetElementRowsJSON(const char *windowUUID, int64_t viewID, const char *rowsJSON) {
    return setRows("actionUISetElementRowsJSON", windowUUID, viewID, rowsJSON, false);
}

EXPORT bool actionUIAppendElementRowsJSON(const char *windowUUID, int64_t viewID, const char *rowsJSON) {
    return setRows("actionUIAppendElementRowsJSON", windowUUID, viewID, rowsJSON, true);
}

EXPORT char *actionUIGetElementRowsJSON(const char *windowUUID, int64_t viewID) {
    const char *what = "actionUIGetElementRowsJSON";
    if (!required(what, windowUUID, "windowUUID")) {
        return NULL;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return NULL;
    }
    jstring window = newString(env, windowUUID);
    char *rows = callString(env, what, m.getRowsJSON, window, (jlong)viewID);
    deleteLocal(env, window);
    return rows;
}

/// The shape of the calls that take only a window and an element ID and return true when done.
static bool windowAndID(const char *what, jmethodID method, const char *windowUUID, int64_t viewID) {
    if (!required(what, windowUUID, "windowUUID")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    bool done = callBool(env, what, method, window, (jlong)viewID);
    deleteLocal(env, window);
    return done;
}

EXPORT void actionUIClearElementRows(const char *windowUUID, int64_t viewID) {
    windowAndID("actionUIClearElementRows", m.clearRows, windowUUID, viewID);
}

EXPORT int64_t actionUIGetElementColumnCount(const char *windowUUID, int64_t viewID) {
    const char *what = "actionUIGetElementColumnCount";
    if (!required(what, windowUUID, "windowUUID")) {
        return -1;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return -1;
    }
    jstring window = newString(env, windowUUID);
    jlong count = callLong(env, what, -1, m.columnCount, window, (jlong)viewID);
    deleteLocal(env, window);
    return (int64_t)count;
}

EXPORT bool actionUISelectElementRowByIndex(const char *windowUUID, int64_t viewID, int64_t index) {
    const char *what = "actionUISelectElementRowByIndex";
    if (!required(what, windowUUID, "windowUUID")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    bool selected = callBool(env, what, m.selectRowByIndex, window, (jlong)viewID, (jlong)index);
    deleteLocal(env, window);
    return selected;
}

EXPORT int64_t actionUISelectElementRowWithContent(const char *windowUUID, int64_t viewID, const char *text, int64_t column) {
    const char *what = "actionUISelectElementRowWithContent";
    if (!required(what, windowUUID, "windowUUID") || !required(what, text, "text")) {
        return -1;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return -1;
    }
    jstring window = newString(env, windowUUID);
    jstring content = newString(env, text);
    jlong index = callLong(env, what, -1, m.selectRowWithContent, window, (jlong)viewID, content, (jlong)column);
    deleteLocal(env, window);
    deleteLocal(env, content);
    return (int64_t)index;
}

EXPORT void actionUIClearElementSelection(const char *windowUUID, int64_t viewID) {
    windowAndID("actionUIClearElementSelection", m.clearSelection, windowUUID, viewID);
}

// MARK: - Modals, dialogs and toasts

/// The calls that take only a window.
static bool windowOnly(const char *what, jmethodID method, const char *windowUUID) {
    if (!required(what, windowUUID, "windowUUID")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    bool done = callBool(env, what, method, window);
    deleteLocal(env, window);
    return done;
}

EXPORT bool actionUIPresentModal(const char *windowUUID, const char *jsonString, const char *format,
                                 ActionUIModalStyle style, const char *onDismissActionID) {
    const char *what = "actionUIPresentModal";
    if (!required(what, windowUUID, "windowUUID") || !required(what, jsonString, "jsonString")) {
        return false;
    }
    if (format != NULL && strcmp(format, "json") != 0) {
        setError("%s: format '%s' is not available on Android (only json)", what, format);
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring json = newString(env, jsonString);
    jstring dismissed = newString(env, onDismissActionID);
    bool presented = callBool(env, what, m.presentModal, window, json, (jint)style, dismissed);
    deleteLocal(env, window);
    deleteLocal(env, json);
    deleteLocal(env, dismissed);
    return presented;
}

EXPORT void actionUIDismissModal(const char *windowUUID) {
    windowOnly("actionUIDismissModal", m.dismissModal, windowUUID);
}

static bool presentDialog(const char *what, const char *windowUUID, const char *title, const char *message,
                          const char *buttonsJSON, bool confirmation) {
    if (!required(what, windowUUID, "windowUUID") || !required(what, title, "title")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring jtitle = newString(env, title);
    jstring jmessage = newString(env, message);
    jstring buttons = newString(env, buttonsJSON);
    bool presented = callBool(env, what, m.presentAlert, window, jtitle, jmessage, buttons,
                              confirmation ? JNI_TRUE : JNI_FALSE);
    deleteLocal(env, window);
    deleteLocal(env, jtitle);
    deleteLocal(env, jmessage);
    deleteLocal(env, buttons);
    return presented;
}

EXPORT bool actionUIPresentAlert(const char *windowUUID, const char *title, const char *message, const char *buttonsJSON) {
    return presentDialog("actionUIPresentAlert", windowUUID, title, message, buttonsJSON, false);
}

EXPORT bool actionUIPresentConfirmationDialog(const char *windowUUID, const char *title, const char *message, const char *buttonsJSON) {
    if (!required("actionUIPresentConfirmationDialog", buttonsJSON, "buttonsJSON")) {
        return false;
    }
    return presentDialog("actionUIPresentConfirmationDialog", windowUUID, title, message, buttonsJSON, true);
}

EXPORT void actionUIDismissDialog(const char *windowUUID) {
    windowOnly("actionUIDismissDialog", m.dismissDialog, windowUUID);
}

EXPORT bool actionUIPresentToast(const char *windowUUID, const char *message, double duration,
                                 const char *actionTitle, const char *actionID) {
    const char *what = "actionUIPresentToast";
    if (!required(what, windowUUID, "windowUUID") || !required(what, message, "message")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring window = newString(env, windowUUID);
    jstring text = newString(env, message);
    jstring title = newString(env, actionTitle);
    jstring id = newString(env, actionID);
    bool presented = callBool(env, what, m.presentToast, window, text, (jdouble)duration, title, id);
    deleteLocal(env, window);
    deleteLocal(env, text);
    deleteLocal(env, title);
    deleteLocal(env, id);
    return presented;
}

EXPORT void actionUIDismissToast(const char *windowUUID) {
    windowOnly("actionUIDismissToast", m.dismissToast, windowUUID);
}

// MARK: - Configuration

EXPORT bool actionUISetConfigurationJSON(const char *configurationJSON) {
    const char *what = "actionUISetConfigurationJSON";
    if (!required(what, configurationJSON, "configurationJSON")) {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring json = newString(env, configurationJSON);
    bool set = callBool(env, what, m.setConfigurationJSON, json);
    deleteLocal(env, json);
    return set;
}

EXPORT char *actionUIGetConfigurationJSON(void) {
    JNIEnv *env = callEnv("actionUIGetConfigurationJSON");
    return env == NULL ? NULL : callString(env, "actionUIGetConfigurationJSON", m.configurationJSON);
}

// MARK: - Main thread

EXPORT void actionUIRunOnMainThread(ActionUIMainThreadCallback callback, void *context) {
    if (callback == NULL) {
        return;
    }
    JNIEnv *env = currentEnv();
    if (env == NULL || bridge == NULL) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "actionUIRunOnMainThread: ActionUI is not loaded");
        return;
    }
    (*env)->CallStaticVoidMethod(env, bridge, m.runOnMain, (jlong)(intptr_t)callback, (jlong)(intptr_t)context);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
    }
}

EXPORT bool actionUIIsMainThread(void) {
    return onMainThread();
}

JNIEXPORT void JNICALL Java_com_abracode_actionui_guest_ActionUIGuestNative_nativeRunCallback(JNIEnv *env, jclass type, jlong callback, jlong context) {
    (void)env;
    (void)type;
    ActionUIMainThreadCallback function = (ActionUIMainThreadCallback)(intptr_t)callback;
    function((void *)(intptr_t)context);
}

// MARK: - Not on Android: structure changes, origins, trust, content limits

// Planned for Android once a guest needs them; the Kotlin library has insertElement and removeElement.
EXPORT int64_t actionUIInsertElement(const char *windowUUID, int64_t parentID, const char *json, const char *container,
                                     ActionUIInsertPosition position, int64_t positionParam) {
    (void)windowUUID; (void)parentID; (void)json; (void)container; (void)position; (void)positionParam;
    notOnAndroid("actionUIInsertElement");
    return -1;
}

EXPORT char *actionUIInsertRow(const char *windowUUID, int64_t parentID, const char *json, const char *container,
                               ActionUIInsertPosition position, int64_t positionParam) {
    (void)windowUUID; (void)parentID; (void)json; (void)container; (void)position; (void)positionParam;
    notOnAndroid("actionUIInsertRow");
    return NULL;
}

EXPORT bool actionUIRemoveElement(const char *windowUUID, int64_t viewID) {
    (void)windowUUID; (void)viewID;
    notOnAndroid("actionUIRemoveElement");
    return false;
}

EXPORT void actionUIRemoveWindow(const char *windowUUID) {
    // Nothing to forget here: actionUIAppCloseWindow forgets a guest window's model when it closes it
    // (ActionUIGuestApp.close), and a window that only leaves the screen keeps its model to be shown again.
    (void)windowUUID;
}

EXPORT char *actionUIGetElementInfoJSON(const char *windowUUID) {
    (void)windowUUID;
    notOnAndroid("actionUIGetElementInfoJSON");
    return NULL;
}

EXPORT char *actionUIGetElementOrigin(const char *windowUUID, int64_t viewID) {
    (void)windowUUID; (void)viewID;
    notOnAndroid("actionUIGetElementOrigin");
    return NULL;
}

EXPORT void actionUISetTrustPolicy(ActionUITrustCallback trust, ActionUICapabilityCallback allows) {
    (void)trust; (void)allows;
    notOnAndroid("actionUISetTrustPolicy");
}

EXPORT bool actionUIGetContentSizeLimits(const char *windowUUID, double *outMinWidth, double *outMinHeight,
                                         double *outMaxWidth, double *outMaxHeight) {
    (void)windowUUID; (void)outMinWidth; (void)outMinHeight; (void)outMaxWidth; (void)outMaxHeight;
    notOnAndroid("actionUIGetContentSizeLimits");
    return false;
}

EXPORT double actionUIGetWindowBarsHeight(const char *windowUUID) {
    (void)windowUUID;
    notOnAndroid("actionUIGetWindowBarsHeight");
    return 0;
}

// The Linux host's own functions, which the header declares on any Linux kernel (Android has one too).
EXPORT bool actionUILoadIntoHostWindowFromURL(void *gtkWindow, const char *urlString, const char *windowUUID, const char *subtitle) {
    (void)gtkWindow; (void)urlString; (void)windowUUID; (void)subtitle;
    notOnAndroid("actionUILoadIntoHostWindowFromURL");
    return false;
}

EXPORT bool actionUILoadIntoHostWindowFromJSON(void *gtkWindow, const char *jsonString, const char *windowUUID, const char *subtitle) {
    (void)gtkWindow; (void)jsonString; (void)windowUUID; (void)subtitle;
    notOnAndroid("actionUILoadIntoHostWindowFromJSON");
    return false;
}

EXPORT void actionUIInstallMainLoopBridge(void) {
    // The main Looper runs ActionUI's work already: nothing to install.
}

EXPORT bool actionUILoadMenuBarJSON(const char *json) {
    (void)json;
    notOnAndroid("actionUILoadMenuBarJSON");
    return false;
}

EXPORT bool actionUIReplaceMenuBarJSON(const char *key, const char *json) {
    (void)key; (void)json;
    notOnAndroid("actionUIReplaceMenuBarJSON");
    return false;
}

// MARK: - The app (ActionUIApp.h): lifecycle

// Numbered as ActionUIGuestApp.Event (ActionUIGuestApp.kt).
enum {
    WillFinishLaunching = 0,
    DidFinishLaunching,
    WillBecomeActive,
    DidBecomeActive,
    WillResignActive,
    DidResignActive,
    WillTerminate,
    EventCount
};

static ActionUIAppLifecycleHandler lifecycleHandlers[EventCount];
static ActionUIAppWindowHandler windowWillPresentHandler = NULL;
static ActionUIAppWindowHandler windowWillCloseHandler = NULL;

static void setLifecycleHandler(int event, ActionUIAppLifecycleHandler handler) {
    pthread_mutex_lock(&tableLock);
    lifecycleHandlers[event] = handler;
    pthread_mutex_unlock(&tableLock);
}

EXPORT void actionUIAppSetWillFinishLaunchingHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(WillFinishLaunching, handler);
}

EXPORT void actionUIAppSetDidFinishLaunchingHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(DidFinishLaunching, handler);
}

EXPORT void actionUIAppSetWillBecomeActiveHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(WillBecomeActive, handler);
}

EXPORT void actionUIAppSetDidBecomeActiveHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(DidBecomeActive, handler);
}

EXPORT void actionUIAppSetWillResignActiveHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(WillResignActive, handler);
}

EXPORT void actionUIAppSetDidResignActiveHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(DidResignActive, handler);
}

EXPORT void actionUIAppSetWillTerminateHandler(ActionUIAppLifecycleHandler handler) {
    setLifecycleHandler(WillTerminate, handler);
}

EXPORT void actionUIAppSetShouldTerminateHandler(ActionUIAppShouldTerminateHandler handler) {
    if (handler != NULL) {
        // Android ends an app without asking it, as iOS does.
        __android_log_print(ANDROID_LOG_WARN, LOG_TAG,
                            "actionUIAppSetShouldTerminateHandler: Android does not ask before it ends an app; the handler is not called");
    }
}

EXPORT void actionUIAppSetWindowWillCloseHandler(ActionUIAppWindowHandler handler) {
    pthread_mutex_lock(&tableLock);
    windowWillCloseHandler = handler;
    pthread_mutex_unlock(&tableLock);
}

EXPORT void actionUIAppSetWindowWillPresentHandler(ActionUIAppWindowHandler handler) {
    pthread_mutex_lock(&tableLock);
    windowWillPresentHandler = handler;
    pthread_mutex_unlock(&tableLock);
}

JNIEXPORT void JNICALL Java_com_abracode_actionui_guest_ActionUIGuestNative_nativeLifecycle(JNIEnv *env, jclass type, jint event) {
    (void)env;
    (void)type;
    if (event < 0 || event >= EventCount) {
        return;
    }
    pthread_mutex_lock(&tableLock);
    ActionUIAppLifecycleHandler handler = lifecycleHandlers[event];
    pthread_mutex_unlock(&tableLock);
    if (handler != NULL) {
        handler();
    }
}

JNIEXPORT void JNICALL Java_com_abracode_actionui_guest_ActionUIGuestNative_nativeWindowEvent(JNIEnv *env, jclass type, jint event, jstring windowUUID) {
    (void)type;
    pthread_mutex_lock(&tableLock);
    ActionUIAppWindowHandler handler = event == 0 ? windowWillPresentHandler : windowWillCloseHandler;
    pthread_mutex_unlock(&tableLock);
    if (handler == NULL) {
        return;
    }
    char *window = copyString(env, windowUUID);
    handler(window != NULL ? window : "");
    free(window);
}

// MARK: - The app: identity, running, windows

EXPORT void actionUIAppSetName(const char *name) {
    // The manifest names an Android app.
    (void)name;
}

EXPORT void actionUIAppSetApplicationID(const char *applicationID) {
    // The package name is an Android app's ID.
    (void)applicationID;
}

EXPORT void actionUIAppSetIcon(const char *path) {
    // The manifest gives an Android app its icon.
    (void)path;
}

EXPORT void actionUIAppRun(void) {
    // Nothing to do: ActionUIGuestActivity runs the app, and the guest's start function returns to it.
}

EXPORT void actionUIAppTerminate(void) {
    notOnAndroid("actionUIAppTerminate");
}

EXPORT void actionUIAppLoadMenuBar(const char *jsonString) {
    (void)jsonString;
    notOnAndroid("actionUIAppLoadMenuBar");
}

static void presentWindow(const char *what, const char *source, const char *json, const char *windowUUID, const char *title) {
    if (!required(what, windowUUID, "windowUUID")) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "%s: windowUUID must not be NULL", what);
        return;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return;
    }
    jstring window = newString(env, windowUUID);
    jstring jsource = newString(env, source);
    jstring jjson = newString(env, json);
    jstring jtitle = newString(env, title);
    callBool(env, what, m.presentWindow, window, jsource, jjson, jtitle);
    deleteLocal(env, window);
    deleteLocal(env, jsource);
    deleteLocal(env, jjson);
    deleteLocal(env, jtitle);
}

EXPORT void actionUIAppLoadAndPresentWindow(const char *urlString, const char *windowUUID, const char *title) {
    if (urlString == NULL) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "actionUIAppLoadAndPresentWindow: urlString must not be NULL");
        return;
    }
    // A bare name is an asset; a path, a file URL or an http(s) address is loaded as ActionUI.RenderSource does.
    presentWindow("actionUIAppLoadAndPresentWindow", urlString, NULL, windowUUID, title);
}

EXPORT void actionUIAppLoadAndPresentWindowFromJSON(const char *jsonString, const char *windowUUID, const char *title) {
    if (jsonString == NULL) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "actionUIAppLoadAndPresentWindowFromJSON: jsonString must not be NULL");
        return;
    }
    presentWindow("actionUIAppLoadAndPresentWindowFromJSON", NULL, jsonString, windowUUID, title);
}

EXPORT void actionUIAppCloseWindow(const char *windowUUID) {
    windowOnly("actionUIAppCloseWindow", m.closeWindow, windowUUID);
}

EXPORT void actionUIAppSetResourceFolder(const char *path) {
    const char *what = "actionUIAppSetResourceFolder";
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return;
    }
    jstring folder = newString(env, path);
    callBool(env, what, m.setResourceFolder, folder);
    deleteLocal(env, folder);
}

// MARK: - The app: preferences and folders

EXPORT char *actionUIAppGetPreference(const char *key) {
    const char *what = "actionUIAppGetPreference";
    if (key == NULL || key[0] == '\0') {
        return NULL;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return NULL;
    }
    jstring jkey = newString(env, key);
    char *value = callString(env, what, m.getPreference, jkey);
    deleteLocal(env, jkey);
    return value;
}

EXPORT bool actionUIAppSetPreference(const char *key, const char *value) {
    const char *what = "actionUIAppSetPreference";
    if (key == NULL || key[0] == '\0') {
        return false;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return false;
    }
    jstring jkey = newString(env, key);
    jstring jvalue = newString(env, value);
    bool set = callBool(env, what, m.setPreference, jkey, jvalue);
    deleteLocal(env, jkey);
    deleteLocal(env, jvalue);
    return set;
}

EXPORT char *actionUIAppGetResourceFolder(void) {
    JNIEnv *env = callEnv("actionUIAppGetResourceFolder");
    return env == NULL ? NULL : callString(env, "actionUIAppGetResourceFolder", m.resourceFolder);
}

EXPORT char *actionUIAppGetDataFolder(void) {
    JNIEnv *env = callEnv("actionUIAppGetDataFolder");
    return env == NULL ? NULL : callString(env, "actionUIAppGetDataFolder", m.dataFolder);
}

/// A resource file's bytes through the bridge (the resource folder, then the app's assets), copied with a NUL
/// after them, so actionUIFreeString frees them.
EXPORT char *actionUIAppReadResource(const char *name, ptrdiff_t *outLength) {
    const char *what = "actionUIAppReadResource";
    if (outLength != NULL) {
        *outLength = 0;
    }
    if (!required(what, name, "name")) {
        return NULL;
    }
    JNIEnv *env = callEnv(what);
    if (env == NULL) {
        return NULL;
    }
    jstring jname = newString(env, name);
    jbyteArray bytes = (jbyteArray)(*env)->CallStaticObjectMethod(env, bridge, m.readResource, jname);
    deleteLocal(env, jname);
    if (takeException(env, what)) {
        return NULL;
    }
    collectError(env);
    if (bytes == NULL) {
        return NULL;
    }
    jsize length = (*env)->GetArrayLength(env, bytes);
    char *copy = malloc((size_t)length + 1);
    if (copy == NULL) {
        deleteLocal(env, bytes);
        setError("%s: no memory for the %d bytes of %s", what, (int)length, name);
        return NULL;
    }
    (*env)->GetByteArrayRegion(env, bytes, 0, length, (jbyte *)copy);
    deleteLocal(env, bytes);
    copy[length] = 0;
    if (outLength != NULL) {
        *outLength = (ptrdiff_t)length;
    }
    return copy;
}

// MARK: - The app: not on Android (panels, the remote server)

EXPORT char *actionUIAppRunAlert(const char *configJSON) {
    (void)configJSON;
    notOnAndroid("actionUIAppRunAlert (use actionUIPresentAlert)");
    return NULL;
}

EXPORT char *actionUIAppRunOpenPanel(const char *configJSON) {
    (void)configJSON;
    notOnAndroid("actionUIAppRunOpenPanel");
    return NULL;
}

EXPORT char *actionUIAppRunSavePanel(const char *configJSON) {
    (void)configJSON;
    notOnAndroid("actionUIAppRunSavePanel");
    return NULL;
}

EXPORT bool actionUIAppStartRemoteServer(const char *socketPath) {
    (void)socketPath;
    notOnAndroid("actionUIAppStartRemoteServer");
    return false;
}

EXPORT void actionUIAppStopRemoteServer(void) {
}

EXPORT const char *actionUIAppRemoteServerToken(void) {
    return NULL;
}

EXPORT bool actionUIAppRemoteCopyServerToken(char *outToken, ptrdiff_t outTokenSize) {
    (void)outToken; (void)outTokenSize;
    return false;
}

EXPORT const char *actionUIAppRemoteServerEndpoint(void) {
    return NULL;
}

EXPORT bool actionUIAppRemoteEnablePerformAction(void) {
    return false;
}

EXPORT bool actionUIAppRemoteUnexportToken(void) {
    return false;
}

EXPORT bool actionUIAppRemoteMintToken(const char *label, char *outToken, ptrdiff_t outTokenSize) {
    (void)label; (void)outToken; (void)outTokenSize;
    return false;
}

EXPORT void actionUIAppRemoteRevokeTokensWithLabel(const char *label) {
    (void)label;
}

// MARK: - Starting the guest

JNIEXPORT jboolean JNICALL Java_com_abracode_actionui_guest_ActionUIGuestNative_nativeStartGuest(JNIEnv *env, jclass type, jstring library, jstring symbol) {
    (void)type;
    char *name = copyString(env, library);
    char *start = copyString(env, symbol);
    if (name == NULL || start == NULL) {
        free(name);
        free(start);
        return JNI_FALSE;
    }
    char file[512];
    snprintf(file, sizeof(file), "lib%s.so", name);
    // System.loadLibrary loaded it already; RTLD_NOLOAD finds that copy instead of loading another.
    void *handle = dlopen(file, RTLD_NOW | RTLD_NOLOAD);
    void (*function)(void) = NULL;
    if (handle != NULL) {
        function = (void (*)(void))dlsym(handle, start);
    }
    if (function == NULL) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "ActionUIGuestActivity: no function %s in %s (%s)",
                            start, file, handle == NULL ? "the library is not loaded" : "not exported");
    } else {
        function();
    }
    if (handle != NULL) {
        dlclose(handle);
    }
    free(name);
    free(start);
    return function != NULL ? JNI_TRUE : JNI_FALSE;
}
