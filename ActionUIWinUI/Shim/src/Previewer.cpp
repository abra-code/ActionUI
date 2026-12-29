// Shim/src/Previewer.cpp
// A window with the preview of a file by a preview handler: what a program installed for File Explorer's preview pane (Office
// for its documents, Windows for fonts and RTF). The handler is a COM object in a process of its own, prevhost.exe or the
// handler's own, never in this one, and it draws in the window that it is given.
//
// A handler can take long to start, and can hang. So the window has a thread of its own, which makes no call to the handler,
// and every such call is made by a second thread, the worker. The window can be closed at any time: a call that is still
// running then is canceled. While the handler does not react, the hidden window and its threads wait for it alone.
// Our window is no child of the app's, as Windows ties the keyboard and mouse input of a window and its parent together: a
// hanging handler would take the app's with it.

#include "ShimInternal.h"

#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "shlwapi.lib")
#pragma comment(lib, "urlmon.lib")

#include <algorithm>
#include <condition_variable>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include <dwmapi.h>
#include <propsys.h>  // IInitializeWithStream, IInitializeWithFile
#include <shellapi.h>
#include <shlobj_core.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <urlmon.h>

namespace actionui_winui {

namespace {

// URLACTION_SHELL_PREVIEW, which not every SDK names: whether a file of a zone may be previewed.
constexpr DWORD previewAction = 0x0000180F;

// To the window: the worker showed the preview; it could not (wParam: the HRESULT); it let go of the handler.
constexpr UINT previewedMessage = WM_APP + 1;
constexpr UINT failedMessage = WM_APP + 2;
constexpr UINT releasedMessage = WM_APP + 3;

// The window stays hidden this long, unless the preview comes sooner: a preview that fails at once shows no window.
constexpr UINT_PTR showTimer = 1;
constexpr UINT showDelay = 500;
// The preview has this long to come. The window works meanwhile, so the limit is a long one: Office can need many seconds for
// its first start.
constexpr UINT_PTR loadTimer = 2;
constexpr UINT loadLimit = 30000;
// While the window closes: how often it looks, and how long the handler has to let go of the file. After hangLimit the handler
// is one that hangs, and the window looks less often.
constexpr UINT_PTR closeTimer = 3;
constexpr UINT closeInterval = 100;
constexpr UINT hangInterval = 1000;
constexpr ULONGLONG unloadLimit = 5000;
constexpr ULONGLONG hangLimit = 10000;
// Word refuses a file while it still closes the one before.
constexpr ULONGLONG busyLimit = 3000;

constexpr wchar_t windowClassName[] = L"ActionUIPreview";

struct Preview : std::enable_shared_from_this<Preview> {
    // Set before the threads start.
    std::wstring path;
    std::wstring name;
    CLSID handlerID{};
    HMONITOR monitor = nullptr;
    COLORREF background = RGB(255, 255, 255);
    COLORREF textColor = RGB(0, 0, 0);
    bool dark = false;
    dispatching::DispatcherQueue queue{nullptr};
    ActionUIWinUIPreviewCompletion completion = nullptr;
    void *context = nullptr;
    ActionUIWinUICallback destroyContext = nullptr;

    // The UI thread's: a later preview took this one's place, or reported already.
    bool isRetired = false;

    // The window's thread's.
    bool isShown = false;
    bool isPreviewed = false;
    bool isClosing = false;
    ULONGLONG closingSince = 0;

    // Both threads' and the UI thread's, with the lock.
    std::mutex lock;
    std::condition_variable changed;
    HWND window = nullptr;
    DWORD worker = 0;
    RECT area{};
    bool areaChanged = false;
    bool wantsFocus = false;
    bool stops = false;
    // The worker's step, for the log.
    const char *step = "starting";
    // The worker lets go of the handler; it did.
    bool isUnloading = false;
    bool isReleased = false;

