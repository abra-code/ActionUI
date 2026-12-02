// Shim/src/WindowIcon.cpp
// A window's icon from an image file (actionUIWinUIWindowSetIconFile): the small one in its title bar and the
// large one Alt+Tab and the taskbar show (WM_SETICON, ICON_SMALL and ICON_BIG), each made at the size Windows
// asks for at the window's scale (SM_CXSMICON, SM_CXICON), so neither is a scaled copy of the other. An .ico file
// gives the entry of each size it has (LoadImage); another image (PNG, JPEG, BMP, GIF, TIFF: what the Windows
// Imaging Component reads) is scaled to fit the square, centered, its alpha kept. The icons are kept for the
// process's life, one per file and size: a window does not own the icon it is given.

#include "ShimInternal.h"

#pragma comment(lib, "windowscodecs.lib")
#pragma comment(lib, "gdi32.lib")  // CreateDIBSection, CreateBitmap, DeleteObject

#include <algorithm>
#include <map>
#include <string>
#include <utility>
#include <vector>

#include <microsoft.ui.xaml.window.h>  // IWindowNative: the window's HWND
#include <wincodec.h>

namespace actionui_winui {

namespace {

// The icons made, by file and size, for the process's life.
std::map<std::pair<std::wstring, int>, HICON> &madeIcons() {
    static std::map<std::pair<std::wstring, int>, HICON> icons;
    return icons;
}

// The calling thread's last Win32 error as an HRESULT, or `otherwise` when it is 0 (HRESULT_FROM_WIN32(0) is
// S_OK, which would report a failure as a success).
HRESULT lastErrorOr(HRESULT otherwise) {
    DWORD error = GetLastError();
    return error == 0 ? otherwise : HRESULT_FROM_WIN32(error);
}

bool endsWithICO(std::wstring const &path) {
    if (path.size() < 4) {
        return false;
    }
    std::wstring tail = path.substr(path.size() - 4);
    std::transform(tail.begin(), tail.end(), tail.begin(), [](wchar_t c) { return static_cast<wchar_t>(towlower(c)); });
    return tail == L".ico";
}

// The image at `path` drawn into a square of `size` pixels, fit and centered, as an icon; throws on failure.
HICON iconFromImage(std::wstring const &path, int size) {
    winrt::com_ptr<IWICImagingFactory> factory;
    winrt::check_hresult(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(factory.put())));
    winrt::com_ptr<IWICBitmapDecoder> decoder;
    winrt::check_hresult(factory->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnDemand,
                                                            decoder.put()));
    winrt::com_ptr<IWICBitmapFrameDecode> frame;
    winrt::check_hresult(decoder->GetFrame(0, frame.put()));
    UINT width = 0;
    UINT height = 0;
    winrt::check_hresult(frame->GetSize(&width, &height));
    if (width == 0 || height == 0) {
        throw winrt::hresult_error(E_FAIL, L"the image is empty");
    }
    double fit = std::min(static_cast<double>(size) / width, static_cast<double>(size) / height);
    UINT scaledWidth = std::max<UINT>(1, static_cast<UINT>(width * fit + 0.5));
    UINT scaledHeight = std::max<UINT>(1, static_cast<UINT>(height * fit + 0.5));
    winrt::com_ptr<IWICBitmapScaler> scaler;
    winrt::check_hresult(factory->CreateBitmapScaler(scaler.put()));
    winrt::check_hresult(scaler->Initialize(frame.get(), scaledWidth, scaledHeight, WICBitmapInterpolationModeHighQualityCubic));
    winrt::com_ptr<IWICFormatConverter> converter;
    winrt::check_hresult(factory->CreateFormatConverter(converter.put()));
    // Straight (not premultiplied) alpha, as an icon's color bitmap holds it.
    winrt::check_hresult(converter->Initialize(scaler.get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0,
                                               WICBitmapPaletteTypeCustom));
    std::vector<uint8_t> scaled(static_cast<size_t>(scaledWidth) * scaledHeight * 4);
    winrt::check_hresult(converter->CopyPixels(nullptr, scaledWidth * 4, static_cast<UINT>(scaled.size()), scaled.data()));

    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = size;
    info.bmiHeader.biHeight = -size;  // Top-down rows.
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    HBITMAP color = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (color == nullptr || bits == nullptr) {
        throw winrt::hresult_error(E_OUTOFMEMORY, L"the icon's bitmap could not be made");
    }
    // Transparent around the image, which is centered in the square.
    auto *pixels = static_cast<uint8_t *>(bits);
    std::fill(pixels, pixels + static_cast<size_t>(size) * size * 4, uint8_t{0});
    UINT left = (static_cast<UINT>(size) - scaledWidth) / 2;
    UINT top = (static_cast<UINT>(size) - scaledHeight) / 2;
    for (UINT row = 0; row < scaledHeight; ++row) {
        std::copy_n(scaled.data() + static_cast<size_t>(row) * scaledWidth * 4, static_cast<size_t>(scaledWidth) * 4,
                    pixels + (static_cast<size_t>(top + row) * size + left) * 4);
    }
    // The mask is ignored where the color bitmap has alpha, but an icon needs one, and what draws without alpha
    // uses it: set (transparent) where the alpha is 0. CreateBitmap leaves a bitmap made without bits undefined;
    // its rows are WORD aligned.
    size_t maskStride = (static_cast<size_t>(size) + 15) / 16 * 2;
    std::vector<uint8_t> maskBits(maskStride * size, uint8_t{0});
    for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
            if (pixels[(static_cast<size_t>(y) * size + x) * 4 + 3] == 0) {
                maskBits[static_cast<size_t>(y) * maskStride + x / 8] |= static_cast<uint8_t>(0x80 >> (x % 8));
            }
        }
    }
    HBITMAP mask = CreateBitmap(size, size, 1, 1, maskBits.data());
    if (mask == nullptr) {
        DeleteObject(color);
        throw winrt::hresult_error(E_OUTOFMEMORY, L"the icon's mask could not be made");
    }
    ICONINFO iconInfo{};
    iconInfo.fIcon = TRUE;
    iconInfo.hbmColor = color;
    iconInfo.hbmMask = mask;
    HICON icon = CreateIconIndirect(&iconInfo);
    // The icon has its own copies.
    DeleteObject(color);
    DeleteObject(mask);
    if (icon == nullptr) {
        throw winrt::hresult_error(lastErrorOr(E_FAIL), L"the icon could not be made");
    }
    return icon;
}

