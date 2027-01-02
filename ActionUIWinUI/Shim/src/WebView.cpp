// WebView.cpp - a web view (WinUI's WebView2, on the WebView2 runtime that Windows ships): its
// CoreWebView2 is made asynchronously, so what is asked of the view before then (a user agent, scripts,
// the first page) waits in order and runs once it is ready.

#include "ShimInternal.h"

#include <shcore.h>   // CreateRandomAccessStreamOverStream
#include <shlwapi.h>  // SHCreateStreamOnFileEx

#include <cstdlib>  // malloc
#include <cstring>
#include <cwctype>  // towlower
#include <deque>
#include <functional>
#include <new>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

#include <winrt/Microsoft.Web.WebView2.Core.h>
#include <winrt/Windows.Storage.Streams.h>

#pragma comment(lib, "shcore.lib")
#pragma comment(lib, "shlwapi.lib")

namespace actionui_winui {

namespace {

namespace webcore = winrt::Microsoft::Web::WebView2::Core;

// What waits for the CoreWebView2, in order.
struct WebViewStep {
    enum class Kind { userAgent, script, navigate, html, command };
    Kind kind;
    std::wstring text;
    // An html step's base address (empty: none).
    std::wstring base;
    ActionUIWinUIWebViewCommand command = ActionUIWinUIWebViewGoBack;
    // A script's: run when the document is parsed (else as it is created), in the main frame only.
    bool atDocumentEnd = false;
    bool mainFrameOnly = false;
};

// A script run when a document is parsed (its DOMContentLoaded), as the browser runs a page's own:
// no eval, so a page's security policy does not refuse it.
struct EndScript {
    winrt::hstring source;
    bool mainFrameOnly;
};

// The app's navigation decider of a web view (actionUIWinUIWebViewSetNavigationDecider); its context is
// given back on the UI thread when the decider is let go.
struct NavigationDecider {
    NavigationDecider(ActionUIWinUIWebViewNavigationDecider decide, void *context, ActionUIWinUICallback destroyContext,
                      dispatching::DispatcherQueue queue)
        : decide(decide), context(context), destroyContext(destroyContext), queue(std::move(queue)) {}
    NavigationDecider(NavigationDecider const &) = delete;
    NavigationDecider &operator=(NavigationDecider const &) = delete;
    ~NavigationDecider() {
        if (destroyContext != nullptr) {
            callOnUIThread(queue, destroyContext, context);
        }
    }
    ActionUIWinUIWebViewNavigationDecider decide;
    void *context;
    ActionUIWinUICallback destroyContext;
    dispatching::DispatcherQueue queue;
};

// The app's download handler of a web view (actionUIWinUIWebViewSetDownloadHandler), held by the web view and by each
// of its downloads; its context is given back on the UI thread when the last of them lets go.
struct DownloadHandler {
    DownloadHandler(ActionUIWinUIWebViewDownloadAsk ask, ActionUIWinUIWebViewDownloadEnded ended, void *context,
                    ActionUIWinUICallback destroyContext, dispatching::DispatcherQueue queue)
        : ask(ask), ended(ended), context(context), destroyContext(destroyContext), queue(std::move(queue)) {}
    DownloadHandler(DownloadHandler const &) = delete;
    DownloadHandler &operator=(DownloadHandler const &) = delete;
    ~DownloadHandler() {
        if (destroyContext != nullptr) {
            callOnUIThread(queue, destroyContext, context);
        }
    }
    ActionUIWinUIWebViewDownloadAsk ask;
    ActionUIWinUIWebViewDownloadEnded ended;
    void *context;
    ActionUIWinUICallback destroyContext;
    dispatching::DispatcherQueue queue;
};

// A download that has not ended: while it waits for a path it has the event's arguments and their deferral.
struct WebViewDownload {
    std::shared_ptr<DownloadHandler> handler;
    webcore::CoreWebView2DownloadStartingEventArgs args{nullptr};
    wf::Deferral deferral{nullptr};
    webcore::CoreWebView2DownloadOperation operation{nullptr};