    Preview() = default;
    Preview(Preview const &) = delete;
    Preview &operator=(Preview const &) = delete;
    ~Preview() {
        if (destroyContext != nullptr) {
            callOnUIThread(queue, destroyContext, context);
        }
    }
};

// Posts to the preview's window, unless it is gone: its handle could be another window's by then.
void post(Preview &preview, UINT message, WPARAM wParam) {
    std::lock_guard<std::mutex> guard(preview.lock);
    if (preview.window != nullptr) {
        PostMessageW(preview.window, message, wParam, 0);
    }
}

// The handlers that did not react: not used again until they do, so that such windows and threads do not pile up.
// Never freed, as threads can outlive the process's static objects.
struct HangingHandlers {
    std::mutex lock;
    std::vector<CLSID> identifiers;
};
HangingHandlers &hangingHandlers() {
    static HangingHandlers &handlers = *new HangingHandlers;
    return handlers;
}

bool isHanging(CLSID const &identifier) {
    HangingHandlers &hanging = hangingHandlers();
    std::lock_guard<std::mutex> guard(hanging.lock);
    return std::any_of(hanging.identifiers.begin(), hanging.identifiers.end(),
                       [&](CLSID const &each) { return IsEqualCLSID(each, identifier) != FALSE; });
}

// The preview on screen or on its way. UI thread.
std::weak_ptr<Preview> &currentPreview() {
    static std::weak_ptr<Preview> &preview = *new std::weak_ptr<Preview>;
    return preview;
}

// The preview handler registered for files of `type`, an extension with its dot.
std::optional<CLSID> handlerFor(const wchar_t *type) {
    wchar_t text[64] = L"";
    DWORD length = ARRAYSIZE(text);
    HRESULT found = AssocQueryStringW(ASSOCF_NOTRUNCATE | ASSOCF_INIT_IGNOREUNKNOWN, ASSOCSTR_SHELLEXTENSION, type,
                                      L"{8895b1c6-b41f-4c1c-a562-0d564250836f}", text, &length);
    CLSID identifier{};
    if (found != S_OK || FAILED(CLSIDFromString(text, &identifier))) {
        return std::nullopt;
    }
    return identifier;
}

// Pages, saved ones too, get the network from their handlers, which the QuickLook element does not give them.
bool isWebPage(const wchar_t *type, CLSID const &handler) {
    for (const wchar_t *each : {L".htm", L".html", L".mht", L".mhtml", L".shtml", L".svg", L".svgz", L".url", L".webarchive",
                                L".website", L".xht", L".xhtml"}) {
        if (_wcsicmp(type, each) == 0) {
            return true;
        }
    }
    // The type of another name that has a browser's handler.
    for (const wchar_t *each : {L".html", L".mhtml"}) {
        std::optional<CLSID> browser = handlerFor(each);
        if (browser && IsEqualCLSID(*browser, handler)) {
            return true;
        }
    }
    return false;
}

// The full path that Windows opens for `path`.
std::wstring fullPath(const char *path) {
    winrt::hstring text = toHString(path);
    if (text.empty()) {
        return {};
    }
    std::vector<wchar_t> buffer(32768);
    DWORD length = GetFullPathNameW(text.c_str(), static_cast<DWORD>(buffer.size()), buffer.data(), nullptr);
    return length == 0 || length >= buffer.size() ? std::wstring() : std::wstring(buffer.data(), length);
}

// The handler for the file at `path`, unless it is a program or a page.
std::optional<CLSID> handlerForFile(std::wstring const &path) {
    const wchar_t *type = PathFindExtensionW(path.c_str());
    if (*type == L'\0' || actionUIWinUIFileIsProgram(winrt::to_string(path).c_str())) {
        return std::nullopt;
    }
    std::optional<CLSID> handler = handlerFor(type);
    if (handler && isWebPage(type, *handler)) {
        return std::nullopt;
    }
    return handler;
}

// Whether Windows allows a preview of the file, as File Explorer asks: not of one from the internet, unless the user has
// allowed it. A preview can name a picture on a server, which then learns who the user is (their sign-in hash).
// On a thread with COM.
bool isAllowed(std::wstring const &path) {
    winrt::com_ptr<IInternetSecurityManager> manager;
    if (FAILED(CoInternetCreateSecurityManager(nullptr, manager.put(), 0))) {
        return false;
    }
    DWORD policy = URLPOLICY_DISALLOW;
    // By the mark that Windows gives a downloaded file.
    HRESULT asked = manager->ProcessUrlAction(path.c_str(), previewAction, reinterpret_cast<BYTE *>(&policy), sizeof(policy),
                                              nullptr, 0, PUAF_NOUI | PUAF_ISFILE | PUAF_REQUIRESAVEDFILECHECK, 0);
    return SUCCEEDED(asked) && GetUrlPolicyPermissions(policy) == URLPOLICY_ALLOW;
}

// What the handler asks its host: which keys it leaves to it. Those of a preview that close the window work in it too.
// A handler that hangs can call it long after the window is gone.
struct Frame : winrt::implements<Frame, IPreviewHandlerFrame> {
    explicit Frame(std::weak_ptr<Preview> preview) : preview(std::move(preview)) {}

