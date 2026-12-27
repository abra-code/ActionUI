// Styling.cpp - brushes (backgrounds and foregrounds, from a color or the theme) and fonts, on the
// elements that have them: panels, controls, text blocks; and an element's state: opacity, whether the
// pointer reaches it, whether a control is enabled, whether accessibility tools skip it.

#include "ShimInternal.h"

#include <algorithm>  // find, remove_if
#include <charconv>  // from_chars
#include <cmath>
#include <cstdlib>  // malloc
#include <cstring>
#include <map>
#include <string>
#include <string_view>
#include <utility>   // move
#include <vector>

#include <winrt/Windows.UI.h>
#include <winrt/Windows.UI.Text.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>  // ToolTipService
#include <winrt/Microsoft.UI.Xaml.Input.h>     // KeyboardAccelerator
#include <winrt/Windows.System.h>              // VirtualKey
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.Media.Animation.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.ViewManagement.h>  // AccessibilitySettings: high contrast
#include <winrt/Windows.UI.Xaml.Interop.h>     // xaml_typename

namespace media = winrt::Microsoft::UI::Xaml::Media;
namespace animation = winrt::Microsoft::UI::Xaml::Media::Animation;

using namespace actionui_winui;

namespace {

uint8_t channel(double value) {
    double clamped = std::isfinite(value) ? (value < 0 ? 0.0 : (value > 1 ? 1.0 : value)) : 0.0;
    return static_cast<uint8_t>(clamped * 255.0 + 0.5);
}

} // namespace

// The brush for `color`, or for the theme resource `themeBrush`; nullptr for neither (the
// element's own default). Throws when the theme has no such brush. Shared (ShimInternal.h).
media::Brush actionui_winui::brushFor(const ActionUIWinUIColor *color, const char *themeBrush) {
    if (color != nullptr) {
        return media::SolidColorBrush(winrt::Windows::UI::Color{channel(color->alpha), channel(color->red),
                                                               channel(color->green), channel(color->blue)});
    }
    if (themeBrush == nullptr || themeBrush[0] == '\0') {
        return nullptr;
    }
    winrt::hstring key = toHString(themeBrush);
    wf::IInspectable found{nullptr};
    try {
        found = mux::Application::Current().Resources().Lookup(winrt::box_value(key));
    } catch (winrt::hresult_error const &) {
        throw winrt::hresult_invalid_argument(L"the theme has no resource " + key);
    }
    media::Brush brush = found != nullptr ? found.try_as<media::Brush>() : nullptr;
    if (brush == nullptr) {
        throw winrt::hresult_invalid_argument(L"the theme resource " + key + L" is not a brush");
    }
    return brush;
}

namespace {

// `key` in `dictionary` for the first of the theme dictionaries named `themes` that has it: in its theme
// dictionaries, then in its merged dictionaries (the last merged first, as XAML looks them up), then among its
// own keys; nullptr when none has it. WinUI's own resources (XamlControlsResources) keep each brush's light,
// dark ("Default") and high contrast versions in theme dictionaries.
wf::IInspectable findForTheme(mux::ResourceDictionary const &dictionary, wf::IInspectable const &key,
                              std::vector<winrt::hstring> const &themes, int depth) {
    if (depth > 8) {
        return nullptr;
    }
    wf::Collections::IMap<wf::IInspectable, wf::IInspectable> themeDictionaries = dictionary.ThemeDictionaries();
    for (winrt::hstring const &theme : themes) {
        wf::IInspectable name = winrt::box_value(theme);
        if (!themeDictionaries.HasKey(name)) {
            continue;
        }
        if (mux::ResourceDictionary themed = themeDictionaries.Lookup(name).try_as<mux::ResourceDictionary>(); themed != nullptr) {
            if (wf::IInspectable found = findForTheme(themed, key, themes, depth + 1); found != nullptr) {
                return found;
            }
        }
    }
    wf::Collections::IVector<mux::ResourceDictionary> merged = dictionary.MergedDictionaries();
    for (uint32_t index = merged.Size(); index > 0; index--) {
        if (wf::IInspectable found = findForTheme(merged.GetAt(index - 1), key, themes, depth + 1); found != nullptr) {
            return found;
        }
    }
    return dictionary.HasKey(key) ? dictionary.Lookup(key) : nullptr;
}

// The theme dictionaries `element`'s theme reads, in order: high contrast, dark or light, then "Default" (the
// one XAML falls back to; WinUI's dark one).
std::vector<winrt::hstring> themeNames(mux::FrameworkElement const &element) {
    bool highContrast = false;
    try {
        highContrast = winrt::Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    } catch (winrt::hresult_error const &) {
    }
    if (highContrast) {
        return {L"HighContrast", L"Default"};
    }
    return {element.ActualTheme() == mux::ElementTheme::Dark ? L"Dark" : L"Light", L"Default"};
}

// The theme brushes an element follows, as target, key, target, key... in an attached property of the shim's own: a
// target is a property of the element painted with the brush (followThemeBrush) or a brush of the shim's own given
// the brush's color (followedThemeColor). Never freed: XAML may still read it while the process ends.
mux::DependencyProperty followedThemeBrushes() {
    // In a struct of its own: C++/WinRT's projected types cannot be made with new.
    struct Holder {
        mux::DependencyProperty property;
    };
    static Holder *holder = new Holder{mux::DependencyProperty::RegisterAttached(
        L"ActionUIFollowedThemeBrushes", winrt::xaml_typename<wf::IInspectable>(), winrt::xaml_typename<mux::FrameworkElement>(),
        mux::PropertyMetadata{nullptr})};
    return holder->property;
}

// What `element` follows (followThemeBrush), nullptr when nothing.
wf::Collections::IVector<wf::IInspectable> followedBy(mux::FrameworkElement const &element) {
    wf::IInspectable value = element.GetValue(followedThemeBrushes());
    return value != nullptr ? value.try_as<wf::Collections::IVector<wf::IInspectable>>() : nullptr;
}

// A solid brush's color with the brush's opacity in its alpha.
winrt::Windows::UI::Color colorWithOpacity(media::SolidColorBrush const &brush) {
    winrt::Windows::UI::Color color = brush.Color();
    double opacity = brush.Opacity();
    if (opacity < 1) {
        color.A = static_cast<uint8_t>(std::lround(color.A * (opacity > 0 ? opacity : 0.0)));
    }
    return color;
}

// Paints what `element` follows again, as its theme has it now.
void paintFollowedThemeBrushes(mux::FrameworkElement const &element) {
    wf::Collections::IVector<wf::IInspectable> followed = followedBy(element);
    if (followed == nullptr) {
        return;
    }
    for (uint32_t index = 0; index + 1 < followed.Size(); index += 2) {
        wf::IInspectable target = followed.GetAt(index);
        winrt::hstring key = winrt::unbox_value<winrt::hstring>(followed.GetAt(index + 1));
        if (mux::DependencyProperty property = target.try_as<mux::DependencyProperty>(); property != nullptr) {
            element.SetValue(property, themeBrushFor(element, key));
        } else if (media::SolidColorBrush own = target.try_as<media::SolidColorBrush>(); own != nullptr) {
            if (media::SolidColorBrush now = themeBrushFor(element, key).try_as<media::SolidColorBrush>(); now != nullptr) {
                own.Color(colorWithOpacity(now));
            }
        }
    }
}

// What `element` follows, made (with the handler that paints it again) when it follows nothing yet.
wf::Collections::IVector<wf::IInspectable> followedMadeFor(mux::FrameworkElement const &element) {
    wf::Collections::IVector<wf::IInspectable> followed = followedBy(element);
    if (followed != nullptr) {
        return followed;
    }
    followed = winrt::single_threaded_vector<wf::IInspectable>();
    element.SetValue(followedThemeBrushes(), followed);
    // No capture: the element is the sender, so the handler it holds does not hold it.
    element.ActualThemeChanged([](mux::FrameworkElement const &sender, wf::IInspectable const &) {
        // An event handler must not throw into XAML: a failure is recorded as the last error.
        guarded("following the theme", [&]() {
            paintFollowedThemeBrushes(sender);
            return true;
        });
    });
    return followed;
}

} // namespace

