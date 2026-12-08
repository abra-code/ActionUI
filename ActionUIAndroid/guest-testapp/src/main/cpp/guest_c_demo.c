// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  guest_c_demo.c
//  A C guest of ActionUIGuestActivity, for the guest shell's tests (src/androidTest): the same C calls a guest
//  makes on Apple systems, Linux and Windows.
//  - guest_start registers the handlers, presents the window from the GuestDemo.json asset and sets a value
//    right after presenting it.
//  - Tap sets a text (ending in an emoji, outside the Basic Multilingual Plane) and saves a preference; Add row
//    appends a List row; Show sheet presents a sheet; the lifecycle handlers write a text.
//

#include <ActionUIC.h>
#include <ActionUIApp.h>

#include <stdio.h>
#include <stdlib.h>

#define EXPORT __attribute__((visibility("default")))

static const char *const window = "main";
static int taps = 0;
static int rows = 0;
static int activations = 0;

static void tap(const char *actionID, const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *contextJSON) {
    (void)actionID; (void)viewID; (void)viewPartID; (void)contextJSON;
    taps += 1;
    char text[64];
    // U+1F34E RED APPLE, as UTF-8.
    snprintf(text, sizeof(text), "Tapped %d (C) \xF0\x9F\x8D\x8E", taps);
    actionUISetStringValue(windowUUID, 2, 0, text);
    char count[16];
    snprintf(count, sizeof(count), "%d", taps);
    actionUIAppSetPreference("taps", count);
}

static void addRow(const char *actionID, const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *contextJSON) {
    (void)actionID; (void)viewID; (void)viewPartID; (void)contextJSON;
    rows += 1;
    char json[64];
    snprintf(json, sizeof(json), "[[\"Row %d\"]]", rows);
    actionUIAppendElementRowsJSON(windowUUID, 4, json);
}

static void showSheet(const char *actionID, const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *contextJSON) {
    (void)actionID; (void)viewID; (void)viewPartID; (void)contextJSON;
    actionUIPresentModal(windowUUID,
                         "{\"type\": \"VStack\", \"id\": 100, \"properties\": {\"padding\": 24}, \"children\": "
                         "[{\"type\": \"Text\", \"id\": 101, \"properties\": {\"text\": \"A sheet from C\"}}]}",
                         "json", ActionUIModalStyleSheet, NULL);
}

static void didFinishLaunching(void) {
    actionUISetStringValue(window, 3, 0, "Launched (C)");
}

static void didBecomeActive(void) {
    activations += 1;
    char text[48];
    snprintf(text, sizeof(text), "Active %d (C)", activations);
    actionUISetStringValue(window, 3, 0, text);
}

EXPORT void guest_start(void) {
    actionUIRegisterActionHandler("demo.tap", tap);
    actionUIRegisterActionHandler("demo.row", addRow);
    actionUIRegisterActionHandler("demo.sheet", showSheet);
    actionUIAppSetDidFinishLaunchingHandler(didFinishLaunching);
    actionUIAppSetDidBecomeActiveHandler(didBecomeActive);
    actionUIAppLoadAndPresentWindow("GuestDemo.json", window, "Guest demo");

    // Set right after presenting, as on Apple systems: the window's model exists already.
    char *saved = actionUIAppGetPreference("taps");
    char text[48];
    snprintf(text, sizeof(text), "Saved: %s", saved != NULL ? saved : "none");
    actionUISetStringValue(window, 5, 0, text);
    actionUIFreeString(saved);

    // A resource file by name, from the app's assets: this window's own JSON, and a name that is not there.
    ptrdiff_t length = 0;
    char *json = actionUIAppReadResource("GuestDemo.json", &length);
    ptrdiff_t missingLength = -1;
    char *missing = actionUIAppReadResource("Missing.json", &missingLength);
    char resource[64];
    snprintf(resource, sizeof(resource), "Resource: %td bytes, %s", json != NULL ? length : (ptrdiff_t)-1,
             missing == NULL && missingLength == 0 ? "missing refused" : "missing read");
    actionUISetStringValue(window, 6, 0, resource);
    actionUIFreeString(json);
    actionUIFreeString(missing);
}