    HRESULT __stdcall GetWindowContext(PREVIEWHANDLERFRAMEINFO *information) noexcept override {
        if (information == nullptr) {
            return E_POINTER;
        }
        *information = {};
        return S_OK;
    }

    HRESULT __stdcall TranslateAccelerator(MSG *message) noexcept override {
        if (message == nullptr) {
            return E_POINTER;
        }
        if (message->message != WM_KEYDOWN || message->wParam != VK_ESCAPE) {
            return S_FALSE;
        }
        if (std::shared_ptr<Preview> shown = preview.lock()) {
            post(*shown, WM_CLOSE, 0);
        }
        return S_OK;
    }

    std::weak_ptr<Preview> preview;
};

// Makes `call` again while the handler is busy.
template <typename Call>
HRESULT whileBusy(Preview &preview, Call &&call) {
    ULONGLONG end = GetTickCount64() + busyLimit;
    while (true) {
        {
            std::lock_guard<std::mutex> guard(preview.lock);
            if (preview.stops) {
                return E_ABORT;
            }
        }
        HRESULT result = call();
        if ((result != RPC_E_SERVERCALL_RETRYLATER && result != RPC_E_CALL_REJECTED) || GetTickCount64() >= end) {
            return result;
        }
        std::unique_lock<std::mutex> guard(preview.lock);
        preview.changed.wait_for(guard, std::chrono::milliseconds(100), [&]() { return preview.stops; });
    }
}

void setStep(Preview &preview, const char *step) {
    std::lock_guard<std::mutex> guard(preview.lock);
    preview.step = step;
}

// Gives the file to the handler in the way that it takes. A stream is the usual one: this process opens the file then.
HRESULT giveFile(Preview &preview, winrt::com_ptr<IPreviewHandler> const &handler) {
    HRESULT result = E_NOINTERFACE;
    if (auto withStream = handler.try_as<IInitializeWithStream>()) {
        setStep(preview, "taking the file as a stream");
        winrt::com_ptr<IStream> stream;
        result = SHCreateStreamOnFileEx(preview.path.c_str(), STGM_READ | STGM_SHARE_DENY_NONE, 0, FALSE, nullptr, stream.put());
        if (FAILED(result)) {
            return result;
        }
        result = whileBusy(preview, [&]() { return withStream->Initialize(stream.get(), STGM_READ); });
        if (result != E_NOTIMPL) {
            return result;
        }
    }
    if (auto withItem = handler.try_as<IInitializeWithItem>()) {
        setStep(preview, "taking the file as an item");
        winrt::com_ptr<IShellItem> item;
        result = SHCreateItemFromParsingName(preview.path.c_str(), nullptr, IID_PPV_ARGS(item.put()));
        if (FAILED(result)) {
            return result;
        }
        result = whileBusy(preview, [&]() { return withItem->Initialize(item.get(), STGM_READ); });
        if (result != E_NOTIMPL) {
            return result;
        }
    }
    if (auto withFile = handler.try_as<IInitializeWithFile>()) {
        setStep(preview, "taking the file by its path");
        result = whileBusy(preview, [&]() { return withFile->Initialize(preview.path.c_str(), STGM_READ); });
    }
    return result;
}

// The handler lets go of the file and of the window, and is released.
void unload(Preview &preview, winrt::com_ptr<IPreviewHandler> &handler) {
    if (handler == nullptr) {
        return;
    }
    {
        std::lock_guard<std::mutex> guard(preview.lock);
        preview.isUnloading = true;
    }
    if (auto withSite = handler.try_as<IObjectWithSite>()) {
        withSite->SetSite(nullptr);
    }
    handler->Unload();
    handler = nullptr;
    std::lock_guard<std::mutex> guard(preview.lock);
    preview.isUnloading = false;
}

HRESULT load(Preview &preview, HWND window, winrt::com_ptr<IPreviewHandler> &handler) {
    setStep(preview, "starting");
    HRESULT result = whileBusy(preview, [&]() {
        handler = nullptr;
        // Never in this process, even when that is the only way that the handler is registered.
        return CoCreateInstance(preview.handlerID, nullptr, CLSCTX_LOCAL_SERVER, IID_PPV_ARGS(handler.put()));
    });
    if (FAILED(result)) {
        return result;
    }
    if (auto withSite = handler.try_as<IObjectWithSite>()) {
        withSite->SetSite(winrt::make<Frame>(preview.weak_from_this()).get());
    }
    result = giveFile(preview, handler);
    if (FAILED(result)) {
        return result;
    }
    if (auto visuals = handler.try_as<IPreviewHandlerVisuals>()) {
        // Wishes, which a handler may not know.
        visuals->SetBackgroundColor(preview.background);
        visuals->SetTextColor(preview.textColor);
    }
    RECT area{};
    {
        std::lock_guard<std::mutex> guard(preview.lock);
        area = preview.area;
        // The window can have another size by the time that the handler has it.
        preview.areaChanged = true;
        preview.step = "taking the window";
    }
    result = whileBusy(preview, [&]() { return handler->SetWindow(window, &area); });
    if (FAILED(result)) {
        return result;
    }
    setStep(preview, "drawing");
    return whileBusy(preview, [&]() { return handler->DoPreview(); });
}

// The handler's process ended: another preview in it can do that.
bool isServerGone(HRESULT result) {
    return result == RPC_E_DISCONNECTED || result == RPC_E_SERVER_DIED || result == RPC_E_SERVER_DIED_DNE
        || result == HRESULT_FROM_WIN32(RPC_S_SERVER_UNAVAILABLE) || result == HRESULT_FROM_WIN32(RPC_S_CALL_FAILED)
        || result == HRESULT_FROM_WIN32(RPC_S_CALL_FAILED_DNE);
}

// The worker: every call to the handler, from its start to its release.
void runWorker(std::shared_ptr<Preview> preview, HWND window) noexcept {
    // The handler is in another process, so its calls need no window here, and the stream that it reads is served by COM's
    // own threads.
    HRESULT ready = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    {
        std::lock_guard<std::mutex> guard(preview->lock);
        preview->worker = GetCurrentThreadId();
    }
    try {
        winrt::check_hresult(ready);
        // Without it the window can still be closed, and this thread waits for the handler alone.
        CoEnableCallCancellation(nullptr);
        winrt::com_ptr<IPreviewHandler> handler;
        HRESULT result = load(*preview, window, handler);
        if (isServerGone(result)) {
            handler = nullptr;
            result = load(*preview, window, handler);
        }
        post(*preview, SUCCEEDED(result) ? previewedMessage : failedMessage, static_cast<WPARAM>(result));
        while (SUCCEEDED(result)) {
            RECT area{};
            bool areaChanged = false;
            bool wantsFocus = false;
            {
                std::unique_lock<std::mutex> guard(preview->lock);
                preview->changed.wait(guard, [&]() { return preview->stops || preview->areaChanged || preview->wantsFocus; });
                if (preview->stops) {
                    break;
                }
                area = preview->area;
                areaChanged = std::exchange(preview->areaChanged, false);
                wantsFocus = std::exchange(preview->wantsFocus, false);
            }
            // A handler that is busy or gone leaves its last picture.
            if (areaChanged) {
                handler->SetRect(&area);
            }
            if (wantsFocus) {
                handler->SetFocus();
            }
        }
        unload(*preview, handler);
    } catch (winrt::hresult_error const &error) {
        post(*preview, failedMessage, static_cast<WPARAM>(static_cast<HRESULT>(error.code())));
    } catch (...) {
        post(*preview, failedMessage, static_cast<WPARAM>(E_FAIL));
    }
    if (SUCCEEDED(ready)) {
        CoUninitialize();
    }
    {
        std::lock_guard<std::mutex> guard(preview->lock);
        preview->isReleased = true;
    }
    post(*preview, releasedMessage, 0);
}

// Tells the caller how it went, on the UI thread.
void report(std::shared_ptr<Preview> const &preview, ActionUIWinUIPreviewOutcome outcome, std::string detail) noexcept {
    try {
        preview->queue.TryEnqueue([preview, outcome, detail = std::move(detail)]() {
            if (!std::exchange(preview->isRetired, true)) {
                preview->completion(preview->context, outcome, detail.c_str());
            }
        });
    } catch (...) {
        // The app ends.
    }
}

std::string describe(HRESULT result) {
    char text[16] = "";
    snprintf(text, sizeof(text), "0x%08X", static_cast<unsigned>(result));
    return text;
}

// The window's thread.
class PreviewWindow {
public:
    static void run(std::shared_ptr<Preview> preview) noexcept {
        // COM is for the check of the file and for canceling a call.
        HRESULT ready = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        try {
            winrt::check_hresult(ready);
            if (isAllowed(preview->path)) {
                PreviewWindow(preview).runLoop();
            } else {
                report(preview, ActionUIWinUIPreviewBlocked, "Windows allows no preview of the file");
            }
        } catch (winrt::hresult_error const &error) {
            report(preview, ActionUIWinUIPreviewFailed, "the window: " + describe(error.code()));
        } catch (...) {
            report(preview, ActionUIWinUIPreviewFailed, "the window");
        }
        if (SUCCEEDED(ready)) {
            CoUninitialize();
        }
    }

private:
    explicit PreviewWindow(std::shared_ptr<Preview> preview) : preview(std::move(preview)) {}
    PreviewWindow(PreviewWindow const &) = delete;
    PreviewWindow &operator=(PreviewWindow const &) = delete;