namespace {

// A color with one value in the light theme and another in the dark one (actionUIWinUIAddThemeColors).
struct AddedThemeColor {
    winrt::Windows::UI::Color light;
    winrt::Windows::UI::Color dark;
};

// The colors actionUIWinUIAddThemeColors added, by name. In the shim, not in the application's resources: a
// dictionary with theme dictionaries appended to Application.Resources while a window was open stopped WinUI's own
// theme resources (a control's template brushes, the page and card backgrounds) from following that window's switch
// to dark (measured on Windows 11 with the Windows App SDK 2.7). Main thread; never freed.
std::map<std::wstring, AddedThemeColor> &addedThemeColors() {
    static auto *colors = new std::map<std::wstring, AddedThemeColor>();
    return *colors;
}

// The key of the color a theme brush paints with in WinUI's theme resources: the brush's key without "Brush"
// ("TextFillColorSecondaryBrush" paints "TextFillColorSecondary"), or the page background's color. Empty when the
// key does not end in "Brush".
winrt::hstring colorKeyOf(winrt::hstring const &brushKey) {
    if (brushKey == L"ApplicationPageBackgroundThemeBrush") {
        return L"SolidBackgroundFillColorBase";
    }
    std::wstring_view view = brushKey;
    constexpr std::wstring_view suffix = L"Brush";
    if (view.size() > suffix.size() && view.substr(view.size() - suffix.size()) == suffix) {
        return winrt::hstring(view.substr(0, view.size() - suffix.size()));
    }
    return {};
}

} // namespace

