// RunStyle.h - the inline styles of a text run (ActionUIWinUIRunStyle), shared by the TextBlock's runs (Text.cpp,
// Text's markdown) and the RichTextBlock's (RichText.cpp, the RichText add-on).

#pragma once

#include "ShimInternal.h"

#include <winrt/Microsoft.UI.Text.h>
#include <winrt/Microsoft.UI.Xaml.Documents.h>
#include <winrt/Windows.UI.Text.h>

namespace actionui_winui {

// `element` (a Run or a Hyperlink) in `style` (ActionUIWinUIRunStyle flags) at `fontSize` (0: inherited).
inline void applyRunStyle(winrt::Microsoft::UI::Xaml::Documents::TextElement const &element, uint32_t style,
                          double fontSize) {
    if ((style & ActionUIWinUIRunBold) != 0) {
        element.FontWeight(winrt::Microsoft::UI::Text::FontWeights::Bold());
    }
    if ((style & ActionUIWinUIRunItalic) != 0) {
        element.FontStyle(winrt::Windows::UI::Text::FontStyle::Italic);
    }
    using winrt::Windows::UI::Text::TextDecorations;
    TextDecorations decorations = TextDecorations::None;
    if ((style & ActionUIWinUIRunStrikethrough) != 0) {
        decorations = decorations | TextDecorations::Strikethrough;
    }
    if ((style & ActionUIWinUIRunUnderline) != 0) {
        decorations = decorations | TextDecorations::Underline;
    }
    if (decorations != TextDecorations::None) {
        element.TextDecorations(decorations);
    }
    if ((style & ActionUIWinUIRunMonospace) != 0) {
        element.FontFamily(winrt::Microsoft::UI::Xaml::Media::FontFamily(L"Cascadia Mono, Consolas"));
    }
    if (fontSize > 0) {
        element.FontSize(fontSize);
    }
}

} // namespace actionui_winui