    // Lets the browser go on with a waiting download: at the path set on the arguments, or canceled.
    void proceed(bool cancels) noexcept {
        try {
            if (args != nullptr && cancels) {
                args.Cancel(true);
            }
        } catch (...) {
        }
        try {
            if (deferral != nullptr) {
                deferral.Complete();
            }
        } catch (...) {
        }
        args = nullptr;
        deferral = nullptr;
    }
};

// A web view's own state, held by the handlers on the view and found by the view's identity.
struct WebViewData {
    ~WebViewData();
    winrt::weak_ref<muxc::WebView2> view;
    webcore::CoreWebView2 core{nullptr};
    // True once the steps that waited for the CoreWebView2 have run: later ones run at once.
    bool ready = false;
    bool draining = false;
    std::deque<WebViewStep> pending;
    std::vector<EndScript> endScripts;
    std::string failure;
    bool loading = false;
    double progress = 0;
    std::shared_ptr<EventHandler> changed;
    std::shared_ptr<NavigationDecider> decider;
    std::shared_ptr<DownloadHandler> downloads;
    std::unordered_map<uint64_t, std::shared_ptr<WebViewDownload>> downloading;
    // html shown under a base address: the address whose document request is answered with it, once,
    // and the html (UTF-8) as the answer's body.
    winrt::hstring baseDocumentURI;
    winrt::Windows::Storage::Streams::IRandomAccessStream baseDocument{nullptr};
    // Its pages are less-trusted content's (actionUIWinUIWebViewCreateWithOptions).
    bool restricted = false;
    // It shows one file, with no network (actionUIWinUIWebViewCreateForFile).
    bool offline = false;
    // The page's folder (empty: none), and the content security policy that its files get.
    std::wstring folder;
    std::wstring policy;
};

// Whether the web view's decider lets it go to `uri` for `kind`; true without a decider. Fails closed:
// false when the web view's state is gone or the question cannot be asked.
bool decides(std::weak_ptr<WebViewData> const &weak, winrt::hstring const &uri, ActionUIWinUIWebViewNavigationKind kind,
             bool isUserInitiated) noexcept {
    try {
        std::shared_ptr<WebViewData> data = weak.lock();
        if (data == nullptr) {
            return false;
        }
        // Held while it runs: a decider that replaces itself must not free its context under it.
        std::shared_ptr<NavigationDecider> decider = data->decider;
        if (decider == nullptr) {
            return true;
        }
        std::string utf8 = winrt::to_string(uri);
        return decider->decide(decider->context, utf8.c_str(), kind, isUserInitiated);
    } catch (...) {
        return false;
    }
}

// Why a download did not end with a complete file.
char const *interruption(webcore::CoreWebView2DownloadInterruptReason reason) {
    using Reason = webcore::CoreWebView2DownloadInterruptReason;
    switch (reason) {
    case Reason::FileAccessDenied:
        return "the file may not be written there";
    case Reason::FileNoSpace:
        return "the disk is full";
    case Reason::FileNameTooLong:
        return "the file's name is too long";
    case Reason::FileTooLarge:
        return "the file is too large for the disk";
    case Reason::FileMalicious:
    case Reason::FileBlockedByPolicy:
    case Reason::FileSecurityCheckFailed:
        return "Windows blocked the file";
    case Reason::FileFailed:
    case Reason::FileTransientError:
    case Reason::FileTooShort:
    case Reason::FileHashMismatch:
        return "the file could not be written";
    case Reason::NetworkFailed:
    case Reason::NetworkTimeout:
    case Reason::NetworkDisconnected:
    case Reason::NetworkServerDown:
    case Reason::NetworkInvalidRequest:
        return "the connection to the server failed";
    case Reason::ServerFailed:
    case Reason::ServerNoRange:
    case Reason::ServerBadContent:
    case Reason::ServerUnauthorized:
    case Reason::ServerCertificateProblem:
    case Reason::ServerForbidden:
    case Reason::ServerUnexpectedResponse:
    case Reason::ServerContentLengthMismatch:
    case Reason::ServerCrossOriginRedirect:
        return "the server did not send the whole file";
    case Reason::UserCanceled:
        return "the download was canceled";
    case Reason::UserShutdown:
    case Reason::DownloadProcessCrashed:
        return "the browser ended";
    default:
        return "the download was interrupted";
    }
}

// Tells the app that the download `downloadID`, which has a path, ended, when it has: once, as it is then let go.
void reportIfEnded(WebViewData &data, uint64_t downloadID) noexcept {
    try {
        auto found = data.downloading.find(downloadID);
        if (found == data.downloading.end() || found->second->deferral != nullptr) {
            return;
        }
        std::shared_ptr<WebViewDownload> download = found->second;
        webcore::CoreWebView2DownloadState state = download->operation.State();
        if (state == webcore::CoreWebView2DownloadState::InProgress) {
            return;
        }
        char const *failure = state == webcore::CoreWebView2DownloadState::Completed ? nullptr : interruption(download->operation.InterruptReason());
        data.downloading.erase(found);
        download->handler->ended(download->handler->context, downloadID, failure);
    } catch (...) {
    }
}

// Whether `args` is the browser trying a download again whose server stopped early: it does so a few times, each time as a
// download of its own, which has the reason from the start. The first one, which has the app's path and never ends by
// itself, has then failed; the app is not asked again.
bool endsEarlierDownload(WebViewData &data, webcore::CoreWebView2DownloadStartingEventArgs const &args) {
    webcore::CoreWebView2DownloadOperation operation = args.DownloadOperation();
    webcore::CoreWebView2DownloadInterruptReason reason = operation.InterruptReason();
    if (reason == webcore::CoreWebView2DownloadInterruptReason::None) {
        return false;
    }
    for (auto found = data.downloading.begin(); found != data.downloading.end(); ++found) {
        std::shared_ptr<WebViewDownload> download = found->second;
        if (download->deferral == nullptr && download->operation.InterruptReason() != webcore::CoreWebView2DownloadInterruptReason::None &&
            download->operation.Uri() == operation.Uri()) {
            args.Handled(true);
            args.Cancel(true);
            uint64_t downloadID = found->first;
            data.downloading.erase(found);
            download->handler->ended(download->handler->context, downloadID, interruption(reason));
            return true;
        }
    }
    return false;
}

// The web view goes away, and its downloads with it: the browser drops them and says nothing about it.
WebViewData::~WebViewData() {
    for (auto const &[downloadID, download] : downloading) {
        if (download->deferral != nullptr) {
            // Without an answer of ours, the browser would save it its own way.
            download->proceed(true);
            continue;
        }
        try {
            download->operation.Cancel();
        } catch (...) {
        }
        try {
            auto report = [handler = download->handler, downloadID = downloadID]() {
                handler->ended(handler->context, downloadID, "the WebView closed before the file was complete");
            };
            // In a later turn, even on the UI thread: this runs inside the release of the view, where an app's handler that
            // changes its windows or starts things would run in the middle of the code that let the view go.
            if (download->handler->queue == nullptr) {
                report();
            } else {
                download->handler->queue.TryEnqueue(report);
            }
        } catch (...) {
        }
    }
}

// Has the browser keep the parts of a file that is still coming, or waits for its path, in the browser's own data folder:
// by itself it keeps them in the user's Downloads folder. A profile setting, so not for each download.
void keepDownloadsOutOfUserFolder(webcore::CoreWebView2 const &core) noexcept {
    try {
        std::wstring folder(core.Environment().UserDataFolder());
        if (folder.empty()) {
            return;
        }
        folder += L"\\Downloads";
        if (CreateDirectoryW(folder.c_str(), nullptr) || GetLastError() == ERROR_ALREADY_EXISTS) {
            core.Profile().DefaultDownloadFolderPath(folder);
        }
    } catch (...) {
    }
}

// Turns off the browser's own ways to save a file, which ask the user and not the app: "Save as" and Ctrl+S for a page,
// which come with no DownloadStarting, and its menu's "Save image as" and the like, which come with one only after the
// browser has asked the user for the place. In the viewer for PDF also "Save", which writes a form that the user filled in
// over a local file, with no question and no event. And the page's own ways, which come with no DownloadStarting either:
// showSaveFilePicker(), and writing to a file or a folder that the user opened in the page. WebKit, on Apple and Linux, has
// neither. The viewer has no "Print" in a restricted web view.
void turnOffSavingByBrowser(std::shared_ptr<WebViewData> const &data) noexcept {
    webcore::CoreWebView2 core = data->core;
    // Each by itself: a WebView2 runtime from before one of them has the others. SaveAsUIShowing is from 2024.
    try {
        using Items = webcore::CoreWebView2PdfToolbarItems;
        Items hidden = Items::Save | Items::SaveAs;
        core.Settings().HiddenPdfToolbarItems(data->restricted ? hidden | Items::Print : hidden);
    } catch (...) {
    }
    try {
        // To write to what the user opened. showSaveFilePicker() does not ask for it.
        core.PermissionRequested([](auto &&, webcore::CoreWebView2PermissionRequestedEventArgs const &args) {
            if (args.PermissionKind() == webcore::CoreWebView2PermissionKind::FileReadWrite) {
                args.State(webcore::CoreWebView2PermissionState::Deny);
                args.SavesInProfile(false);
            }
        });
    } catch (...) {
    }
    try {
        // In every frame. A page that looks for it and finds none can offer a download, which the app's handler gets.
        data->pending.push_front(WebViewStep{WebViewStep::Kind::script, L"delete window.showSaveFilePicker;"});
    } catch (...) {
    }
    try {
        // "Open link in new window" goes from the menu too, because no window opens. It stays in a web view for one file,
        // where the decider has a web or mail link opened in the user's app, and a page of the folder shown in the web view.
        core.ContextMenuRequested([opensLinks = data->offline](auto &&, webcore::CoreWebView2ContextMenuRequestedEventArgs const &args) {
            auto items = args.MenuItems();
            // The viewer is an extension of the browser, and the document is a frame in its page.
            bool isPDFViewer = std::wstring_view(args.ContextMenuTarget().PageUri()).starts_with(L"chrome-extension:");
            for (uint32_t index = items.Size(); index > 0; index--) {
                webcore::CoreWebView2ContextMenuItem item = items.GetAt(index - 1);
                winrt::hstring name = item.Name();
                // The viewer's "Save" has no name of its own, only a label in the user's language: it goes with the other
                // commands there that have none ("Rotate", which the viewer's toolbar has too).
                bool isUnnamed = name == L"other" && item.Kind() == webcore::CoreWebView2ContextMenuItemKind::Command;
                if (name == L"saveAs" || name == L"saveImageAs" || name == L"saveLinkAs" || name == L"saveMediaAs" ||
                    (name == L"openLinkInNewWindow" && !opensLinks) || (isPDFViewer && isUnnamed)) {
                    items.RemoveAt(index - 1);
                }
            }
            // No separator at an end or after another one.
            auto isSeparator = [&items](uint32_t index) {
                return items.GetAt(index).Kind() == webcore::CoreWebView2ContextMenuItemKind::Separator;
            };
            for (uint32_t index = 0; index < items.Size();) {
                if (isSeparator(index) && (index == 0 || isSeparator(index - 1))) {
                    items.RemoveAt(index);
                } else {
                    index++;
                }
            }
            if (items.Size() > 0 && isSeparator(items.Size() - 1)) {
                items.RemoveAtEnd();
            }
        });
    } catch (...) {
    }
    try {
        core.SaveAsUIShowing([](auto &&, webcore::CoreWebView2SaveAsUIShowingEventArgs const &args) { args.Cancel(true); });
    } catch (...) {
    }
}

// Puts a download that the decider let through to the web view's download handler, and has the browser wait for the
// answer. Canceled when there is no handler, or when the question cannot be asked.
void askWhereToSave(std::weak_ptr<WebViewData> const &weak, webcore::CoreWebView2DownloadStartingEventArgs const &args) {
    std::shared_ptr<WebViewData> data = weak.lock();
    std::shared_ptr<DownloadHandler> handler = data != nullptr ? data->downloads : nullptr;
    if (handler == nullptr) {
        args.Cancel(true);
        return;
    }
    static uint64_t lastDownloadID = 0;
    uint64_t downloadID = ++lastDownloadID;
    auto download = std::make_shared<WebViewDownload>();
    try {
        // The browser's own list of downloads does not open.
        args.Handled(true);
        webcore::CoreWebView2DownloadOperation operation = args.DownloadOperation();
        std::string url = winrt::to_string(operation.Uri());
        std::string mimeType = winrt::to_string(operation.MimeType());
        int64_t totalBytes = operation.TotalBytesToReceive();
        // The browser's own choice: a file in its folder for downloads.
        std::wstring chosen(args.ResultFilePath());
        size_t slash = chosen.find_last_of(L"\\/");
        std::string name = winrt::to_string(slash == std::wstring::npos ? chosen : chosen.substr(slash + 1));
        download->handler = handler;
        download->args = args;
        download->operation = operation;
        download->deferral = args.GetDeferral();
        data->downloading[downloadID] = download;
        handler->ask(handler->context, downloadID, url.c_str(), name.c_str(), mimeType.c_str(), totalBytes);
    } catch (...) {
        data->downloading.erase(downloadID);
        download->proceed(true);
        args.Cancel(true);
    }
}

std::unordered_map<void *, std::weak_ptr<WebViewData>> &webViews() {
    static auto *views = new std::unordered_map<void *, std::weak_ptr<WebViewData>>();
    return *views;
}

void *identity(muxc::WebView2 const &view) {
    return winrt::get_abi(view.as<wf::IUnknown>());
}

std::shared_ptr<WebViewData> dataOf(ActionUIWinUIObject *object) {
    muxc::WebView2 view = objectAs<muxc::WebView2>(object, L"WebView2");
    auto found = webViews().find(identity(view));
    if (found == webViews().end()) {
        throw winrt::hresult_invalid_argument(L"the web view was not made by actionUIWinUIWebViewCreateWithOptions");
    }
    std::shared_ptr<WebViewData> data = found->second.lock();
    if (data == nullptr) {
        webViews().erase(found);
        throw winrt::hresult_invalid_argument(L"the web view is gone");
    }
    return data;
}

// A new UTF-8 string the caller frees with actionUIWinUIFreeString.
char *copyString(std::string const &utf8) {
    char *copy = static_cast<char *>(malloc(utf8.size() + 1));
    if (copy == nullptr) {
        throw std::bad_alloc();
    }
    memcpy(copy, utf8.data(), utf8.size());
    copy[utf8.size()] = '\0';
    return copy;
}

void notify(std::shared_ptr<WebViewData> const &data) {
    if (data->changed != nullptr) {
        data->changed->fire();
    }
}

void runCommand(webcore::CoreWebView2 const &core, ActionUIWinUIWebViewCommand command) {
    switch (command) {
    case ActionUIWinUIWebViewGoBack:
        if (core.CanGoBack()) {
            core.GoBack();
        }
        break;
    case ActionUIWinUIWebViewGoForward:
        if (core.CanGoForward()) {
            core.GoForward();
        }
        break;
    case ActionUIWinUIWebViewReload:
        core.Reload();
        break;
    case ActionUIWinUIWebViewStop:
        core.Stop();
        break;
    }
}

// Drops html under a base address whose answer is not yet taken (no longer wanted: another page was
// asked for, or its navigation was refused), so a later document request for the base goes to the
// server rather than getting this html.
void dropBaseDocument(WebViewData &data) {
    if (data.baseDocument == nullptr) {
        return;
    }
    winrt::hstring uri = data.baseDocumentURI;
    data.baseDocument = nullptr;
    data.baseDocumentURI = winrt::hstring();
    data.core.RemoveWebResourceRequestedFilter(uri, webcore::CoreWebView2WebResourceContext::Document);
}

// Runs the steps that waited, in order; a script is added before anything after it runs, so the
// first page gets it.
winrt::fire_and_forget drain(std::shared_ptr<WebViewData> data) {
    if (data->draining) {
        co_return;
    }
    data->draining = true;
    while (!data->pending.empty()) {
        WebViewStep step = data->pending.front();
        data->pending.pop_front();
        try {
            switch (step.kind) {
            case WebViewStep::Kind::userAgent:
                data->core.Settings().UserAgent(step.text);
                break;
            case WebViewStep::Kind::script:
                if (step.atDocumentEnd) {
                    data->endScripts.push_back(EndScript{winrt::hstring(step.text), step.mainFrameOnly});
                } else if (step.mainFrameOnly) {
                    // WebView2 runs a document-created script in every frame.
                    co_await data->core.AddScriptToExecuteOnDocumentCreatedAsync(L"if (window === window.top) {\n" + step.text + L"\n}");
                } else {
                    co_await data->core.AddScriptToExecuteOnDocumentCreatedAsync(step.text);
                }
                break;
            case WebViewStep::Kind::navigate:
                dropBaseDocument(*data);
                data->core.Navigate(step.text);
                break;
            case WebViewStep::Kind::html:
                // An earlier base's answer not yet taken: no longer wanted.
                dropBaseDocument(*data);
                if (step.base.empty()) {
                    data->core.NavigateToString(step.text);
                } else {
                    namespace streams = winrt::Windows::Storage::Streams;
                    streams::InMemoryRandomAccessStream stream;
                    streams::DataWriter writer(stream);
                    writer.UnicodeEncoding(streams::UnicodeEncoding::Utf8);
                    writer.WriteString(step.text);
                    co_await writer.StoreAsync();
                    writer.DetachStream();
                    stream.Seek(0);
                    data->baseDocument = stream;
                    data->baseDocumentURI = winrt::hstring(step.base);
                    data->core.AddWebResourceRequestedFilter(data->baseDocumentURI, webcore::CoreWebView2WebResourceContext::Document);
                    data->core.Navigate(data->baseDocumentURI);
                }
                break;
            case WebViewStep::Kind::command:
                runCommand(data->core, step.command);
                break;
            }
        } catch (winrt::hresult_error const &error) {
            fail("web view step", error);
        } catch (std::exception const &error) {
            // Not out of the coroutine: an exception leaving a fire_and_forget one ends the process.
            fail("web view step", error);
        } catch (...) {
            fail("web view step", "an unknown C++ exception");
        }
    }
    data->draining = false;
    data->ready = true;
}

void enqueue(std::shared_ptr<WebViewData> const &data, WebViewStep step) {
    if (!data->failure.empty() && data->core == nullptr) {
        throw winrt::hresult_error(E_FAIL, winrt::to_hstring("the web view could not start: " + data->failure));
    }
    data->pending.push_back(std::move(step));
    if (data->ready && data->core != nullptr) {
        data->ready = false;
        drain(data);
    }
}

// A less-trusted page's limits (a restricted web view's), as on Apple and Linux: no permission
// (camera, microphone, location, notifications and the rest are denied), no sign-in (a server's password
// or client certificate question is canceled), no script dialog (alert, confirm and prompt answer as
// dismissed; leaving the page is still allowed), no fullscreen, no printing, no saving from its menu, no
// developer tools, no autofill or saved passwords. It cannot send messages to the host or reach host
// objects, and it is not shown past a certificate error. Its navigations, new windows and downloads are
// the decider's. On the core before any navigation; for good.
void restrictPage(std::shared_ptr<WebViewData> const &data) {
    webcore::CoreWebView2 core = data->core;
    webcore::CoreWebView2Settings settings = core.Settings();
    settings.AreDefaultScriptDialogsEnabled(false);
    // The browser's own keys: Ctrl+P (print), F12 and Ctrl+Shift+I (developer tools), Ctrl+S (save).
    settings.AreBrowserAcceleratorKeysEnabled(false);
    settings.AreDevToolsEnabled(false);
    settings.IsGeneralAutofillEnabled(false);
    settings.IsPasswordAutosaveEnabled(false);
    // No channel to the host: no window.chrome.webview.postMessage, no host objects.
    settings.IsWebMessageEnabled(false);
    settings.AreHostObjectsAllowed(false);
    // A page whose certificate is not valid is not shown, and the user is not offered to go on anyway.
    core.ServerCertificateErrorDetected([](auto &&, webcore::CoreWebView2ServerCertificateErrorDetectedEventArgs const &args) {
        args.Action(webcore::CoreWebView2ServerCertificateErrorAction::Cancel);
    });
    core.PermissionRequested([](auto &&, webcore::CoreWebView2PermissionRequestedEventArgs const &args) {
        args.State(webcore::CoreWebView2PermissionState::Deny);
        // For this request only: saved, the refusal would become the profile's answer for the origin,
        // a trusted page's too.
        args.SavesInProfile(false);
    });
    core.BasicAuthenticationRequested([](auto &&, webcore::CoreWebView2BasicAuthenticationRequestedEventArgs const &args) {
        args.Cancel(true);
    });
    core.ClientCertificateRequested([](auto &&, webcore::CoreWebView2ClientCertificateRequestedEventArgs const &args) {
        args.Cancel(true);
        args.Handled(true);
    });
    // With the default dialogs off, each one comes here; not accepted, it is dismissed.
    core.ScriptDialogOpening([](auto &&, webcore::CoreWebView2ScriptDialogOpeningEventArgs const &args) {
        if (args.Kind() == webcore::CoreWebView2ScriptDialogKind::Beforeunload) {
            args.Accept();
        }
    });
    core.ContainsFullScreenElementChanged([](webcore::CoreWebView2 const &sender, auto &&) {
        if (sender.ContainsFullScreenElement()) {
            sender.ExecuteScriptAsync(L"if (document.exitFullscreen) { document.exitFullscreen(); }");
        }
    });
    core.ContextMenuRequested([](auto &&, webcore::CoreWebView2ContextMenuRequestedEventArgs const &args) {
        auto items = args.MenuItems();
        for (uint32_t index = items.Size(); index > 0; index--) {
            winrt::hstring name = items.GetAt(index - 1).Name();
            if (name == L"print" || name == L"saveAs" || name == L"saveImageAs" || name == L"saveLinkAs" ||
                name == L"saveMediaAs" || name == L"webCapture" || name == L"share" || name == L"inspectElement") {
                items.RemoveAt(index - 1);
            }
        }
    });
    // A page's own print(): nothing, in every frame. WebView2 adds a script asynchronously, so it goes
    // first among the steps that wait (drain awaits it) and the next page has it.
    data->pending.push_front(WebViewStep{
        WebViewStep::Kind::script,
        L"Object.defineProperty(window, 'print', {value: function () {}, writable: false, configurable: false});"});
}

// The full path of an open file or folder with its links resolved; empty when Windows cannot tell.
std::wstring finalPath(HANDLE file) {
    std::wstring path(MAX_PATH, L'\0');
    for (;;) {
        DWORD length = GetFinalPathNameByHandleW(file, path.data(), static_cast<DWORD>(path.size()), FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
        if (length == 0) {
            return std::wstring();
        }
        if (length < path.size()) {
            path.resize(length);
            return path;
        }
        path.resize(length);
    }
}

// The full path of the folder or the regular file at `path`, with its links resolved; empty when there is none.
std::wstring resolvedPath(std::wstring const &path, bool isFolder) {
    winrt::file_handle file{CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                                        OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr)};
    BY_HANDLE_FILE_INFORMATION information{};
    if (!file || GetFileType(file.get()) != FILE_TYPE_DISK || !GetFileInformationByHandle(file.get(), &information) ||
        ((information.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) != isFolder) {
        return std::wstring();
    }
    return finalPath(file.get());
}

// The address of a page's folder (actionUIWinUIWebViewCreateForFile). No server can have a name that ends so.
constexpr std::wstring_view folderAddress = L"https://actionui-file.invalid/";

// The regular file that the address `uri` names in `folder`; empty for anything else, and for a link that leads out of it.
std::wstring fileInFolder(std::wstring const &folder, winrt::hstring const &uri) {
    std::wstring name(winrt::to_hstring(winrt::to_string(wf::Uri::UnescapeComponent(wf::Uri(uri).Path()))));
    size_t start = name.find_first_not_of(L'/');
    // A colon names a drive or a stream of a file, and a backslash is no part of a name.
    if (start == std::wstring::npos || name.find_first_of(std::wstring_view(L":\\\0", 3)) != std::wstring::npos) {
        return std::wstring();
    }
    for (wchar_t &character : name) {
        character = character == L'/' ? L'\\' : character;
    }
    std::wstring root = resolvedPath(folder, true);
    if (root.empty()) {
        return std::wstring();
    }
    if (root.back() != L'\\') {
        root += L'\\';
    }
    // As `root` begins with "\\?\", Windows takes the rest as it is: no "..", and no device such as NUL.
    std::wstring file = resolvedPath(root + name.substr(start), false);
    bool isInside = file.size() > root.size() &&
                    CompareStringOrdinal(file.c_str(), static_cast<int>(root.size()), root.c_str(), static_cast<int>(root.size()), FALSE) == CSTR_EQUAL;
    return isInside ? file : std::wstring();
}

// The type of a file by its name, for what a page can be made of. Not from the registry, where any program can change it.
wchar_t const *contentType(std::wstring const &path) {
    static std::unordered_map<std::wstring, wchar_t const *> const types = {
        {L"html", L"text/html"}, {L"htm", L"text/html"}, {L"xhtml", L"application/xhtml+xml"}, {L"xht", L"application/xhtml+xml"},
        {L"svg", L"image/svg+xml"}, {L"css", L"text/css"}, {L"js", L"text/javascript"}, {L"mjs", L"text/javascript"},
        {L"json", L"application/json"}, {L"map", L"application/json"}, {L"xml", L"text/xml"}, {L"txt", L"text/plain"},
        {L"csv", L"text/csv"}, {L"wasm", L"application/wasm"}, {L"pdf", L"application/pdf"}, {L"png", L"image/png"},
        {L"jpg", L"image/jpeg"}, {L"jpeg", L"image/jpeg"}, {L"gif", L"image/gif"}, {L"webp", L"image/webp"}, {L"avif", L"image/avif"},
        {L"bmp", L"image/bmp"}, {L"ico", L"image/x-icon"}, {L"mp3", L"audio/mpeg"}, {L"m4a", L"audio/mp4"}, {L"wav", L"audio/wav"},
        {L"ogg", L"audio/ogg"}, {L"oga", L"audio/ogg"}, {L"opus", L"audio/ogg"}, {L"flac", L"audio/flac"}, {L"mp4", L"video/mp4"},
        {L"m4v", L"video/mp4"}, {L"webm", L"video/webm"}, {L"ogv", L"video/ogg"}, {L"woff", L"font/woff"}, {L"woff2", L"font/woff2"},
        {L"ttf", L"font/ttf"}, {L"otf", L"font/otf"}};
    size_t dot = path.find_last_of(L".\\");
    std::wstring extension = dot == std::wstring::npos || path[dot] != L'.' ? std::wstring() : path.substr(dot + 1);
    for (wchar_t &character : extension) {
        character = towlower(character);
    }
    auto found = types.find(extension);
    return found == types.end() ? L"application/octet-stream" : found->second;
}

// Whether the user clicked something for a navigation. The browser's viewer for PDF does not say so of a link in the document,
// but the click gives the web view the focus. A document can also open an address on its own, when it is shown; then the focus
// is still where the user chose the file.
bool isClick(std::weak_ptr<WebViewData> const &weak, bool isUserInitiated) noexcept {
    if (isUserInitiated) {
        return true;
    }
    try {
        std::shared_ptr<WebViewData> data = weak.lock();
        muxc::WebView2 view = data != nullptr && data->offline && data->folder.empty() ? data->view.get() : nullptr;
        return view != nullptr && view.FocusState() != mux::FocusState::Unfocused;
    } catch (...) {
        return false;
    }
}

// Answers each request of an offline web view for the web, so that none goes on to the network, which is off anyway: with a
// file of the page's folder, or with nothing.
void answerFromFolder(webcore::CoreWebView2 const &core, WebViewData const &data) {
    core.AddWebResourceRequestedFilter(L"*", webcore::CoreWebView2WebResourceContext::All);
    core.WebResourceRequested([folder = data.folder, policy = data.policy](webcore::CoreWebView2 const &sender,
                                                                         webcore::CoreWebView2WebResourceRequestedEventArgs const &args) {
        webcore::CoreWebView2Environment environment = sender.Environment();
        winrt::hstring uri = args.Request().Uri();
        std::wstring_view address(uri);
        if (address.substr(0, 5) != L"http:" && address.substr(0, 6) != L"https:") {
            // The file: address of a PDF, and what the browser's viewer for it is made of.
            return;
        }
        try {
            std::wstring file = folder.empty() || address.substr(0, folderAddress.size()) != folderAddress ? std::wstring()
                                                                                                             : fileInFolder(folder, uri);
            if (!file.empty()) {
                winrt::com_ptr<IStream> stream;
                winrt::check_hresult(SHCreateStreamOnFileEx(file.c_str(), STGM_READ | STGM_SHARE_DENY_NONE, 0, FALSE, nullptr, stream.put()));
                winrt::Windows::Storage::Streams::IRandomAccessStream content{nullptr};
                winrt::guid iid = winrt::guid_of<winrt::Windows::Storage::Streams::IRandomAccessStream>();
                winrt::check_hresult(CreateRandomAccessStreamOverStream(stream.get(), BSOS_DEFAULT, reinterpret_cast<GUID const &>(iid),
                                                                        winrt::put_abi(content)));
                args.Response(environment.CreateWebResourceResponse(content, 200, L"OK", std::wstring(L"Content-Type: ") + contentType(file) +
                                                                                              L"\r\nContent-Security-Policy: " + policy));
                return;
            }
        } catch (...) {
            // No such file for the page.
        }
        args.Response(environment.CreateWebResourceResponse(nullptr, 404, L"Not Found", L""));
    });
}

// The folder of `module` (nullptr: the program), with a trailing backslash; empty when unknown.
std::wstring folderOf(HMODULE module) {
    std::wstring path(MAX_PATH, L'\0');
    for (;;) {
        DWORD length = GetModuleFileNameW(module, path.data(), static_cast<DWORD>(path.size()));
        if (length == 0) {
            return std::wstring();
        }
        if (length < path.size()) {
            path.resize(length);
            break;
        }
        path.resize(path.size() * 2);
    }
    size_t slash = path.find_last_of(L"\\/");
    return slash == std::wstring::npos ? std::wstring() : path.substr(0, slash + 1);
}

// WebView2's Core DLL, loaded by its full path: from the shim's own folder (where the library package
// puts it), else from the program's folder (where a WinUI app's build puts it). WinUI loads it by name
// when it makes a web view, and Windows would look for a DLL loaded by name in the current folder and on
// PATH too, where any file of that name would be loaded into the host. Once loaded, the load by name
// finds it in the process. False when neither folder has it: then no web view is made, so WinUI's own
// search never runs. A success is remembered; a failure is tried again with the next web view (a host may
// copy the DLL in later).
bool loadWebViewCoreByPath() {
    static bool loaded = false;
    if (loaded) {
        return true;
    }
    constexpr const wchar_t *core = L"Microsoft.Web.WebView2.Core.dll";
    if (GetModuleHandleW(core) != nullptr) {
        loaded = true;
        return true;
    }
    HMODULE shim = nullptr;
    std::wstring shimFolder;
    if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&loadWebViewCoreByPath), &shim)) {
        shimFolder = folderOf(shim);
    }
    for (std::wstring const &folder : {shimFolder, folderOf(nullptr)}) {
        if (folder.empty()) {
            continue;
        }
        std::wstring path = folder + core;
        // Its own imports are looked for beside it first, then in the system folders.
        if (LoadLibraryExW(path.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS) != nullptr) {
            loaded = true;
            return true;
        }
    }
    return false;
}