media::Brush actionui_winui::themeBrushFor(mux::FrameworkElement const &element, winrt::hstring const &key) {
    // "<brush>@<opacity>": the brush's color at `opacity` (0...1) of its alpha, in a brush of its own (a translucent
    // named color, "blue.opacity(0.1)", that still follows the theme).
    std::wstring_view whole = key;
    if (size_t at = whole.rfind(L'@'); at != std::wstring_view::npos) {
        // The number as ASCII, read by from_chars: not by the C runtime's locale, which could take "," for the point.
        std::string number;
        for (wchar_t character : whole.substr(at + 1)) {
            number.push_back(character < 0x80 ? static_cast<char>(character) : '?');
        }
        double opacity = 0;
        std::from_chars_result read = std::from_chars(number.data(), number.data() + number.size(), opacity);
        if (number.empty() || read.ec != std::errc() || read.ptr != number.data() + number.size() || !std::isfinite(opacity)) {
            throw winrt::hresult_invalid_argument(L"the theme brush " + key + L" has no opacity after its @");
        }
        media::SolidColorBrush solid = themeBrushFor(element, winrt::hstring(whole.substr(0, at))).try_as<media::SolidColorBrush>();
        if (solid == nullptr) {
            throw winrt::hresult_invalid_argument(L"the theme brush " + key + L" is no plain color, so it takes no opacity");
        }
        winrt::Windows::UI::Color color = colorWithOpacity(solid);
        color.A = static_cast<uint8_t>(std::lround(color.A * std::fmin(std::fmax(opacity, 0.0), 1.0)));
        return media::SolidColorBrush(color);
    }
    mux::ResourceDictionary resources = mux::Application::Current().Resources();
    std::vector<winrt::hstring> themes = themeNames(element);
    // The brush's color as the element's theme has it, in a brush of its own. Looked up from code, a brush in the
    // theme dictionary of a theme other than the app's came back in the app theme's color for most keys (a brush
    // whose color is a StaticResource; measured on Windows 11 with the Windows App SDK 2.7: TextFillColorSecondary,
    // SolidBackgroundFillColorSecondary and the card fills stayed light in a dark subtree, TextFillColorPrimary and
    // the accent did not). A color is a plain value in each theme dictionary.
    if (winrt::hstring colorKey = colorKeyOf(key); !colorKey.empty()) {
        // One of the shim's own (a named color): the light value in the light theme, else the dark one (high
        // contrast too).
        std::map<std::wstring, AddedThemeColor> const &added = addedThemeColors();
        if (auto found = added.find(std::wstring(colorKey)); found != added.end()) {
            return media::SolidColorBrush(themes.front() == L"Light" ? found->second.light : found->second.dark);
        }
        if (wf::IInspectable color = findForTheme(resources, winrt::box_value(colorKey), themes, 0); color != nullptr) {
            if (auto value = color.try_as<winrt::Windows::UI::Color>()) {
                return media::SolidColorBrush(*value);
            }
        }
    }
    wf::IInspectable found = findForTheme(resources, winrt::box_value(key), themes, 0);
    if (found == nullptr) {
        // Not in a theme dictionary the shim can read: the app theme's.
        std::string utf8 = winrt::to_string(key);
        return brushFor(nullptr, utf8.c_str());
    }
    media::Brush brush = found.try_as<media::Brush>();
    if (brush == nullptr) {
        throw winrt::hresult_invalid_argument(L"the theme resource " + key + L" is not a brush");
    }
    return brush;
}

void actionui_winui::followThemeBrush(mux::FrameworkElement const &element, mux::DependencyProperty const &property,
                                      winrt::hstring const &key) {
    wf::Collections::IVector<wf::IInspectable> followed = followedBy(element);
    uint32_t position = UINT32_MAX;
    for (uint32_t index = 0; followed != nullptr && index + 1 < followed.Size(); index += 2) {
        if (followed.GetAt(index) == property) {
            position = index;
            break;
        }
    }
    if (key.empty()) {
        if (position != UINT32_MAX) {
            followed.RemoveAt(position + 1);
            followed.RemoveAt(position);
        }
        return;
    }
    followed = followedMadeFor(element);
    if (position == UINT32_MAX) {
        followed.Append(property);
        followed.Append(winrt::box_value(key));
    } else {
        followed.SetAt(position + 1, winrt::box_value(key));
    }
}

media::Brush actionui_winui::followedThemeColor(mux::FrameworkElement const &element, winrt::hstring const &key) {
    wf::Collections::IVector<wf::IInspectable> followed = followedBy(element);
    for (uint32_t index = 0; followed != nullptr && index + 1 < followed.Size(); index += 2) {
        media::SolidColorBrush own = followed.GetAt(index).try_as<media::SolidColorBrush>();
        if (own != nullptr && winrt::unbox_value<winrt::hstring>(followed.GetAt(index + 1)) == key) {
            return own;
        }
    }
    media::Brush brush = themeBrushFor(element, key);
    media::SolidColorBrush solid = brush.try_as<media::SolidColorBrush>();
    if (solid == nullptr) {
        return brush;
    }
    // A brush of the shim's own even when the theme's brush is solid: recoloring the theme's own would repaint
    // everything else painted with it.
    media::SolidColorBrush own{colorWithOpacity(solid)};
    followed = followedMadeFor(element);
    followed.Append(own);
    followed.Append(winrt::box_value(key));
    return own;
}