    ~PreviewWindow() {
        for (HICON icon : icons) {
            if (icon != nullptr) {
                DestroyIcon(icon);
            }
        }
        if (brush != nullptr) {
            DeleteObject(brush);
        }
    }

    static HINSTANCE module() {
        HMODULE module = nullptr;
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&procedure), &module);
        return module;
    }

    static bool registerClass() {
        static const bool registered = []() {
            WNDCLASSEXW kind{};
            kind.cbSize = sizeof(kind);
            kind.lpfnWndProc = procedure;
            kind.hInstance = module();
            kind.hCursor = LoadCursorW(nullptr, MAKEINTRESOURCEW(32512));  // IDC_ARROW
            kind.lpszClassName = windowClassName;
            return RegisterClassExW(&kind) != 0 || GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
        }();
        return registered;
    }

    void runLoop() {
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        brush = CreateSolidBrush(preview->background);
        MONITORINFO monitor{};
        monitor.cbSize = sizeof(monitor);
        if (!registerClass() || !GetMonitorInfoW(preview->monitor, &monitor)) {
            winrt::throw_last_error();
        }
        // On the monitor first, whose scale gives the size.
        RECT const work = monitor.rcWork;
        std::wstring title = preview->name + L" - Preview";
        window = CreateWindowExW(0, windowClassName, title.c_str(), WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, work.left, work.top, 100, 100,
                                 nullptr, nullptr, module(), this);
        if (window == nullptr) {
            winrt::throw_last_error();
        }
        int scale = static_cast<int>(GetDpiForWindow(window));
        LONG width = std::min<LONG>(MulDiv(900, scale, USER_DEFAULT_SCREEN_DPI), (work.right - work.left) * 9 / 10);
        LONG height = std::min<LONG>(MulDiv(700, scale, USER_DEFAULT_SCREEN_DPI), (work.bottom - work.top) * 9 / 10);
        SetWindowPos(window, nullptr, work.left + (work.right - work.left - width) / 2, work.top + (work.bottom - work.top - height) / 2,
                     width, height, SWP_NOZORDER | SWP_NOACTIVATE);
        BOOL dark = preview->dark ? TRUE : FALSE;
        DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
        setIcons();
        bool stops = false;
        {
            std::lock_guard<std::mutex> guard(preview->lock);
            preview->window = window;
            stops = preview->stops;
        }
        if (stops) {
            // A later preview came first.
            DestroyWindow(window);
        } else {
            SetTimer(window, showTimer, showDelay, nullptr);
            SetTimer(window, loadTimer, loadLimit, nullptr);
            try {
                std::thread(runWorker, preview, window).detach();
            } catch (...) {
                DestroyWindow(window);
                throw;
            }
        }
        MSG message{};
        while (GetMessageW(&message, nullptr, 0, 0) > 0) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }

