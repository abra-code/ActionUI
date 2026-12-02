// Shim/src/Hover.cpp
// Whether the pointer, or a drag, is over an element, told without making the element take the pointer
// (actionUIWinUIElementOnHoverArea, actionUIWinUIElementOnDragInWindow). A panel with no background hit-tests
// only what is drawn in it; giving it a transparent one would make its whole area track the pointer, but
// would also take the clicks meant for what is under its empty part, where SwiftUI's onHover and onDrop
// cover the whole frame and let those clicks through (measured on macOS 27).
//
// So the pointer is followed where it always arrives: at the root of the element's tree, the window's
// content or the child of the open popup the element is in. Each root gets one watch, shared by every
// element watched in it: its pointer moves (also those an element under the pointer handled) ask XAML which
// elements are at the point, invisible ones included (VisualTreeHelper.FindElementsInHostCoordinates), and
// each watched element is over or not. The root gets a transparent background when it has none, so moves
// over empty parts of the window arrive too; it is around everything else in its tree, so it takes no click
// from anything. Its drag events tell when a drag is in the window, for drop targets that should take drops
// in their empty area only then.
//
// An element is watched from its Loaded to its Unloaded, under the root it is in when loaded; leaving the
// tree while over reports leaving. UI thread only.

#include "ShimInternal.h"

#include <algorithm>
#include <memory>
#include <unordered_set>
#include <vector>

#include <winrt/Microsoft.UI.Input.h>  // PointerDeviceType
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>  // Popup
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.UI.h>  // Color

namespace actionui_winui {

namespace {

struct RootWatch;

// One watched element: its handler, what was last reported, and the root it is watched under while loaded.
struct AreaWatch {
    enum class Kind { hover, drag };

    AreaWatch(Kind kind, ActionUIWinUIFlagCallback handler, void *context, ActionUIWinUICallback destroyContext,
              dispatching::DispatcherQueue queue)
        : kind(kind), handler(handler), context(context), destroyContext(destroyContext), queue(std::move(queue)) {}
    AreaWatch(AreaWatch const &) = delete;
    AreaWatch &operator=(AreaWatch const &) = delete;
    ~AreaWatch() {
        if (destroyContext != nullptr) {
            callOnUIThread(queue, destroyContext, context);
        }
    }

    // Reports `value` when it is not what was last reported.
    void set(bool value) {
        if (value == reported) {
            return;
        }
        reported = value;
        handler(context, value);
    }

    Kind kind;
    ActionUIWinUIFlagCallback handler;
    void *context;
    ActionUIWinUICallback destroyContext;
    dispatching::DispatcherQueue queue;
    winrt::weak_ref<mux::UIElement> element;
    std::weak_ptr<RootWatch> root;
    bool reported = false;
};

// A root's watch: the elements watched in its tree, and whether a drag is over it. Held by the root's event
// handlers, so it goes with the root.
struct RootWatch : std::enable_shared_from_this<RootWatch> {
    winrt::weak_ref<mux::UIElement> root;
    std::vector<std::weak_ptr<AreaWatch>> watches;
    bool dragging = false;
    bool takesDrags = false;

    // The live watches (expired ones dropped), kept alive while they are told: a handler may unwatch.
    std::vector<std::shared_ptr<AreaWatch>> live() {
        std::vector<std::shared_ptr<AreaWatch>> result;
        watches.erase(std::remove_if(watches.begin(), watches.end(),
                                     [&](std::weak_ptr<AreaWatch> const &weak) {
                                         std::shared_ptr<AreaWatch> watch = weak.lock();
                                         if (watch == nullptr) {
                                             return true;
                                         }
                                         result.push_back(std::move(watch));
                                         return false;
                                     }),
                      watches.end());
        return result;
    }