namespace {

// A solid brush's color without a running animation's (actionUIWinUIElementAnimateBrush): the color it moves to.
winrt::Windows::UI::Color restingColor(media::SolidColorBrush const &brush) {
    wf::IInspectable base = brush.GetAnimationBaseValue(media::SolidColorBrush::ColorProperty());
    return winrt::unbox_value_or<winrt::Windows::UI::Color>(base, brush.Color());
}

// Whether `current` already paints what `wanted` would (the same solid color, or the same brush). A color
// moving to the wanted one counts as it, so painting it again does not cut its animation short.
bool samePaint(media::Brush const &current, media::Brush const &wanted) {
    if (current == wanted) {
        return true;
    }
    media::SolidColorBrush currentSolid = current != nullptr ? current.try_as<media::SolidColorBrush>() : nullptr;
    media::SolidColorBrush wantedSolid = wanted != nullptr ? wanted.try_as<media::SolidColorBrush>() : nullptr;
    return currentSolid != nullptr && wantedSolid != nullptr && restingColor(currentSolid) == wantedSolid.Color()
        && currentSolid.Opacity() == wantedSolid.Opacity();
}

// The property `property` names on `typed`: a panel's, a control's or a rounded box's background; a text block's,
// a control's or a symbol's (an icon element's) foreground; a shape's fill or stroke. nullptr when it has none,
// with why in `why`.
mux::DependencyProperty brushProperty(mux::UIElement const &typed, ActionUIWinUIBrushProperty property, const char **why) {
    if (property == ActionUIWinUIBrushBackground) {
        if (typed.try_as<muxc::Panel>() != nullptr) {
            return muxc::Panel::BackgroundProperty();
        }
        if (typed.try_as<muxc::Control>() != nullptr) {
            return muxc::Control::BackgroundProperty();
        }
        // A rounded box (actionUIWinUIRoundedBoxCreate), which paints its rounded shape.
        if (typed.try_as<muxc::Border>() != nullptr) {
            return muxc::Border::BackgroundProperty();
        }
        *why = "the element has no background";
        return nullptr;
    }
    if (property == ActionUIWinUIBrushForeground) {
        if (typed.try_as<muxc::TextBlock>() != nullptr) {
            return muxc::TextBlock::ForegroundProperty();
        }
        if (typed.try_as<muxc::Control>() != nullptr) {
            return muxc::Control::ForegroundProperty();
        }
        // A symbol (a PathIcon): without its own, it draws in the inherited text color.
        if (typed.try_as<muxc::IconElement>() != nullptr) {
            return muxc::IconElement::ForegroundProperty();
        }
        *why = "the element has no foreground";
        return nullptr;
    }
    if (property == ActionUIWinUIBrushFill || property == ActionUIWinUIBrushStroke) {
        if (typed.try_as<winrt::Microsoft::UI::Xaml::Shapes::Shape>() == nullptr) {
            *why = "the element is not a shape";
            return nullptr;
        }
        return property == ActionUIWinUIBrushFill ? winrt::Microsoft::UI::Xaml::Shapes::Shape::FillProperty()
                                                  : winrt::Microsoft::UI::Xaml::Shapes::Shape::StrokeProperty();
    }
    *why = "unknown brush property";
    return nullptr;
}

// The brush `property` of `typed` paints with now (nullptr: none, or no such property), as
// actionUIWinUIElementSetBrush finds the property.
media::Brush elementBrush(mux::UIElement const &typed, ActionUIWinUIBrushProperty property) {
    const char *why = nullptr;
    mux::DependencyProperty target = brushProperty(typed, property, &why);
    wf::IInspectable value = target != nullptr ? typed.GetValue(target) : nullptr;
    return value != nullptr ? value.try_as<media::Brush>() : nullptr;
}

} // namespace

// The theme resources a control takes its accent from, and the share of the accent's opacity each
// has (WinUI's accent fills: the default, the secondary at 90 percent when pointed at, the tertiary at
// 80 percent when pressed). Read from microsoft-ui-xaml's theme resources; the disabled ones and the
// text drawn on the accent stay the theme's.
struct AccentKey {
    const wchar_t *key;
    double opacity;
};
const AccentKey accentKeys[] = {
    {L"AccentFillColorDefaultBrush", 1.0}, {L"AccentFillColorSecondaryBrush", 0.9}, {L"AccentFillColorTertiaryBrush", 0.8},
    {L"AccentTextFillColorPrimaryBrush", 1.0}, {L"AccentTextFillColorSecondaryBrush", 0.9}, {L"AccentTextFillColorTertiaryBrush", 0.8},
    {L"ToggleSwitchFillOn", 1.0}, {L"ToggleSwitchFillOnPointerOver", 0.9}, {L"ToggleSwitchFillOnPressed", 0.8},
    {L"ToggleSwitchStrokeOn", 1.0}, {L"ToggleSwitchStrokeOnPointerOver", 0.9}, {L"ToggleSwitchStrokeOnPressed", 0.8},
    {L"CheckBoxCheckBackgroundFillChecked", 1.0}, {L"CheckBoxCheckBackgroundFillCheckedPointerOver", 0.9},
    {L"CheckBoxCheckBackgroundFillCheckedPressed", 0.8},
    {L"CheckBoxCheckBackgroundStrokeChecked", 1.0}, {L"CheckBoxCheckBackgroundStrokeCheckedPointerOver", 0.9},
    {L"CheckBoxCheckBackgroundStrokeCheckedPressed", 0.8},
    {L"CheckBoxCheckBackgroundFillIndeterminate", 1.0}, {L"CheckBoxCheckBackgroundFillIndeterminatePointerOver", 0.9},
    {L"CheckBoxCheckBackgroundFillIndeterminatePressed", 0.8},
    {L"CheckBoxCheckBackgroundStrokeIndeterminate", 1.0}, {L"CheckBoxCheckBackgroundStrokeIndeterminatePointerOver", 0.9},
    {L"CheckBoxCheckBackgroundStrokeIndeterminatePressed", 0.8},
    {L"RadioButtonOuterEllipseCheckedFill", 1.0}, {L"RadioButtonOuterEllipseCheckedFillPointerOver", 0.9},
    {L"RadioButtonOuterEllipseCheckedFillPressed", 0.8},
    {L"RadioButtonOuterEllipseCheckedStroke", 1.0}, {L"RadioButtonOuterEllipseCheckedStrokePointerOver", 0.9},
    {L"RadioButtonOuterEllipseCheckedStrokePressed", 0.8},
    {L"SliderThumbBackground", 1.0}, {L"SliderThumbBackgroundPointerOver", 0.9}, {L"SliderThumbBackgroundPressed", 0.8},
    {L"SliderTrackValueFill", 1.0}, {L"SliderTrackValueFillPointerOver", 0.9}, {L"SliderTrackValueFillPressed", 0.8},
    {L"AccentButtonBackground", 1.0}, {L"AccentButtonBackgroundPointerOver", 0.9}, {L"AccentButtonBackgroundPressed", 0.8},
    {L"HyperlinkButtonForeground", 1.0}, {L"HyperlinkButtonForegroundPointerOver", 0.9}, {L"HyperlinkButtonForegroundPressed", 0.8},
    {L"ProgressBarForeground", 1.0}, {L"ProgressRingForegroundThemeBrush", 1.0},
    {L"SelectorBarItemPillFill", 1.0},
    // A menu Picker's selected item, a List's selection (WinUI keeps it opaque when pointed at and
    // pressed), and the graphical DatePicker's calendar.
    {L"ComboBoxItemPillFillBrush", 1.0},
    {L"ListViewItemSelectionIndicatorBrush", 1.0}, {L"ListViewItemSelectionIndicatorPointerOverBrush", 1.0},
    {L"ListViewItemSelectionIndicatorPressedBrush", 1.0},
    {L"ListViewItemCheckBoxSelectedBrush", 1.0}, {L"ListViewItemCheckBoxSelectedPointerOverBrush", 0.9},
    {L"ListViewItemCheckBoxSelectedPressedBrush", 0.8},
    {L"CalendarViewSelectedBorderBrush", 1.0}, {L"CalendarViewSelectedHoverBorderBrush", 0.9},
    {L"CalendarViewSelectedForeground", 1.0},
    {L"CalendarViewTodayBackground", 1.0}, {L"CalendarViewTodayHoverBackground", 0.9},
    {L"CalendarViewTodayPressedBackground", 0.8},
};