// The icon of `path` at `size` pixels, made the first time; throws on failure.
HICON iconOf(std::wstring const &path, int size) {
    auto key = std::make_pair(path, size);
    auto found = madeIcons().find(key);
    if (found != madeIcons().end()) {
        return found->second;
    }
    HICON icon = nullptr;
    if (endsWithICO(path)) {
        icon = static_cast<HICON>(LoadImageW(nullptr, path.c_str(), IMAGE_ICON, size, size, LR_LOADFROMFILE));
        if (icon == nullptr) {
            throw winrt::hresult_error(lastErrorOr(E_FAIL), L"the .ico file could not be read");
        }
    } else {
        icon = iconFromImage(path, size);
    }
    madeIcons()[key] = icon;
    return icon;
}

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

bool actionUIWinUIWindowSetIconFile(ActionUIWinUIObject *window, const char *path) {
    return guarded("window set icon file", [&]() {
        mux::Window typed = objectAs<mux::Window>(window, L"Window");
        HWND hwnd = nullptr;
        winrt::check_hresult(typed.as<::IWindowNative>()->get_WindowHandle(&hwnd));
        if (hwnd == nullptr) {
            return fail("window set icon file", "the window has no handle");
        }
        // None: Windows' own icon again (the class's, else the program's).
        if (path == nullptr || path[0] == '\0') {
            SendMessageW(hwnd, WM_SETICON, ICON_SMALL, 0);
            SendMessageW(hwnd, WM_SETICON, ICON_BIG, 0);
            return true;
        }
        std::wstring file{winrt::to_hstring(path)};
        UINT dpi = GetDpiForWindow(hwnd);
        if (dpi == 0) {
            dpi = 96;
        }
        HICON smallIcon = iconOf(file, GetSystemMetricsForDpi(SM_CXSMICON, dpi));
        HICON largeIcon = iconOf(file, GetSystemMetricsForDpi(SM_CXICON, dpi));
        SendMessageW(hwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(smallIcon));
        SendMessageW(hwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(largeIcon));
        return true;
    });
}

} // extern "C"