    std::string step() {
        std::lock_guard<std::mutex> guard(preview->lock);
        return preview->step;
    }

    // Those of the file's type, by its name.
    void setIcons() {
        UINT flags[] = {SHGFI_SMALLICON, SHGFI_LARGEICON};
        WPARAM kinds[] = {ICON_SMALL, ICON_BIG};
        for (int index = 0; index < 2; index++) {
            SHFILEINFOW information{};
            if (SHGetFileInfoW(preview->name.c_str(), FILE_ATTRIBUTE_NORMAL, &information, sizeof(information),
                               SHGFI_ICON | SHGFI_USEFILEATTRIBUTES | flags[index]) != 0) {
                icons[index] = information.hIcon;
                SendMessageW(window, WM_SETICON, kinds[index], reinterpret_cast<LPARAM>(information.hIcon));
            }
        }
    }

    void show() {
        KillTimer(window, showTimer);
        if (!preview->isShown && !preview->isClosing) {
            preview->isShown = true;
            ShowWindow(window, SW_SHOWNORMAL);
            SetForegroundWindow(window);
        }
    }

    // The window goes at once for the user, and in fact when the handler has let go of it.
    void close() {
        if (preview->isClosing) {
            return;
        }
        preview->isClosing = true;
        preview->closingSince = GetTickCount64();
        KillTimer(window, showTimer);
        KillTimer(window, loadTimer);
        ShowWindow(window, SW_HIDE);
        {
            std::lock_guard<std::mutex> guard(preview->lock);
            preview->stops = true;
        }
        preview->changed.notify_all();
        SetTimer(window, closeTimer, closeInterval, nullptr);
        continueClosing();
    }