namespace {

// The elements given an accelerator (elementsWithShortcuts), weakly. Main thread; never freed.
std::vector<winrt::weak_ref<mux::UIElement>> &shortcutElements() {
    static auto *elements = new std::vector<winrt::weak_ref<mux::UIElement>>();
    return *elements;
}

} // namespace

std::vector<mux::UIElement> actionui_winui::elementsWithShortcuts() {
    std::vector<mux::UIElement> alive;
    std::vector<winrt::weak_ref<mux::UIElement>> &elements = shortcutElements();
    // The ones gone are dropped as they are found.
    elements.erase(std::remove_if(elements.begin(), elements.end(), [&](winrt::weak_ref<mux::UIElement> const &weak) {
        mux::UIElement element = weak.get();
        if (element == nullptr) {
            return true;
        }
        alive.push_back(element);
        return false;
    }), elements.end());
    return alive;
}

extern "C" {

bool actionUIWinUIElementSetAccent(ActionUIWinUIObject *element, const ActionUIWinUIColor *color) {
    return guarded("element set accent", [&]() {
        mux::FrameworkElement typed = objectAs<mux::FrameworkElement>(element, L"FrameworkElement");
        mux::ResourceDictionary resources = typed.Resources();
        for (AccentKey const &entry : accentKeys) {
            wf::IInspectable key = winrt::box_value(entry.key);
            if (resources.HasKey(key)) {
                resources.Remove(key);
            }
            if (color != nullptr) {
                winrt::Windows::UI::Color value{channel(color->alpha * entry.opacity), channel(color->red),
                                                channel(color->green), channel(color->blue)};
                resources.Insert(key, media::SolidColorBrush(value));
            }
        }
        return true;
    });
}

bool actionUIWinUIElementSetBrush(ActionUIWinUIObject *element, ActionUIWinUIBrushProperty property,
                                  const ActionUIWinUIColor *color, const char *themeBrush) {
    return guarded("element set brush", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        const char *why = nullptr;
        mux::DependencyProperty target = brushProperty(typed, property, &why);
        if (target == nullptr) {
            return fail("element set brush", why);
        }
        // A theme brush as the element's theme has it, followed when that changes (light, dark).
        mux::FrameworkElement framework = typed.try_as<mux::FrameworkElement>();
        bool themed = color == nullptr && themeBrush != nullptr && themeBrush[0] != '\0';
        winrt::hstring key = themed ? toHString(themeBrush) : winrt::hstring{};
        media::Brush wanted = themed && framework != nullptr ? themeBrushFor(framework, key) : brushFor(color, themeBrush);
        bool shape = property == ActionUIWinUIBrushFill || property == ActionUIWinUIBrushStroke;
        if (wanted == nullptr && !shape) {
            // No paint clears the local value: a control's default background and foreground come from its
            // style, which a null local value would hide. A shape has none: it paints nothing.
            typed.ClearValue(target);
        } else if (!samePaint(elementBrush(typed, property), wanted)) {
            typed.SetValue(target, wanted);
        }
        if (framework != nullptr) {
            followThemeBrush(framework, target, key);
        }
        return true;
    });
}

bool actionUIWinUIElementBrushColor(ActionUIWinUIObject *element, ActionUIWinUIBrushProperty property, ActionUIWinUIColor *color) {
    return guarded("element brush color", [&]() {
        if (color == nullptr) {
            return fail("element brush color", "a color to fill is needed");
        }
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        const char *why = nullptr;
        if (brushProperty(typed, property, &why) == nullptr) {
            return fail("element brush color", why);
        }
        media::Brush brush = elementBrush(typed, property);
        media::SolidColorBrush solid = brush != nullptr ? brush.try_as<media::SolidColorBrush>() : nullptr;
        if (solid == nullptr) {
            return fail("element brush color", "the element paints no plain color there");
        }
        winrt::Windows::UI::Color found = restingColor(solid);
        double opacity = solid.Opacity();
        *color = ActionUIWinUIColor{found.R / 255.0, found.G / 255.0, found.B / 255.0,
                                    found.A / 255.0 * (std::isfinite(opacity) ? std::fmin(std::fmax(opacity, 0.0), 1.0) : 1.0)};
        return true;
    });
}