// The folder the browser keeps its data in (cookies, cache, storage): the host's
// WEBVIEW2_USER_DATA_FOLDER when it set one, else %LOCALAPPDATA%\<program name>\WebView2 (by default it
// would go beside the program, which an installed one may not write to). Passed to the environment, never
// written into the process's environment, which programs it starts would inherit.
std::wstring dataFolder() {
    std::wstring chosen(32768, L'\0');
    DWORD chosenLength = GetEnvironmentVariableW(L"WEBVIEW2_USER_DATA_FOLDER", chosen.data(), static_cast<DWORD>(chosen.size()));
    if (chosenLength > 0 && chosenLength < chosen.size()) {
        chosen.resize(chosenLength);
        return chosen;
    }
    wchar_t local[MAX_PATH];
    wchar_t program[MAX_PATH];
    DWORD localLength = GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    DWORD programLength = GetModuleFileNameW(nullptr, program, MAX_PATH);
    if (localLength == 0 || localLength >= MAX_PATH || programLength == 0 || programLength >= MAX_PATH) {
        // WebView2's own default (beside the program).
        return std::wstring();
    }
    std::wstring name(program, programLength);
    size_t slash = name.find_last_of(L"\\/");
    name = slash == std::wstring::npos ? name : name.substr(slash + 1);
    size_t dot = name.find_last_of(L'.');
    name = dot == std::wstring::npos ? name : name.substr(0, dot);
    return std::wstring(local, localLength) + L"\\" + name + L"\\WebView2";
}