    // The window is there until the handler has let go of it, hidden, however long that takes.
    void continueClosing() {
        ULONGLONG waited = GetTickCount64() - preview->closingSince;
        bool isReleased = false;
        {
            std::lock_guard<std::mutex> guard(preview->lock);
            isReleased = preview->isReleased;
            // Letting go of the file has its time. Nothing else is worth waiting for now.
            bool cancels = !preview->isUnloading || waited >= unloadLimit;
            if (!isReleased && cancels && preview->worker != 0) {
                // With the lock, as the worker's thread does not end before isReleased: its identifier is no other thread's.
                // It fails when the worker is in no call.
                CoCancelCall(preview->worker, 0);
            }
        }
        // A canceled call leaves the handler's own window in ours. To destroy ours would wait for the handler's process then.
        HWND child = GetWindow(window, GW_CHILD);
        DWORD_PTR ignored = 0;
        if (isReleased && (child == nullptr || SendMessageTimeoutW(child, WM_NULL, 0, 0, SMTO_BLOCK, closeInterval, &ignored) != 0)) {
            setHanging(false);
            DestroyWindow(window);
        } else if (waited >= hangLimit) {
            setHanging(true);
            SetTimer(window, closeTimer, hangInterval, nullptr);
        }
    }

    void setHanging(bool hangs) {
        if (hangs == isHangingHandler) {
            return;
        }
        HangingHandlers &hanging = hangingHandlers();
        std::lock_guard<std::mutex> guard(hanging.lock);
        if (hangs) {
            hanging.identifiers.push_back(preview->handlerID);
        } else {
            hanging.identifiers.erase(std::find_if(hanging.identifiers.begin(), hanging.identifiers.end(), [&](CLSID const &each) {
                return IsEqualCLSID(each, preview->handlerID) != FALSE;
            }));
        }
        isHangingHandler = hangs;
    }

