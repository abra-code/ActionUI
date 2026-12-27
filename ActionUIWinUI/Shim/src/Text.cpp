// Text.cpp - TextBlock, WinUI's read-only text: a plain text, or runs in inline styles and links (a Text's markdown).

#include "RunStyle.h"

#include <winrt/Windows.UI.Text.h>  // TextDecorations

using namespace actionui_winui;

extern "C" {

ActionUIWinUIObject *actionUIWinUITextBlockCreate(void) {
    return guardedObject("text block create", []() {
        muxc::TextBlock textBlock;
        return toObject(textBlock);
    });
}

bool actionUIWinUITextBlockSetText(ActionUIWinUIObject *textBlock, const char *text) {
    return guarded("text block set text", [&]() {
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock").Text(toHString(text));
        return true;
    });
}

bool actionUIWinUITextBlockSetWraps(ActionUIWinUIObject *textBlock, bool wraps) {
    return guarded("text block set wraps", [&]() {
        // Wrap, not WrapWholeWords: a word that does not fit breaks too, as SwiftUI's Text does.
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock")
            .TextWrapping(wraps ? mux::TextWrapping::Wrap : mux::TextWrapping::NoWrap);
        return true;
    });
}

bool actionUIWinUITextBlockSetTrimmed(ActionUIWinUIObject *textBlock, bool trimmed) {
    return guarded("text block set trimmed", [&]() {
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock")
            .TextTrimming(trimmed ? mux::TextTrimming::CharacterEllipsis : mux::TextTrimming::None);
        return true;
    });
}

bool actionUIWinUITextBlockSetStrikethrough(ActionUIWinUIObject *textBlock, bool strikethrough) {
    return guarded("text block set strikethrough", [&]() {
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock")
            .TextDecorations(strikethrough ? winrt::Windows::UI::Text::TextDecorations::Strikethrough
                                           : winrt::Windows::UI::Text::TextDecorations::None);
        return true;
    });
}

bool actionUIWinUITextBlockSetMaxLines(ActionUIWinUIObject *textBlock, uint32_t lines) {
    return guarded("text block set max lines", [&]() {
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock").MaxLines(static_cast<int32_t>(lines));
        return true;
    });
}

bool actionUIWinUITextBlockSetSelectable(ActionUIWinUIObject *textBlock, bool selectable) {
    return guarded("text block set selectable", [&]() {
        muxc::TextBlock typed = objectAs<muxc::TextBlock>(textBlock, L"TextBlock");
        if (typed.IsTextSelectionEnabled() != selectable) {
            typed.IsTextSelectionEnabled(selectable);
        }
        return true;
    });
}

bool actionUIWinUITextBlockSetAlignment(ActionUIWinUIObject *textBlock, ActionUIWinUITextAlignment alignment) {
    return guarded("text block set alignment", [&]() {
        mux::TextAlignment wanted = alignment == ActionUIWinUITextCenter   ? mux::TextAlignment::Center
                                    : alignment == ActionUIWinUITextTrailing ? mux::TextAlignment::Right
                                                                             : mux::TextAlignment::Left;
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock").TextAlignment(wanted);
        return true;
    });
}

bool actionUIWinUITextBlockClearRuns(ActionUIWinUIObject *textBlock) {
    return guarded("text block clear runs", [&]() {
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock").Inlines().Clear();
        return true;
    });
}

bool actionUIWinUITextBlockAddRun(ActionUIWinUIObject *textBlock, const char *text, uint32_t style) {
    return guarded("text block add run", [&]() {
        winrt::Microsoft::UI::Xaml::Documents::Run run;
        run.Text(toHString(text));
        applyRunStyle(run, style, 0);
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock").Inlines().Append(run);
        return true;
    });
}

bool actionUIWinUITextBlockAddLineBreak(ActionUIWinUIObject *textBlock) {
    return guarded("text block add line break", [&]() {
        objectAs<muxc::TextBlock>(textBlock, L"TextBlock").Inlines().Append(winrt::Microsoft::UI::Xaml::Documents::LineBreak());
        return true;
    });
}

bool actionUIWinUITextBlockAddLink(ActionUIWinUIObject *textBlock, const char *text, uint32_t style,
                                   ActionUIWinUICallback handler, void *context, ActionUIWinUICallback destroyContext) {
    return registerHandler("text block add link", handler, context, destroyContext,
                           [&](std::shared_ptr<EventHandler> const &holder) {
                               muxc::TextBlock typed = objectAs<muxc::TextBlock>(textBlock, L"TextBlock");
                               winrt::Microsoft::UI::Xaml::Documents::Hyperlink link;
                               winrt::Microsoft::UI::Xaml::Documents::Run run;
                               run.Text(toHString(text));
                               // On the run, which takes every style (strikethrough included); the link gives
                               // its color and underline.
                               applyRunStyle(run, style, 0);
                               link.Inlines().Append(run);
                               // The handler decides what opens: no NavigateUri.
                               link.Click([holder](auto &&, auto &&) { holder->fire(); });
                               typed.Inlines().Append(link);
                           });
}

bool actionUIWinUITextBlockAddLinkRun(ActionUIWinUIObject *textBlock, const char *text, uint32_t style) {
    return guarded("text block add link run", [&]() {
        auto inlines = objectAs<muxc::TextBlock>(textBlock, L"TextBlock").Inlines();
        winrt::Microsoft::UI::Xaml::Documents::Hyperlink link =
            inlines.Size() == 0 ? nullptr
                                : inlines.GetAt(inlines.Size() - 1).try_as<winrt::Microsoft::UI::Xaml::Documents::Hyperlink>();
        if (link == nullptr) {
            return fail("text block add link run", "the TextBlock ends with no link");
        }
        winrt::Microsoft::UI::Xaml::Documents::Run run;
        run.Text(toHString(text));
        applyRunStyle(run, style, 0);
        link.Inlines().Append(run);
        return true;
    });
}

bool actionUIWinUITextBlockAddThemeRun(ActionUIWinUIObject *textBlock, const char *text, uint32_t style,
                                       const char *themeBrush) {
    return guarded("text block add theme run", [&]() {
        muxc::TextBlock typed = objectAs<muxc::TextBlock>(textBlock, L"TextBlock");
        winrt::Microsoft::UI::Xaml::Documents::Run run;
        run.Text(toHString(text));
        applyRunStyle(run, style, 0);
        if (themeBrush != nullptr && themeBrush[0] != '\0') {
            // The TextBlock's theme's brush, recolored when the theme changes, as the RichTextBlock's runs.
            run.Foreground(followedThemeColor(typed, toHString(themeBrush)));
        }
        typed.Inlines().Append(run);
        return true;
    });
}

} // extern "C"