// A WebView2 environment of the process, made on the first web view that needs it; the web views that wait for it start once
// it is made (or has failed). There are two: one for the web views that show a file (`offline`), whose browser reaches no
// server, and one for all others. UI thread only.
struct SharedEnvironment {
    webcore::CoreWebView2Environment environment{nullptr};
    // Why it could not be made; a failure is final for the process.
    std::string failure;
    bool creating = false;
    std::vector<std::function<void()>> waiting;
};

SharedEnvironment &sharedEnvironment(bool offline) {
    static auto *online = new SharedEnvironment();
    static auto *withoutNetwork = new SharedEnvironment();
    return offline ? *withoutNetwork : *online;
}

// The browser has no setting for "no network". So everything, also what goes to this computer, goes to a proxy where nothing
// answers, no name is looked up, and no call between browsers goes around the proxy.
constexpr wchar_t const *offlineArguments =
    L"--proxy-server=http://127.0.0.1:1 --proxy-bypass-list=<-loopback> --host-resolver-rules=\"MAP * ~NOTFOUND\" "
    L"--webrtc-ip-handling-policy=disable_non_proxied_udp";

wf::IAsyncOperation<webcore::CoreWebView2Environment> startEnvironment(bool offline) {
    webcore::CoreWebView2EnvironmentOptions options;
    std::wstring folder = dataFolder();
    if (!offline) {
        return webcore::CoreWebView2Environment::CreateWithOptionsAsync(winrt::hstring(), winrt::hstring(folder), options);
    }
    options.AdditionalBrowserArguments(offlineArguments);
    // One folder has one browser, with one set of arguments.
    if (!folder.empty()) {
        folder += L"-offline";
    }
    // WebView2 prefers the variable to the folder it is given, and reads it within this call.
    constexpr wchar_t const *variable = L"WEBVIEW2_USER_DATA_FOLDER";
    std::wstring chosen(32768, L'\0');
    DWORD length = GetEnvironmentVariableW(variable, chosen.data(), static_cast<DWORD>(chosen.size()));
    bool isSet = length > 0 && length < chosen.size();
    if (isSet) {
        SetEnvironmentVariableW(variable, folder.c_str());
    }
    auto restore = [&]() {
        if (isSet) {
            SetEnvironmentVariableW(variable, chosen.c_str());
        }
    };
    try {
        auto operation = webcore::CoreWebView2Environment::CreateWithOptionsAsync(winrt::hstring(), winrt::hstring(folder), options);
        restore();
        return operation;
    } catch (...) {
        restore();
        throw;
    }
}