    void resized() {
        {
            std::lock_guard<std::mutex> guard(preview->lock);
            GetClientRect(window, &preview->area);
            preview->areaChanged = true;
        }
        preview->changed.notify_all();
        if (!preview->isPreviewed) {
            InvalidateRect(window, nullptr, TRUE);
        }
    }

    void paint() {
        PAINTSTRUCT painting{};
        HDC context = BeginPaint(window, &painting);
        if (!preview->isPreviewed) {
            RECT area{};
            GetClientRect(window, &area);
            NONCLIENTMETRICSW metrics{};
            metrics.cbSize = sizeof(metrics);
            HFONT font = nullptr;
            if (SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(metrics), &metrics, 0, GetDpiForWindow(window))) {
                font = CreateFontIndirectW(&metrics.lfMessageFont);
            }
            HGDIOBJ before = font == nullptr ? nullptr : SelectObject(context, font);
            SetBkMode(context, TRANSPARENT);
            SetTextColor(context, preview->textColor);
            DrawTextW(context, L"Loading...", -1, &area, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
            if (font != nullptr) {
                SelectObject(context, before);
                DeleteObject(font);
            }
        }
        EndPaint(window, &painting);
    }

    static LRESULT CALLBACK procedure(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
        if (message == WM_NCCREATE) {
            auto *created = reinterpret_cast<CREATESTRUCTW *>(lParam);
            SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(created->lpCreateParams));
            static_cast<PreviewWindow *>(created->lpCreateParams)->window = window;
        }
        auto *self = reinterpret_cast<PreviewWindow *>(GetWindowLongPtrW(window, GWLP_USERDATA));
        if (self != nullptr) {
            // No exception may pass through Windows' code.
            try {
                return self->handle(message, wParam, lParam);
            } catch (...) {
            }
        }
        return DefWindowProcW(window, message, wParam, lParam);
    }

    LRESULT handle(UINT message, WPARAM wParam, LPARAM lParam) {
        switch (message) {
        case previewedMessage:
            if (!preview->isClosing) {
                preview->isPreviewed = true;
                KillTimer(window, loadTimer);
                InvalidateRect(window, nullptr, TRUE);
                show();
                report(preview, ActionUIWinUIPreviewShown, "");
            }
            return 0;
        case failedMessage:
            if (!preview->isClosing) {
                report(preview, ActionUIWinUIPreviewFailed, "the preview handler failed in " + step() + ": " + describe(static_cast<HRESULT>(wParam)));
                close();
            }
            return 0;
        case releasedMessage:
            if (preview->isClosing) {
                continueClosing();
            }
            return 0;
        case WM_TIMER:
            if (wParam == showTimer) {
                show();
            } else if (wParam == loadTimer) {
                report(preview, ActionUIWinUIPreviewFailed, "the preview handler takes too long in " + step());
                close();
            } else if (wParam == closeTimer) {
                continueClosing();
            }
            return 0;
        case WM_CLOSE:
            close();
            return 0;
        case WM_KEYDOWN:
            if (wParam == VK_ESCAPE || (wParam == 'W' && GetKeyState(VK_CONTROL) < 0)) {
                close();
                return 0;
            }
            if (wParam == VK_TAB) {
                {
                    std::lock_guard<std::mutex> guard(preview->lock);
                    preview->wantsFocus = true;
                }
                preview->changed.notify_all();
                return 0;
            }
            break;
        case WM_SIZE:
            resized();
            return 0;
        case WM_DPICHANGED: {
            RECT const *wanted = reinterpret_cast<RECT const *>(lParam);
            SetWindowPos(window, nullptr, wanted->left, wanted->top, wanted->right - wanted->left, wanted->bottom - wanted->top,
                         SWP_NOZORDER | SWP_NOACTIVATE);
            return 0;
        }
        case WM_ERASEBKGND: {
            RECT area{};
            GetClientRect(window, &area);
            FillRect(reinterpret_cast<HDC>(wParam), &area, brush);
            return 1;
        }
        case WM_PAINT:
            paint();
            return 0;
        case WM_DESTROY: {
            std::lock_guard<std::mutex> guard(preview->lock);
            preview->window = nullptr;
            PostQuitMessage(0);
            return 0;
        }
        default:
            break;
        }
        return DefWindowProcW(window, message, wParam, lParam);
    }

    std::shared_ptr<Preview> preview;
    HWND window = nullptr;
    HBRUSH brush = nullptr;
    HICON icons[2] = {};
    // Whether this preview has its handler in the hanging ones.
    bool isHangingHandler = false;
};

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