bool actionUIWinUIAddThemeColors(const ActionUIWinUIThemeColor *colors, uint32_t count) {
    return guarded("add theme colors", [&]() {
        if (colors == nullptr && count > 0) {
            return fail("add theme colors", "no colors given");
        }
        auto value = [](ActionUIWinUIColor const &color) {
            return winrt::Windows::UI::Color{channel(color.alpha), channel(color.red), channel(color.green), channel(color.blue)};
        };
        std::map<std::wstring, AddedThemeColor> added;
        for (uint32_t index = 0; index < count; index++) {
            if (colors[index].name == nullptr || colors[index].name[0] == '\0') {
                return fail("add theme colors", "a color has no name");
            }
            added[std::wstring(toHString(colors[index].name))] = AddedThemeColor{value(colors[index].light), value(colors[index].dark)};
        }
        addedThemeColors() = std::move(added);
        return true;
    });
}

bool actionUIWinUIElementAnimateBrush(ActionUIWinUIObject *element, ActionUIWinUIBrushProperty property,
                                      const ActionUIWinUIColor *color, const char *themeBrush, double delay,
                                      double duration, const double *progress, uint32_t count) {
    // The color it paints now, before it changes: an animated one where it is now.
    media::SolidColorBrush before{nullptr};
    bool animates = false;
    winrt::Windows::UI::Color from{};
    // Inside guarded, as every projection call here: a getter can throw too.
    bool read = guarded("element animate brush", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        media::Brush current = elementBrush(typed, property);
        before = current != nullptr ? current.try_as<media::SolidColorBrush>() : nullptr;
        animates = color != nullptr && before != nullptr && progress != nullptr && count >= 2 && std::isfinite(delay)
            && delay >= 0 && std::isfinite(duration) && duration > 0;
        if (animates) {
            from = before.Color();
            // A brush's opacity is part of what it paints (the theme's brushes have none of their own).
            double opacity = before.Opacity();
            from.A = static_cast<uint8_t>(std::lround(from.A * (std::isfinite(opacity) ? std::fmin(std::fmax(opacity, 0.0), 1.0) : 1.0)));
        }
        return true;
    });
    if (!read) {
        return false;
    }
    // The new brush, in the new color: the color it rests at once its animation ends.
    if (!actionUIWinUIElementSetBrush(element, property, color, themeBrush)) {
        return false;
    }
    if (!animates) {
        return true;
    }
    return guarded("element animate brush", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        media::Brush current = elementBrush(typed, property);
        media::SolidColorBrush brush = current != nullptr ? current.try_as<media::SolidColorBrush>() : nullptr;
        // The same color as before: nothing was painted, and nothing moves.
        if (brush == nullptr || brush == before) {
            return true;
        }
        winrt::Windows::UI::Color to = brush.Color();
        if (to == from) {
            return true;
        }
        auto mix = [](uint8_t a, uint8_t b, double share) {
            double value = a + (static_cast<double>(b) - a) * share;
            return static_cast<uint8_t>(std::lround(std::fmin(std::fmax(value, 0.0), 255.0)));
        };
        auto at = [](double seconds) {
            return animation::KeyTimeHelper::FromTimeSpan(
                wf::TimeSpan{static_cast<int64_t>(std::llround(seconds * 10'000'000.0))});
        };
        animation::ColorAnimationUsingKeyFrames frames;
        // Allowed to run on the UI thread, should WinUI not hand a brush's color to the compositor.
        frames.EnableDependentAnimation(true);
        wf::Collections::IVector<animation::ColorKeyFrame> keys = frames.KeyFrames();
        // The old color through the delay.
        animation::DiscreteColorKeyFrame start;
        start.KeyTime(at(0));
        start.Value(from);
        keys.Append(start);
        for (uint32_t index = 0; index < count; ++index) {
            double share = std::isfinite(progress[index]) ? progress[index] : 1.0;
            animation::LinearColorKeyFrame key;
            key.KeyTime(at(delay + duration * index / (count - 1)));
            key.Value(winrt::Windows::UI::Color{mix(from.A, to.A, share), mix(from.R, to.R, share), mix(from.G, to.G, share),
                                                mix(from.B, to.B, share)});
            keys.Append(key);
        }
        animation::Storyboard board;
        animation::Storyboard::SetTarget(frames, brush);
        animation::Storyboard::SetTargetProperty(frames, L"Color");
        board.Children().Append(frames);
        // At the end the brush shows its own color again, the new one.
        board.FillBehavior(animation::FillBehavior::Stop);
        board.Begin();
        return true;
    });
}

bool actionUIWinUIElementSetFont(ActionUIWinUIObject *element, const char *family, double size, int32_t weight) {
    return guarded("element set font", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        muxc::TextBlock text = typed.try_as<muxc::TextBlock>();
        muxc::Control control = text == nullptr ? typed.try_as<muxc::Control>() : nullptr;
        if (text == nullptr && control == nullptr) {
            return fail("element set font", "the element shows no text");
        }
        // Each part: the given value, else the element's default (cleared, so the theme's applies).
        bool hasFamily = family != nullptr && family[0] != '\0';
        bool hasSize = std::isfinite(size) && size > 0;
        bool hasWeight = weight >= 1 && weight <= 999;
        if (text != nullptr) {
            if (hasFamily) {
                text.FontFamily(media::FontFamily(toHString(family)));
            } else {
                text.ClearValue(muxc::TextBlock::FontFamilyProperty());
            }
            if (hasSize) {
                text.FontSize(size);
            } else {
                text.ClearValue(muxc::TextBlock::FontSizeProperty());
            }
            if (hasWeight) {
                text.FontWeight(winrt::Windows::UI::Text::FontWeight{static_cast<uint16_t>(weight)});
            } else {
                text.ClearValue(muxc::TextBlock::FontWeightProperty());
            }
        } else {
            if (hasFamily) {
                control.FontFamily(media::FontFamily(toHString(family)));
            } else {
                control.ClearValue(muxc::Control::FontFamilyProperty());
            }
            if (hasSize) {
                control.FontSize(size);
            } else {
                control.ClearValue(muxc::Control::FontSizeProperty());
            }
            if (hasWeight) {
                control.FontWeight(winrt::Windows::UI::Text::FontWeight{static_cast<uint16_t>(weight)});
            } else {
                control.ClearValue(muxc::Control::FontWeightProperty());
            }
        }
        return true;
    });
}