// Makes the environment; resumes on the UI thread (the caller's apartment) when it is made.
winrt::fire_and_forget createEnvironment(bool offline) {
    SharedEnvironment &shared = sharedEnvironment(offline);
    try {
        shared.environment = co_await startEnvironment(offline);
    } catch (winrt::hresult_error const &error) {
        shared.failure = winrt::to_string(error.message());
    } catch (...) {
        shared.failure = "an unknown C++ exception";
    }
    if (shared.environment == nullptr && shared.failure.empty()) {
        shared.failure = "the WebView2 environment could not be made";
    }
    shared.creating = false;
    std::vector<std::function<void()>> waiting = std::move(shared.waiting);
    shared.waiting.clear();
    for (std::function<void()> &start : waiting) {
        // Each one runs: an exception leaving this fire_and_forget coroutine would end the process.
        try {
            start();
        } catch (...) {
        }
    }
}

// Runs `start` once the environment is made or has failed: at once when that is already so.
void withEnvironment(bool offline, std::function<void()> start) {
    SharedEnvironment &shared = sharedEnvironment(offline);
    if (shared.environment != nullptr || !shared.failure.empty()) {
        start();
        return;
    }
    shared.waiting.push_back(std::move(start));
    if (!shared.creating) {
        shared.creating = true;
        createEnvironment(offline);
    }
}

