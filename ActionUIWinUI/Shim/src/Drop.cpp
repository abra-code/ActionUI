// Shim/src/Drop.cpp
// An element as a drop target (actionUIWinUIElementSetDropTarget): a drag from Explorer, another app or
// the app itself whose data is of the kinds the element takes is offered a copy; its entering, leaving and
// drop are reported, the dropped text, files or link read without blocking.

#include "ShimInternal.h"

#include <memory>
#include <string>
#include <vector>

#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.UI.h>  // Color
#include <winrt/Microsoft.UI.Xaml.Media.h>  // SolidColorBrush

namespace actionui_winui {

namespace {

namespace transfer = winrt::Windows::ApplicationModel::DataTransfer;
namespace storage = winrt::Windows::Storage;

// What a drop target registration holds, as the pointer handlers' holders: the handler, its context, and
// whether a drag the element takes is over it (so a drag moving among the element's children reports
// nothing).
struct DropHandler {
    DropHandler(ActionUIWinUIDropCallback handler, void *context, ActionUIWinUICallback destroyContext, int32_t kinds,
                dispatching::DispatcherQueue queue)
        : handler(handler), context(context), destroyContext(destroyContext), kinds(kinds), queue(std::move(queue)) {}
    DropHandler(DropHandler const &) = delete;
    DropHandler &operator=(DropHandler const &) = delete;
    ~DropHandler() {
        if (destroyContext != nullptr) {
            callOnUIThread(queue, destroyContext, context);
        }
    }