bool actionUIWinUIElementSetOpacity(ActionUIWinUIObject *element, double opacity) {
    return guarded("element set opacity", [&]() {
        double clamped = std::isfinite(opacity) ? (opacity < 0 ? 0.0 : (opacity > 1 ? 1.0 : opacity)) : 1.0;
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        if (typed.Opacity() != clamped) {
            typed.Opacity(clamped);
        }
        return true;
    });
}

bool actionUIWinUIElementSetZIndex(ActionUIWinUIObject *element, int32_t zIndex) {
    return guarded("element set z-index", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        if (zIndex == 0) {
            typed.ClearValue(muxc::Canvas::ZIndexProperty());
        } else if (muxc::Canvas::GetZIndex(typed) != zIndex) {
            muxc::Canvas::SetZIndex(typed, zIndex);
        }
        return true;
    });
}

bool actionUIWinUIElementSetHitTestVisible(ActionUIWinUIObject *element, bool visible) {
    return guarded("element set hit test visible", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        if (typed.IsHitTestVisible() != visible) {
            typed.IsHitTestVisible(visible);
        }
        return true;
    });
}

bool actionUIWinUIElementIsShown(ActionUIWinUIObject *element) {
    bool shown = false;
    bool read = guarded("element is shown", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        if (typed.XamlRoot() == nullptr || !actionUIWinUIElementIsInWindow(element)) {
            return true;
        }
        mux::DependencyObject current = typed;
        for (int depth = 0; current != nullptr && depth < 512; ++depth) {
            mux::UIElement part = current.try_as<mux::UIElement>();
            if (part != nullptr && part.Visibility() == mux::Visibility::Collapsed) {
                return true;
            }
            current = mux::Media::VisualTreeHelper::GetParent(current);
        }
        shown = true;
        return true;
    });
    return read && shown;
}

bool actionUIWinUIElementIsCollapsed(ActionUIWinUIObject *element) {
    bool collapsed = false;
    bool read = guarded("element is collapsed", [&]() {
        collapsed = objectAs<mux::UIElement>(element, L"UIElement").Visibility() == mux::Visibility::Collapsed;
        return true;
    });
    return read && collapsed;
}

bool actionUIWinUIElementSetCollapsed(ActionUIWinUIObject *element, bool collapsed) {
    return guarded("element set collapsed", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        mux::Visibility wanted = collapsed ? mux::Visibility::Collapsed : mux::Visibility::Visible;
        if (typed.Visibility() != wanted) {
            typed.Visibility(wanted);
        }
        return true;
    });
}

bool actionUIWinUIElementIsEnabled(ActionUIWinUIObject *element) {
    bool enabled = false;
    bool read = guarded("element is enabled", [&]() {
        enabled = objectAs<muxc::Control>(element, L"Control").IsEnabled();
        return true;
    });
    return read && enabled;
}

bool actionUIWinUIElementSetEnabled(ActionUIWinUIObject *element, bool enabled) {
    return guarded("element set enabled", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        // Set even when IsEnabled already reads `enabled`: under a disabled parent control (a
        // ScrollViewer) it reads false whatever the control's own value, which must still become
        // false, or the control comes back enabled with its parent.
        if (muxc::Control control = typed.try_as<muxc::Control>(); control != nullptr) {
            control.IsEnabled(enabled);
        }
        return true;
    });
}

bool actionUIWinUIControlSetPadding(ActionUIWinUIObject *control, double leading, double top, double trailing, double bottom) {
    return guarded("control set padding", [&]() {
        if (!(std::isfinite(leading) && std::isfinite(top) && std::isfinite(trailing) && std::isfinite(bottom) && leading >= 0 &&
              top >= 0 && trailing >= 0 && bottom >= 0)) {
            return fail("control set padding", "a padding is not a number of pixels");
        }
        muxc::Control typed = objectAs<muxc::Control>(control, L"Control");
        mux::Thickness wanted{leading, top, trailing, bottom};
        mux::Thickness shown = typed.Padding();
        if (shown.Left != wanted.Left || shown.Top != wanted.Top || shown.Right != wanted.Right || shown.Bottom != wanted.Bottom) {
            typed.Padding(wanted);
        }
        return true;
    });
}

bool actionUIWinUIElementSetAccessibilityHidden(ActionUIWinUIObject *element, bool hidden) {
    return guarded("element set accessibility hidden", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        mux::Automation::Peers::AccessibilityView view =
            hidden ? mux::Automation::Peers::AccessibilityView::Raw : mux::Automation::Peers::AccessibilityView::Content;
        if (mux::Automation::AutomationProperties::GetAccessibilityView(typed) != view) {
            mux::Automation::AutomationProperties::SetAccessibilityView(typed, view);
        }
        return true;
    });
}

bool actionUIWinUIElementSetAccessibleName(ActionUIWinUIObject *element, const char *name) {
    return guarded("element set accessible name", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        winrt::hstring wanted = name != nullptr ? toHString(name) : winrt::hstring{};
        if (mux::Automation::AutomationProperties::GetName(typed) != wanted) {
            mux::Automation::AutomationProperties::SetName(typed, wanted);
        }
        return true;
    });
}