// A web view's start that ended without a CoreWebView2: its failure reported through the status.
void startFailed(std::shared_ptr<WebViewData> const &held, std::string const &why) {
    if (held->core != nullptr) {
        return;
    }
    if (held->failure.empty()) {
        held->failure = why.empty() ? std::string("the start failed") : why;
    }
    notify(held);
}

// A new web view. `offline`: one that shows a file, whose page's folder and policy are `folder` and `policy`.
ActionUIWinUIObject *createWebView(bool restricted, bool privateData, bool offline, std::wstring folder, std::wstring policy) {
    return guardedObject("web view create", [&]() -> ActionUIWinUIObject * {
        if (!loadWebViewCoreByPath()) {
            fail("web view create", "Microsoft.Web.WebView2.Core.dll is not beside ActionUIWinUIShim.dll or the program");
            return nullptr;
        }
        muxc::WebView2 view;
        auto data = std::make_shared<WebViewData>();
        data->view = winrt::make_weak(view);
        // Less-trusted content's pages: limited before the first navigation (restrictPage).
        data->restricted = restricted;
        data->offline = offline;
        data->folder = std::move(folder);
        data->policy = std::move(policy);
        webViews()[identity(view)] = data;
        // The handlers hold the data; the data holds the view weakly.
        view.CoreWebView2Initialized([data](muxc::WebView2 const &sender, muxc::CoreWebView2InitializedEventArgs const &args) {
            if (FAILED(args.Exception())) {
                data->failure = winrt::to_string(winrt::hresult_error(args.Exception()).message());
                fail("web view create", "the WebView2 runtime could not start the web view");
                notify(data);
                return;
            }
            webcore::CoreWebView2 core = sender.CoreWebView2();
            data->core = core;
            // Before the steps that waited (the first navigation among them).
            if (data->restricted || data->offline) {
                try {
                    if (data->offline) {
                        answerFromFolder(core, *data);
                    }
                    if (data->restricted) {
                        restrictPage(data);
                    }
                } catch (winrt::hresult_error const &error) {
                    // An unrestricted page is no page at all: the start is reported as failed.
                    data->failure = "the page's limits could not be set: " + winrt::to_string(error.message());
                    data->core = nullptr;
                    fail("web view create", "the page's limits could not be set");
                    notify(data);
                    return;
                }
            }
            keepDownloadsOutOfUserFolder(core);
            turnOffSavingByBrowser(data);
            // The data holds the CoreWebView2, so its handlers hold the data weakly: strongly, they
            // would keep each other alive after the view is gone.
            std::weak_ptr<WebViewData> weak = data;
            // The app decides each navigation, frame navigation, external scheme, new window and download
            // first (actionUIWinUIWebViewSetNavigationDecider): WebView2 would otherwise hand an address
            // of another scheme to the app registered for it, open new windows of its own and save files
            // into the user's Downloads.
            core.NavigationStarting([weak](auto &&, webcore::CoreWebView2NavigationStartingEventArgs const &args) {
                if (!decides(weak, args.Uri(), ActionUIWinUIWebViewNavigationPage, isClick(weak, args.IsUserInitiated()))) {
                    args.Cancel(true);
                    // The html's own navigation to its base, refused: its answer is not given later
                    // to another request for that address.
                    std::shared_ptr<WebViewData> held = weak.lock();
                    if (held != nullptr && held->baseDocument != nullptr && args.Uri() == held->baseDocumentURI) {
                        try {
                            dropBaseDocument(*held);
                        } catch (...) {
                            // The filter stays; with no html held, its requests go to the server.
                        }
                    }
                    return;
                }
                if (std::shared_ptr<WebViewData> held = weak.lock()) {
                    held->loading = true;
                    held->progress = 0.1;
                    notify(held);
                }
            });
            core.FrameNavigationStarting([weak](auto &&, webcore::CoreWebView2NavigationStartingEventArgs const &args) {
                if (!decides(weak, args.Uri(), ActionUIWinUIWebViewNavigationFrame, args.IsUserInitiated())) {
                    args.Cancel(true);
                }
            });
            core.LaunchingExternalUriScheme([weak](auto &&, webcore::CoreWebView2LaunchingExternalUriSchemeEventArgs const &args) {
                if (!decides(weak, args.Uri(), ActionUIWinUIWebViewNavigationExternalScheme, args.IsUserInitiated())) {
                    args.Cancel(true);
                }
            });
            core.NewWindowRequested([weak](auto &&, webcore::CoreWebView2NewWindowRequestedEventArgs const &args) {
                // Handled with no NewWindow: nothing opens or loads, and window.open() returns null.
                if (!decides(weak, args.Uri(), ActionUIWinUIWebViewNavigationNewWindow, isClick(weak, args.IsUserInitiated()))) {
                    args.Handled(true);
                }
            });
            core.DownloadStarting([weak](auto &&, webcore::CoreWebView2DownloadStartingEventArgs const &args) {
                // Before the decider, which may by now refuse downloads: the earlier one still has to end.
                std::shared_ptr<WebViewData> held = weak.lock();
                if (held != nullptr && endsEarlierDownload(*held, args)) {
                    return;
                }
                if (!decides(weak, args.DownloadOperation().Uri(), ActionUIWinUIWebViewNavigationDownload, false)) {
                    args.Cancel(true);
                    return;
                }
                askWhereToSave(weak, args);
            });
            // html under a base address (actionUIWinUIWebViewNavigateToString): its document request is
            // answered with the html, once; the base's later loads (a reload, a link back to it) go to
            // the server.
            core.WebResourceRequested([weak](webcore::CoreWebView2 const &sender, webcore::CoreWebView2WebResourceRequestedEventArgs const &args) {
                std::shared_ptr<WebViewData> held = weak.lock();
                if (held == nullptr || held->baseDocument == nullptr || args.Request().Uri() != held->baseDocumentURI) {
                    return;
                }
                try {
                    args.Response(sender.Environment().CreateWebResourceResponse(held->baseDocument, 200, L"OK",
                                                                                 L"Content-Type: text/html; charset=utf-8"));
                    sender.RemoveWebResourceRequestedFilter(held->baseDocumentURI, webcore::CoreWebView2WebResourceContext::Document);
                } catch (...) {
                    // Left to the server's answer.
                }
                held->baseDocument = nullptr;
                held->baseDocumentURI = winrt::hstring();
            });
            core.NavigationCompleted([weak](auto &&, auto &&) {
                if (std::shared_ptr<WebViewData> held = weak.lock()) {
                    held->loading = false;
                    held->progress = 1;
                    notify(held);
                }
            });
            auto notifyWeak = [weak](auto &&, auto &&) {
                if (std::shared_ptr<WebViewData> held = weak.lock()) {
                    notify(held);
                }
            };
            core.SourceChanged(notifyWeak);
            core.DocumentTitleChanged(notifyWeak);
            core.HistoryChanged(notifyWeak);
            // The documentEnd scripts, in the main frame and in each frame of it.
            core.DOMContentLoaded([weak](webcore::CoreWebView2 const &sender, auto &&) {
                if (std::shared_ptr<WebViewData> held = weak.lock()) {
                    for (EndScript const &script : held->endScripts) {
                        sender.ExecuteScriptAsync(script.source);
                    }
                }
            });
            core.FrameCreated([weak](auto &&, webcore::CoreWebView2FrameCreatedEventArgs const &args) {
                args.Frame().DOMContentLoaded([weak](webcore::CoreWebView2Frame const &frame, auto &&) {
                    if (std::shared_ptr<WebViewData> held = weak.lock()) {
                        for (EndScript const &script : held->endScripts) {
                            if (!script.mainFrameOnly) {
                                frame.ExecuteScriptAsync(script.source);
                            }
                        }
                    }
                });
            });
            drain(data);
        });
        // Started once the process's environment is made; what is asked before it completes waits
        // (WebViewData::pending). Its own end is watched too: a start that fails may not raise
        // CoreWebView2Initialized.
        std::weak_ptr<WebViewData> weak = data;
        withEnvironment(offline, [weak, privateData, offline]() {
            std::shared_ptr<WebViewData> held = weak.lock();
            if (held == nullptr) {
                return;
            }
            muxc::WebView2 started = held->view.get();
            if (started == nullptr) {
                return;
            }
            SharedEnvironment &shared = sharedEnvironment(offline);
            if (shared.environment == nullptr) {
                fail("web view create", "the WebView2 environment could not be made");
                startFailed(held, shared.failure);
                return;
            }
            try {
                webcore::CoreWebView2ControllerOptions options = shared.environment.CreateCoreWebView2ControllerOptions();
                // A private profile: InPrivate keeps cookies, cache and storage in memory, apart from other
                // profiles. InPrivate views with the same profile name share one session, so each private
                // view gets its own name, as on Apple and Linux. The name includes the process ID because
                // programs that use the same data folder (every Python host) share one browser.
                if (privateData) {
                    static uint64_t privateViews = 0;
                    options.ProfileName(L"ActionUIPrivate" + winrt::to_hstring(static_cast<uint64_t>(GetCurrentProcessId())) + L"_"
                                        + winrt::to_hstring(++privateViews));
                    options.IsInPrivateModeEnabled(true);
                }
                started.EnsureCoreWebView2Async(shared.environment, options).Completed([weak](wf::IAsyncAction const &operation, wf::AsyncStatus status) {
                    std::shared_ptr<WebViewData> ended = weak.lock();
                    if (ended == nullptr || status == wf::AsyncStatus::Completed) {
                        return;
                    }
                    startFailed(ended, status == wf::AsyncStatus::Error ? winrt::to_string(winrt::hresult_error(operation.ErrorCode()).message())
                                                                        : std::string("the start was canceled"));
                });
            } catch (winrt::hresult_error const &error) {
                startFailed(held, winrt::to_string(error.message()));
            } catch (std::exception const &error) {
                // Not out of this function: it may run in the environment's fire_and_forget coroutine,
                // which an exception leaving ends.
                startFailed(held, error.what());
            } catch (...) {
                startFailed(held, "an unknown C++ exception");
            }
        });
        return toObject(view);
    });
}

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