bool actionUIWinUIPreviewerShows(const char *path) {
    bool shows = false;
    guarded("previewer shows", [&]() {
        shows = handlerForFile(fullPath(path)).has_value();
        return true;
    });
    return shows;
}

bool actionUIWinUIPreviewerShow(const char *path, bool dark, ActionUIWinUIPreviewCompletion completion, void *context,
                                ActionUIWinUICallback destroyContext) {
    std::shared_ptr<Preview> preview;
    bool started = guarded("previewer show", [&]() {
        if (completion == nullptr) {
            return fail("previewer show", "the completion is NULL");
        }
        dispatching::DispatcherQueue queue = currentQueue();
        preview = std::make_shared<Preview>();
        preview->queue = queue;
        preview->completion = completion;
        preview->context = context;
        preview->destroyContext = destroyContext;
        preview->path = fullPath(path);
        std::optional<CLSID> handler = handlerForFile(preview->path);
        if (!handler) {
            return fail("previewer show", "Windows has no preview for the file");
        }
        preview->handlerID = *handler;
        if (isHanging(*handler)) {
            return fail("previewer show", "the preview handler still hangs in an earlier preview");
        }
        preview->name = PathFindFileNameW(preview->path.c_str());
        // Where the user clicked.
        preview->monitor = MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY);
        HIGHCONTRASTW contrast{};
        contrast.cbSize = sizeof(contrast);
        if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) && (contrast.dwFlags & HCF_HIGHCONTRASTON) != 0) {
            preview->background = GetSysColor(COLOR_WINDOW);
            preview->textColor = GetSysColor(COLOR_WINDOWTEXT);
        } else if (dark) {
            preview->dark = true;
            preview->background = RGB(32, 32, 32);
            preview->textColor = RGB(255, 255, 255);
        }
        // In the place of the one before.
        if (std::shared_ptr<Preview> before = currentPreview().lock()) {
            before->isRetired = true;
            std::lock_guard<std::mutex> guard(before->lock);
            if (before->window != nullptr) {
                PostMessageW(before->window, WM_CLOSE, 0, 0);
            } else {
                before->stops = true;
            }
        }
        std::thread(PreviewWindow::run, preview).detach();
        currentPreview() = preview;
        return true;
    });
    if (preview == nullptr && destroyContext != nullptr) {
        destroyContext(context);
    }
    return started;
}

} // extern "C"