    // Each hover watch over or not with the pointer at `point` (window coordinates); not over anything when
    // `point` is null (the pointer left the root).
    void track(wf::Point const *point) {
        std::vector<std::shared_ptr<AreaWatch>> hovers;
        for (std::shared_ptr<AreaWatch> &watch : live()) {
            if (watch->kind == AreaWatch::Kind::hover) {
                hovers.push_back(std::move(watch));
            }
        }
        // A root with drop targets only: no hit test on each move.
        if (hovers.empty()) {
            return;
        }
        mux::UIElement rootElement = root.get();
        std::unordered_set<void *> hits;
        if (point != nullptr && rootElement != nullptr) {
            // Invisible elements too: a panel's empty part, which is not hit-testable, is still in its area.
            for (mux::UIElement const &hit :
                 mux::Media::VisualTreeHelper::FindElementsInHostCoordinates(*point, rootElement, true)) {
                hits.insert(winrt::get_abi(hit));
            }
        }
        for (std::shared_ptr<AreaWatch> const &watch : hovers) {
            mux::UIElement element = watch->element.get();
            bool over = element != nullptr && hits.count(winrt::get_abi(element)) != 0 && takesPointer(element, rootElement);
            watch->set(over);
        }
    }

    // A drag came into the root (true) or ended there (false): each drag watch told.
    void drag(bool inside) {
        if (inside == dragging) {
            return;
        }
        dragging = inside;
        for (std::shared_ptr<AreaWatch> const &watch : live()) {
            if (watch->kind == AreaWatch::Kind::drag) {
                watch->set(inside);
            }
        }
    }