ActionUIWinUIObject *actionUIWinUIWebViewCreateWithOptions(bool restricted, bool privateData) {
    return createWebView(restricted, privateData, false, std::wstring(), std::wstring());
}

ActionUIWinUIObject *actionUIWinUIWebViewCreateForFile(bool restricted, const char *folder, const char *policy) {
    return createWebView(restricted, true, true, std::wstring(toHString(folder)), std::wstring(toHString(policy)));
}

bool actionUIWinUIWebViewSetUserAgent(ActionUIWinUIObject *webView, const char *userAgent) {
    return guarded("web view set user agent", [&]() {
        enqueue(dataOf(webView), WebViewStep{WebViewStep::Kind::userAgent, std::wstring(toHString(userAgent))});
        return true;
    });
}

bool actionUIWinUIWebViewAddScript(ActionUIWinUIObject *webView, const char *source, bool atDocumentEnd, bool mainFrameOnly) {
    return guarded("web view add script", [&]() {
        WebViewStep step{WebViewStep::Kind::script, std::wstring(toHString(source))};
        step.atDocumentEnd = atDocumentEnd;
        step.mainFrameOnly = mainFrameOnly;
        enqueue(dataOf(webView), step);
        return true;
    });
}

bool actionUIWinUIWebViewNavigate(ActionUIWinUIObject *webView, const char *url) {
    return guarded("web view navigate", [&]() {
        enqueue(dataOf(webView), WebViewStep{WebViewStep::Kind::navigate, std::wstring(toHString(url))});
        return true;
    });
}