    ActionUIWinUIDropCallback handler;
    void *context;
    ActionUIWinUICallback destroyContext;
    int32_t kinds;
    dispatching::DispatcherQueue queue;
    bool targeted = false;
};

// Which of `kinds` the drag's data has, in the order a drop reads them: files first (a file drag from
// Explorer also offers its paths as text, which would give one item for all of them), then a web link,
// then text. 0 when none, when the event has no data (XAML gives none without a drag's info), or when the
// data cannot be asked (its source app may be gone): an exception must not leave a XAML event handler.
int32_t offered(transfer::DataPackageView const &data, int32_t kinds) noexcept {
    if (data == nullptr) {
        return 0;
    }
    try {
        if ((kinds & ActionUIWinUIDropFiles) != 0 && data.Contains(transfer::StandardDataFormats::StorageItems())) {
            return ActionUIWinUIDropFiles;
        }
        if ((kinds & ActionUIWinUIDropLinks) != 0 && data.Contains(transfer::StandardDataFormats::WebLink())) {
            return ActionUIWinUIDropLinks;
        }
        if ((kinds & ActionUIWinUIDropText) != 0 && data.Contains(transfer::StandardDataFormats::Text())) {
            return ActionUIWinUIDropText;
        }
    } catch (...) {
        return 0;
    }
    return 0;
}

void report(std::shared_ptr<DropHandler> const &holder, ActionUIWinUIDropEventKind kind, wf::Point point,
            std::vector<std::string> const &items = {}) {
    std::vector<const char *> pointers;
    pointers.reserve(items.size());
    for (std::string const &item : items) {
        pointers.push_back(item.c_str());
    }
    ActionUIWinUIDropEvent event{};
    event.kind = kind;
    event.x = point.X;
    event.y = point.Y;
    event.items = pointers.empty() ? nullptr : pointers.data();
    event.count = static_cast<int32_t>(pointers.size());
    std::shared_ptr<DropHandler> keep = holder;
    keep->handler(keep->context, &event);
}

// Reads the dropped data of `kind` and reports the drop at `point`, on the UI thread; the drag's operation
// waits for it (the deferral). A read that fails reports a drop with no items.
winrt::fire_and_forget readDrop(std::shared_ptr<DropHandler> holder, transfer::DataPackageView data, int32_t kind,
                                wf::Point point, mux::DragOperationDeferral deferral) {
    winrt::apartment_context uiThread;
    std::vector<std::string> items;
    try {
        if (kind == ActionUIWinUIDropFiles) {
            auto files = co_await data.GetStorageItemsAsync();
            for (storage::IStorageItem const &item : files) {
                // A virtual item (a phone's photo, a file in a compressed folder) has no path: by its name.
                winrt::hstring path = item.Path();
                items.push_back(winrt::to_string(path.empty() ? item.Name() : path));
            }
        } else if (kind == ActionUIWinUIDropLinks) {
            wf::Uri link = co_await data.GetWebLinkAsync();
            if (link != nullptr) {
                items.push_back(winrt::to_string(link.AbsoluteUri()));
            }
        } else {
            winrt::hstring text = co_await data.GetTextAsync();
            items.push_back(winrt::to_string(text));
        }
    } catch (winrt::hresult_error const &error) {
        fail("drop target read", error);
        items.clear();
    } catch (std::exception const &error) {
        fail("drop target read", error);
        items.clear();
    } catch (...) {
        fail("drop target read", "an unknown C++ exception");
        items.clear();
    }
    // An exception leaving a fire_and_forget ends the process. When the UI thread cannot be reached (it is
    // gone), nothing is completed or reported: both touch XAML.
    bool onUIThread = true;
    try {
        co_await uiThread;
    } catch (...) {
        onUIThread = false;
    }
    if (!onUIThread) {
        co_return;
    }
    try {
        deferral.Complete();
    } catch (winrt::hresult_error const &error) {
        fail("drop target complete", error);
    } catch (...) {
        fail("drop target complete", "an unknown C++ exception");
    }
    report(holder, ActionUIWinUIDropEventDropped, point, items);
}

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

bool actionUIWinUIElementSetDropTarget(ActionUIWinUIObject *element, ActionUIWinUIObject *relativeTo, int32_t kinds,
                                       ActionUIWinUIDropCallback handler, void *context, ActionUIWinUICallback destroyContext) {
    std::shared_ptr<DropHandler> holder;
    bool registered = guarded("element set drop target", [&]() {
        if (handler == nullptr) {
            return fail("element set drop target", "the handler is NULL");
        }
        if ((kinds & (ActionUIWinUIDropText | ActionUIWinUIDropFiles | ActionUIWinUIDropLinks)) == 0) {
            return fail("element set drop target", "no kind of data to take");
        }
        holder = std::make_shared<DropHandler>(handler, context, destroyContext, kinds, currentQueue());
        mux::UIElement target = objectAs<mux::UIElement>(element, L"UIElement");
        // A panel hit-tests only what is drawn in it unless it has a background: its whole area takes drops.
        if (muxc::Panel panel = target.try_as<muxc::Panel>(); panel != nullptr && panel.Background() == nullptr) {
            panel.Background(mux::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
        }
        target.AllowDrop(true);
        // Weakly: the element is usually `relativeTo` or inside it, which would then keep itself alive.
        winrt::weak_ref<mux::UIElement> relative = objectAs<mux::UIElement>(relativeTo, L"UIElement");
        auto pointIn = [relative](mux::DragEventArgs const &arguments) {
            mux::UIElement within = relative.get();
            return within ? arguments.GetPosition(within) : wf::Point{0, 0};
        };
        // Entering and moving: a copy is offered when the data is of a kind taken, so Windows shows the drag
        // as one the element accepts; else nothing is set and Windows shows it refused.
        auto offer = [holder, pointIn](mux::DragEventArgs const &arguments) {
            if (offered(arguments.DataView(), holder->kinds) == 0) {
                return;
            }
            arguments.AcceptedOperation(transfer::DataPackageOperation::Copy);
            // Not on to an element around this one, which may be a drop target of its own.
            arguments.Handled(true);
            if (!holder->targeted) {
                holder->targeted = true;
                report(holder, ActionUIWinUIDropEventEntered, pointIn(arguments));
            }
        };
        // No exception may leave a XAML handler (it would end the program): each is logged instead.
        target.DragEnter([offer](wf::IInspectable const &, mux::DragEventArgs const &arguments) {
            guarded("drop target enter", [&]() { offer(arguments); return true; });
        });
        target.DragOver([offer](wf::IInspectable const &, mux::DragEventArgs const &arguments) {
            guarded("drop target over", [&]() { offer(arguments); return true; });
        });
        // XAML raises DragLeave on each element the drag no longer is over, itself or through a child, without
        // bubbling (as PointerExited): a drag moving onto one of its children raises none on it. One with the
        // point still inside is a real leave too: the drag canceled (Escape) or gone onto a view over it.
        target.DragLeave([holder](wf::IInspectable const &, mux::DragEventArgs const &) {
            if (!holder->targeted) {
                return;
            }
            holder->targeted = false;
            report(holder, ActionUIWinUIDropEventLeft, wf::Point{0, 0});
        });
        target.Drop([holder, pointIn](wf::IInspectable const &, mux::DragEventArgs const &arguments) {
            guarded("drop target drop", [&]() {
                transfer::DataPackageView data = arguments.DataView();
                int32_t kind = offered(data, holder->kinds);
                if (kind == 0) {
                    return true;
                }
                arguments.AcceptedOperation(transfer::DataPackageOperation::Copy);
                arguments.Handled(true);
                wf::Point point = pointIn(arguments);
                if (holder->targeted) {
                    holder->targeted = false;
                    report(holder, ActionUIWinUIDropEventLeft, point);
                }
                readDrop(holder, data, kind, point, arguments.GetDeferral());
                return true;
            });
        });
        return true;
    });
    if (!registered && holder == nullptr && destroyContext != nullptr) {
        destroyContext(context);
    }
    return registered;
}

} // extern "C"
