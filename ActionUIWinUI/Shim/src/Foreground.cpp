// Shim/src/Foreground.cpp
// Whether this process has the foreground window (actionUIWinUIApplicationIsForeground), and watches of its
// changes (actionUIWinUIForegroundWatchAdd): the application is active while the window the user works in is
// one of its own, whichever (an ActionUI window, a file dialog, a popup in a window of its own), as an Apple
// application is active while one of its windows is key. Windows reports each change of the foreground window
// (SetWinEventHook, EVENT_SYSTEM_FOREGROUND, out of context: through the hooking thread's message loop), so no
// window's messages are intercepted. UI thread only.

#include "ShimInternal.h"

#include <map>
#include <memory>
#include <vector>

namespace actionui_winui {

namespace {

struct ForegroundWatch {
    ForegroundWatch(ActionUIWinUIFlagCallback handler, void *context, ActionUIWinUICallback destroyContext,
                    dispatching::DispatcherQueue queue)
        : handler(handler), context(context), destroyContext(destroyContext), queue(std::move(queue)) {}
    ForegroundWatch(ForegroundWatch const &) = delete;
    ForegroundWatch &operator=(ForegroundWatch const &) = delete;
    ~ForegroundWatch() {
        if (destroyContext != nullptr) {
            callOnUIThread(queue, destroyContext, context);
        }
    }

    ActionUIWinUIFlagCallback handler;
    void *context;
    ActionUIWinUICallback destroyContext;
    dispatching::DispatcherQueue queue;
};

struct ForegroundState {
    std::map<uint64_t, std::shared_ptr<ForegroundWatch>> watches;
    uint64_t nextToken = 1;
    HWINEVENTHOOK hook = nullptr;
    // What the watches were last told.
    bool reported = false;
};

ForegroundState &foregroundState() {
    static ForegroundState state;
    return state;
}

bool ownsForeground() noexcept {
    HWND foreground = GetForegroundWindow();
    if (foreground == nullptr) {
        return false;
    }
    DWORD process = 0;
    GetWindowThreadProcessId(foreground, &process);
    return process == GetCurrentProcessId();
}

// Windows calls it: no exception may leave it (each is logged instead).
void CALLBACK foregroundChanged(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
    guarded("foreground changed", []() {
        ForegroundState &state = foregroundState();
        bool now = ownsForeground();
        if (now == state.reported) {
            return true;
        }
        state.reported = now;
        // A copy, kept alive while told: a handler may remove its watch, or another.
        std::vector<std::shared_ptr<ForegroundWatch>> watches;
        for (auto const &entry : state.watches) {
            watches.push_back(entry.second);
        }
        for (std::shared_ptr<ForegroundWatch> const &watch : watches) {
            watch->handler(watch->context, now);
        }
        return true;
    });
}

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

bool actionUIWinUIApplicationIsForeground(void) {
    return ownsForeground();
}

uint64_t actionUIWinUIForegroundWatchAdd(ActionUIWinUIFlagCallback handler, void *context, ActionUIWinUICallback destroyContext) {
    std::shared_ptr<ForegroundWatch> watch;
    uint64_t token = 0;
    bool added = guarded("foreground watch add", [&]() {
        if (handler == nullptr) {
            return fail("foreground watch add", "the handler is NULL");
        }
        watch = std::make_shared<ForegroundWatch>(handler, context, destroyContext, currentQueue());
        ForegroundState &state = foregroundState();
        if (state.hook == nullptr) {
            // Every process's changes (the foreground leaving for another application is one), reported on this
            // thread through its message loop.
            state.hook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr, foregroundChanged, 0, 0,
                                         WINEVENT_OUTOFCONTEXT);
            if (state.hook == nullptr) {
                return fail("foreground watch add", "Windows refused the foreground event hook");
            }
            state.reported = ownsForeground();
        }
        token = state.nextToken++;
        state.watches[token] = watch;
        return true;
    });
    if (!added && watch == nullptr && destroyContext != nullptr) {
        destroyContext(context);
    }
    return added ? token : 0;
}

void actionUIWinUIForegroundWatchRemove(uint64_t token) {
    ForegroundState &state = foregroundState();
    // Out of the map before it goes: its destroyContext may add or remove a watch.
    std::shared_ptr<ForegroundWatch> removed;
    if (auto found = state.watches.find(token); found != state.watches.end()) {
        removed = std::move(found->second);
        state.watches.erase(found);
    }
    if (state.watches.empty() && state.hook != nullptr) {
        UnhookWinEvent(state.hook);
        state.hook = nullptr;
    }
}

} // extern "C"