bool actionUIWinUIElementSetAccessibilityHint(ActionUIWinUIObject *element, const char *hint) {
    return guarded("element set accessibility hint", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        winrt::hstring wanted = hint != nullptr ? toHString(hint) : winrt::hstring{};
        if (mux::Automation::AutomationProperties::GetHelpText(typed) != wanted) {
            mux::Automation::AutomationProperties::SetHelpText(typed, wanted);
        }
        return true;
    });
}

bool actionUIWinUIElementSetAccessibilityIdentifier(ActionUIWinUIObject *element, const char *identifier) {
    return guarded("element set accessibility identifier", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        winrt::hstring wanted = identifier != nullptr ? toHString(identifier) : winrt::hstring{};
        if (mux::Automation::AutomationProperties::GetAutomationId(typed) != wanted) {
            mux::Automation::AutomationProperties::SetAutomationId(typed, wanted);
        }
        return true;
    });
}

bool actionUIWinUIElementSetToolTip(ActionUIWinUIObject *element, const char *text) {
    return guarded("element set tool tip", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        if (text == nullptr || text[0] == '\0') {
            typed.ClearValue(muxc::ToolTipService::ToolTipProperty());
        } else {
            // A ToolTip, not the text alone: Hover.cpp holds it back while a disabled control inside shows its own.
            muxc::ToolTip toolTip;
            toolTip.Content(winrt::box_value(toHString(text)));
            muxc::ToolTipService::SetToolTip(typed, toolTip);
        }
        return true;
    });
}

bool actionUIWinUIElementSetKeyboardShortcut(ActionUIWinUIObject *element, int32_t key, uint32_t modifiers,
                                             const char *text) {
    return guarded("element set keyboard shortcut", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        // ActionUI's only: the element's accelerators are the one this sets.
        typed.KeyboardAccelerators().Clear();
        if (key == 0) {
            typed.ClearValue(mux::Automation::AutomationProperties::AcceleratorKeyProperty());
            return true;
        }
        // A Button's or a switch's automation peer reports only this property as its accelerator key.
        mux::Automation::AutomationProperties::SetAcceleratorKey(typed, text != nullptr ? toHString(text) : winrt::hstring{});
        mux::Input::KeyboardAccelerator accelerator;
        accelerator.Key(static_cast<winrt::Windows::System::VirtualKey>(key));
        accelerator.Modifiers(static_cast<winrt::Windows::System::VirtualKeyModifiers>(modifiers));
        typed.KeyboardAccelerators().Append(accelerator);
        std::vector<mux::UIElement> known = elementsWithShortcuts();
        if (std::find(known.begin(), known.end(), typed) == known.end()) {
            shortcutElements().push_back(winrt::make_weak(typed));
        }
        // A menu item shows its shortcut beside its title already: no tooltip repeating it.
        if (typed.try_as<muxc::MenuFlyoutItemBase>() != nullptr) {
            typed.KeyboardAcceleratorPlacementMode(mux::Input::KeyboardAcceleratorPlacementMode::Hidden);
        }
        return true;
    });
}

char *actionUIWinUIElementCopyAutomationText(ActionUIWinUIObject *element, ActionUIWinUIAutomationText which) {
    char *copy = nullptr;
    guarded("element copy automation text", [&]() {
        mux::UIElement typed = objectAs<mux::UIElement>(element, L"UIElement");
        mux::Automation::Peers::AutomationPeer peer =
            mux::Automation::Peers::FrameworkElementAutomationPeer::CreatePeerForElement(typed);
        if (peer == nullptr) {
            return fail("element copy automation text", "the element has no automation peer");
        }
        winrt::hstring text;
        switch (which) {
        case ActionUIWinUIAutomationName:
            text = peer.GetName();
            break;
        case ActionUIWinUIAutomationHelpText:
            text = peer.GetHelpText();
            break;
        case ActionUIWinUIAutomationIdentifier:
            text = peer.GetAutomationId();
            break;
        case ActionUIWinUIAutomationAcceleratorKey:
            text = peer.GetAcceleratorKey();
            break;
        default:
            return fail("element copy automation text", "unknown automation text");
        }
        std::string utf8 = winrt::to_string(text);
        copy = static_cast<char *>(malloc(utf8.size() + 1));
        if (copy == nullptr) {
            return fail("element copy automation text", "out of memory");
        }
        memcpy(copy, utf8.data(), utf8.size() + 1);
        return true;
    });
    return copy;
}

bool actionUIWinUIControlSetJoined(ActionUIWinUIObject *control, bool first, bool last) {
    return guarded("control set joined", [&]() {
        muxc::Control typed = objectAs<muxc::Control>(control, L"Control");
        // The theme's radius and border, else WinUI's defaults (4 and 1).
        mux::CornerRadius radius{4, 4, 4, 4};
        mux::Thickness border{1, 1, 1, 1};
        try {
            mux::ResourceDictionary resources = mux::Application::Current().Resources();
            if (auto found = resources.Lookup(winrt::box_value(L"ControlCornerRadius")).try_as<mux::CornerRadius>()) {
                radius = *found;
            }
            if (auto found = resources.Lookup(winrt::box_value(L"ButtonBorderThemeThickness")).try_as<mux::Thickness>()) {
                border = *found;
            }
        } catch (winrt::hresult_error const &) {
        }
        mux::CornerRadius corners{first ? radius.TopLeft : 0, last ? radius.TopRight : 0, last ? radius.BottomRight : 0,
                                  first ? radius.BottomLeft : 0};
        mux::Thickness edges{first ? border.Left : 0, border.Top, border.Right, border.Bottom};
        typed.CornerRadius(corners);
        typed.BorderThickness(edges);
        return true;
    });
}

} // extern "C"