bool actionUIWinUIWebViewNavigateToString(ActionUIWinUIObject *webView, const char *html, const char *baseURL) {
    return guarded("web view navigate to string", [&]() {
        WebViewStep step{WebViewStep::Kind::html, std::wstring(toHString(html))};
        if (baseURL != nullptr) {
            wf::Uri base{nullptr};
            try {
                base = wf::Uri(toHString(baseURL));
            } catch (winrt::hresult_error const &) {
                return fail("web view navigate to string", "the base URL is not an absolute URL");
            }
            std::wstring scheme(base.SchemeName());
            for (wchar_t &character : scheme) {
                character = towlower(character);
            }
            if (scheme != L"http" && scheme != L"https") {
                return fail("web view navigate to string", "only an http or https base URL is used");
            }
            // The address the document request carries: no fragment (it never reaches a request).
            std::wstring address(base.AbsoluteUri());
            size_t fragment = address.find(L'#');
            step.base = fragment == std::wstring::npos ? address : address.substr(0, fragment);
        }
        enqueue(dataOf(webView), step);
        return true;
    });
}

bool actionUIWinUIWebViewRun(ActionUIWinUIObject *webView, ActionUIWinUIWebViewCommand command) {
    return guarded("web view run", [&]() {
        WebViewStep step{WebViewStep::Kind::command, std::wstring()};
        step.command = command;
        enqueue(dataOf(webView), step);
        return true;
    });
}

bool actionUIWinUIWebViewGetState(ActionUIWinUIObject *webView, ActionUIWinUIWebViewState *state) {
    return guarded("web view get state", [&]() {
        if (state == nullptr) {
            return fail("web view get state", "no state to write to");
        }
        std::shared_ptr<WebViewData> data = dataOf(webView);
        if (data->core == nullptr && !data->failure.empty()) {
            return fail("web view get state", ("the web view could not start: " + data->failure).c_str());
        }
        *state = ActionUIWinUIWebViewState{data->loading, data->progress, false, false};
        if (data->core != nullptr) {
            state->canGoBack = data->core.CanGoBack();
            state->canGoForward = data->core.CanGoForward();
        }
        return true;
    });
}

char *actionUIWinUIWebViewCopyURL(ActionUIWinUIObject *webView) {
    char *copy = nullptr;
    guarded("web view copy URL", [&]() {
        std::shared_ptr<WebViewData> data = dataOf(webView);
        copy = copyString(data->core != nullptr ? winrt::to_string(data->core.Source()) : std::string());
        return true;
    });
    return copy;
}

char *actionUIWinUIWebViewCopyStatus(ActionUIWinUIObject *webView) {
    char *copy = nullptr;
    guarded("web view copy status", [&]() {
        std::shared_ptr<WebViewData> data = dataOf(webView);
        copy = copyString(data->core != nullptr ? std::string("started")
                          : data->failure.empty() ? std::string("starting") : "failed: " + data->failure);
        return true;
    });
    return copy;
}

char *actionUIWinUIWebViewCopyTitle(ActionUIWinUIObject *webView) {
    char *copy = nullptr;
    guarded("web view copy title", [&]() {
        std::shared_ptr<WebViewData> data = dataOf(webView);
        copy = copyString(data->core != nullptr ? winrt::to_string(data->core.DocumentTitle()) : std::string());
        return true;
    });
    return copy;
}

bool actionUIWinUIWebViewSetNavigationDecider(ActionUIWinUIObject *webView, ActionUIWinUIWebViewNavigationDecider decide,
                                             void *context, ActionUIWinUICallback destroyContext) {
    std::shared_ptr<NavigationDecider> decider;
    bool set = guarded("web view set navigation decider", [&]() {
        if (decide == nullptr) {
            return fail("web view set navigation decider", "the decider is NULL");
        }
        std::shared_ptr<WebViewData> data = dataOf(webView);
        decider = std::make_shared<NavigationDecider>(decide, context, destroyContext, currentQueue());
        data->decider = decider;
        return true;
    });
    // Not made: the context is given back here (once made, the decider gives it back).
    if (!set && decider == nullptr && destroyContext != nullptr) {
        destroyContext(context);
    }
    return set;
}

bool actionUIWinUIWebViewSetDownloadHandler(ActionUIWinUIObject *webView, ActionUIWinUIWebViewDownloadAsk ask,
                                          ActionUIWinUIWebViewDownloadEnded ended, void *context, ActionUIWinUICallback destroyContext) {
    std::shared_ptr<DownloadHandler> handler;
    bool set = guarded("web view set download handler", [&]() {
        if (ask == nullptr || ended == nullptr) {
            return fail("web view set download handler", "a callback is NULL");
        }
        std::shared_ptr<WebViewData> data = dataOf(webView);
        handler = std::make_shared<DownloadHandler>(ask, ended, context, destroyContext, currentQueue());
        data->downloads = handler;
        return true;
    });
    // Not made: the context is given back here (once made, the handler gives it back).
    if (!set && handler == nullptr && destroyContext != nullptr) {
        destroyContext(context);
    }
    return set;
}

bool actionUIWinUIWebViewAnswerDownload(ActionUIWinUIObject *webView, uint64_t downloadID, const char *path) {
    return guarded("web view answer download", [&]() {
        std::shared_ptr<WebViewData> data = dataOf(webView);
        auto found = data->downloading.find(downloadID);
        if (found == data->downloading.end() || found->second->deferral == nullptr) {
            return fail("web view answer download", "no download waits for this answer");
        }
        std::shared_ptr<WebViewDownload> download = found->second;
        if (path == nullptr || path[0] == '\0') {
            data->downloading.erase(found);
            download->proceed(true);
            return true;
        }
        try {
            // The browser takes Windows' separator only.
            std::wstring windowsPath(toHString(path));
            for (wchar_t &character : windowsPath) {
                character = character == L'/' ? L'\\' : character;
            }
            download->args.ResultFilePath(windowsPath);
            download->operation.StateChanged([weak = std::weak_ptr<WebViewData>(data), downloadID](auto &&, auto &&) {
                if (std::shared_ptr<WebViewData> held = weak.lock()) {
                    reportIfEnded(*held, downloadID);
                }
            });
        } catch (...) {
            data->downloading.erase(downloadID);
            download->proceed(true);
            throw;
        }
        download->proceed(false);
        // One that ended while it waited (its server stopped, say) changes no more.
        reportIfEnded(*data, downloadID);
        return true;
    });
}

bool actionUIWinUIWebViewOnChanged(ActionUIWinUIObject *webView, ActionUIWinUICallback handler, void *context,
                                   ActionUIWinUICallback destroyContext) {
    return registerHandler("web view on changed", handler, context, destroyContext, [&](std::shared_ptr<EventHandler> const &holder) {
        dataOf(webView)->changed = holder;
    });
}

} // extern "C"