    // Whether `element` takes the pointer as far as its own and its ancestors' IsHitTestVisible say (a hidden
    // element turns it off): FindElementsInHostCoordinates with invisible elements includes those too.
    static bool takesPointer(mux::UIElement const &element, mux::UIElement const &rootElement) {
        mux::DependencyObject current = element;
        for (int depth = 0; current != nullptr && depth < 512; ++depth) {
            if (mux::UIElement typed = current.try_as<mux::UIElement>(); typed != nullptr && !typed.IsHitTestVisible()) {
                return false;
            }
            if (current == rootElement) {
                return true;
            }
            current = mux::Media::VisualTreeHelper::GetParent(current);
        }
        return true;
    }
};

// The roots watched on this thread, weakly: a root's own handlers hold its watch.
std::vector<std::weak_ptr<RootWatch>> &rootWatches() {
    static thread_local std::vector<std::weak_ptr<RootWatch>> watches;
    return watches;
}

// The root of the tree `element` is in now: the child of the open popup it is in, else the window's content
// (else its topmost ancestor); null when it is in no window.
mux::UIElement treeRoot(mux::UIElement const &element) {
    mux::XamlRoot xamlRoot = element.XamlRoot();
    if (xamlRoot == nullptr) {
        return nullptr;
    }
    std::vector<mux::UIElement> popupChildren;
    for (auto const &popup : mux::Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(xamlRoot)) {
        mux::UIElement child = popup.Child();
        if (child != nullptr) {
            popupChildren.push_back(child);
        }
    }
    mux::UIElement content = xamlRoot.Content();
    mux::DependencyObject current = element;
    mux::UIElement topmost{nullptr};
    for (int depth = 0; current != nullptr && depth < 512; ++depth) {
        if (mux::UIElement typed = current.try_as<mux::UIElement>(); typed != nullptr) {
            if (typed == content || std::find(popupChildren.begin(), popupChildren.end(), typed) != popupChildren.end()) {
                return typed;
            }
            topmost = typed;
        }
        current = mux::Media::VisualTreeHelper::GetParent(current);
    }
    return topmost;
}

bool isTouch(mux::Input::PointerRoutedEventArgs const &arguments) {
    return arguments.Pointer().PointerDeviceType() == winrt::Microsoft::UI::Input::PointerDeviceType::Touch;
}

// The watch of `root`, made (its handlers connected) the first time.
std::shared_ptr<RootWatch> watchOf(mux::UIElement const &root) {
    auto &watches = rootWatches();
    watches.erase(std::remove_if(watches.begin(), watches.end(),
                                 [](std::weak_ptr<RootWatch> const &weak) { return weak.expired(); }),
                  watches.end());
    for (std::weak_ptr<RootWatch> const &weak : watches) {
        std::shared_ptr<RootWatch> watch = weak.lock();
        if (watch != nullptr && watch->root.get() == root) {
            return watch;
        }
    }
    auto watch = std::make_shared<RootWatch>();
    watch->root = root;
    // The whole root hit-testable, so moves over the window's empty parts arrive: it is around everything
    // else in its tree, so it takes no click from anything.
    if (muxc::Panel panel = root.try_as<muxc::Panel>(); panel != nullptr && panel.Background() == nullptr) {
        panel.Background(mux::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
    } else if (muxc::Border border = root.try_as<muxc::Border>(); border != nullptr && border.Background() == nullptr) {
        border.Background(mux::Media::SolidColorBrush(winrt::Windows::UI::Color{0, 0, 0, 0}));
    }
    // The handlers hold the watch, the watch holds the root weakly. No exception may leave a XAML handler (it
    // would end the program): each is logged instead.
    auto pointerMoved = mux::Input::PointerEventHandler(
        [watch](wf::IInspectable const &, mux::Input::PointerRoutedEventArgs const &arguments) {
            guarded("hover area move", [&]() {
                if (!isTouch(arguments)) {
                    wf::Point point = arguments.GetCurrentPoint(nullptr).Position();
                    watch->track(&point);
                }
                return true;
            });
        });
    // Handled moves too (handledEventsToo): a control under the pointer may handle them.
    root.AddHandler(mux::UIElement::PointerMovedEvent(), winrt::box_value(pointerMoved), true);
    root.AddHandler(mux::UIElement::PointerEnteredEvent(), winrt::box_value(pointerMoved), true);
    root.AddHandler(mux::UIElement::PointerWheelChangedEvent(), winrt::box_value(pointerMoved), true);
    root.AddHandler(mux::UIElement::PointerExitedEvent(),
                    winrt::box_value(mux::Input::PointerEventHandler(
                        [watch](wf::IInspectable const &, mux::Input::PointerRoutedEventArgs const &arguments) {
                            guarded("hover area exit", [&]() {
                                if (isTouch(arguments)) {
                                    return true;
                                }
                                // The root's own leaving (the pointer out of the window or onto a popup over it)
                                // is over nothing. A child's, should XAML bubble one, is too when its point is
                                // outside the root; else it changes nothing: the move that caused it came here.
                                mux::UIElement rootElement = watch->root.get();
                                if (rootElement == nullptr) {
                                    return true;
                                }
                                wf::Point inRoot = arguments.GetCurrentPoint(rootElement).Position();
                                wf::Numerics::float2 size = rootElement.ActualSize();
                                bool outside = inRoot.X < 0 || inRoot.Y < 0 || inRoot.X >= size.x || inRoot.Y >= size.y;
                                if (arguments.OriginalSource() == rootElement || outside) {
                                    watch->track(nullptr);
                                }
                                return true;
                            });
                        })),
                    true);
    return watch;
}

// Connects the root's drag events the first time a drag watch is under it. The root takes no drop itself
// (it sets no operation), so a drag over its empty parts is shown refused, as before.
void takeDrags(std::shared_ptr<RootWatch> const &watch, mux::UIElement const &root) {
    if (watch->takesDrags) {
        return;
    }
    watch->takesDrags = true;
    root.AllowDrop(true);
    auto entered = mux::DragEventHandler([watch](wf::IInspectable const &, mux::DragEventArgs const &) {
        guarded("drag area enter", [&]() { watch->drag(true); return true; });
    });
    root.AddHandler(mux::UIElement::DragEnterEvent(), winrt::box_value(entered), true);
    root.AddHandler(mux::UIElement::DragOverEvent(), winrt::box_value(entered), true);
    // XAML raises DragLeave on an element the drag is no longer over, without bubbling (Drop.cpp): on the root
    // when the drag left the window or was canceled. A dropped drag ends here too, whoever took it.
    auto ended = mux::DragEventHandler([watch](wf::IInspectable const &, mux::DragEventArgs const &) {
        guarded("drag area end", [&]() { watch->drag(false); return true; });
    });
    root.AddHandler(mux::UIElement::DragLeaveEvent(), winrt::box_value(ended), true);
    root.AddHandler(mux::UIElement::DropEvent(), winrt::box_value(ended), true);
}

// Takes `watch` off the list of the root it was watched under.
void unlist(std::shared_ptr<AreaWatch> const &watch) {
    if (std::shared_ptr<RootWatch> rootWatch = watch->root.lock(); rootWatch != nullptr) {
        auto &list = rootWatch->watches;
        list.erase(std::remove_if(list.begin(), list.end(),
                                  [&](std::weak_ptr<AreaWatch> const &weak) {
                                      std::shared_ptr<AreaWatch> other = weak.lock();
                                      return other == nullptr || other == watch;
                                  }),
                   list.end());
    }
    watch->root.reset();
}

// Watches `watch`'s element under the root it is in now (off the one it was under, when it moved).
void attach(std::shared_ptr<AreaWatch> const &watch) {
    mux::UIElement element = watch->element.get();
    if (element == nullptr) {
        return;
    }
    mux::UIElement root = treeRoot(element);
    if (root == nullptr) {
        return;
    }
    std::shared_ptr<RootWatch> rootWatch = watchOf(root);
    if (watch->kind == AreaWatch::Kind::drag) {
        takeDrags(rootWatch, root);
    }
    if (watch->root.lock() != rootWatch) {
        unlist(watch);
        rootWatch->watches.push_back(watch);
        watch->root = rootWatch;
    }
    if (watch->kind == AreaWatch::Kind::drag) {
        watch->set(rootWatch->dragging);
    }
}

// Stops watching `watch`'s element (it left the tree): leaving reported when it was over.
void detach(std::shared_ptr<AreaWatch> const &watch) {
    unlist(watch);
    watch->set(false);
}

bool watchArea(const char *where, AreaWatch::Kind kind, ActionUIWinUIObject *element, ActionUIWinUIFlagCallback handler,
               void *context, ActionUIWinUICallback destroyContext) {
    std::shared_ptr<AreaWatch> watch;
    bool registered = guarded(where, [&]() {
        if (handler == nullptr) {
            return fail(where, "the handler is NULL");
        }
        mux::FrameworkElement typed = objectAs<mux::FrameworkElement>(element, L"FrameworkElement");
        watch = std::make_shared<AreaWatch>(kind, handler, context, destroyContext, currentQueue());
        watch->element = typed.as<mux::UIElement>();
        // The element's own handlers hold the watch: it goes when the element lets them go.
        typed.Loaded([watch, where](auto &&, auto &&) {
            guarded(where, [&]() { attach(watch); return true; });
        });
        typed.Unloaded([watch, where](auto &&, auto &&) {
            guarded(where, [&]() {
                // Unloaded can come after the next Loaded when the element moves: still in a window, it stays.
                mux::UIElement current = watch->element.get();
                if (current != nullptr && current.as<mux::FrameworkElement>().IsLoaded()) {
                    attach(watch);
                } else {
                    detach(watch);
                }
                return true;
            });
        });
        if (typed.IsLoaded()) {
            attach(watch);
        }
        return true;
    });
    if (!registered && watch == nullptr && destroyContext != nullptr) {
        destroyContext(context);
    }
    return registered;
}

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

bool actionUIWinUIElementOnHoverArea(ActionUIWinUIObject *element, ActionUIWinUIFlagCallback handler, void *context,
                                     ActionUIWinUICallback destroyContext) {
    return watchArea("element on hover area", AreaWatch::Kind::hover, element, handler, context, destroyContext);
}

bool actionUIWinUIElementOnDragInWindow(ActionUIWinUIObject *element, ActionUIWinUIFlagCallback handler, void *context,
                                        ActionUIWinUICallback destroyContext) {
    return watchArea("element on drag in window", AreaWatch::Kind::drag, element, handler, context, destroyContext);
}

} // extern "C"
