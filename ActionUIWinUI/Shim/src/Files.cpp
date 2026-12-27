// Shim/src/Files.cpp
// What Windows says about a file by its name, without opening it (its kind and its icon, from the type its extension
// has), and opening a file in the user's app for it.

#include "ShimInternal.h"

#pragma comment(lib, "shlwapi.lib")
#pragma comment(lib, "windowscodecs.lib")

#include <algorithm>
#include <cwchar>
#include <string>
#include <vector>

#include <commctrl.h>  // what commoncontrols.h needs
#include <commoncontrols.h>  // IImageList
#include <shellapi.h>
#include <shlwapi.h>
#include <wincodec.h>

#include <winrt/Windows.Storage.h>
#include <winrt/Windows.System.h>

namespace actionui_winui {

namespace {

// `text` as a new UTF-8 string for actionUIWinUIFreeString.
char *copyString(wchar_t const *text) {
    std::string utf8 = winrt::to_string(text);
    char *copy = static_cast<char *>(malloc(utf8.size() + 1));
    if (copy == nullptr) {
        throw std::bad_alloc();
    }
    std::memcpy(copy, utf8.c_str(), utf8.size() + 1);
    return copy;
}

// The type of a file named `name`, from its extension alone.
SHFILEINFOW typeInfo(const char *name, UINT flags) {
    SHFILEINFOW info{};
    winrt::hstring text = toHString(name);
    if (text.empty() || SHGetFileInfoW(text.c_str(), FILE_ATTRIBUTE_NORMAL, &info, sizeof(info), flags | SHGFI_USEFILEATTRIBUTES) == 0) {
        throw winrt::hresult_error(E_FAIL, L"Windows knows no type for the name");
    }
    return info;
}

struct Pixels {
    UINT width = 0;
    UINT height = 0;
    std::vector<uint8_t> bytes;

    // Whether anything is drawn right of or below the top left quarter.
    bool fillsItsBox() const {
        for (UINT y = 0; y < height; y++) {
            for (UINT x = y < height / 2 ? width / 2 : 0; x < width; x++) {
                if (bytes[(static_cast<size_t>(y) * width + x) * 4 + 3] != 0) {
                    return true;
                }
            }
        }
        return false;
    }
};

// Icon `index` of the system's image list of `size` (SHIL_...), as premultiplied BGRA.
Pixels iconPixels(int index, int size) {
    winrt::com_ptr<IImageList> list;
    winrt::check_hresult(SHGetImageList(size, IID_PPV_ARGS(list.put())));
    HICON icon = nullptr;
    winrt::check_hresult(list->GetIcon(index, ILD_TRANSPARENT, &icon));
    struct IconOwner {
        HICON icon;
        ~IconOwner() { DestroyIcon(icon); }
    } owner{icon};
    winrt::com_ptr<IWICImagingFactory> factory;
    winrt::check_hresult(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(factory.put())));
    winrt::com_ptr<IWICBitmap> bitmap;
    winrt::check_hresult(factory->CreateBitmapFromHICON(icon, bitmap.put()));
    winrt::com_ptr<IWICFormatConverter> converter;
    winrt::check_hresult(factory->CreateFormatConverter(converter.put()));
    winrt::check_hresult(converter->Initialize(bitmap.get(), GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr, 0,
                                               WICBitmapPaletteTypeCustom));
    Pixels pixels;
    winrt::check_hresult(converter->GetSize(&pixels.width, &pixels.height));
    pixels.bytes.resize(static_cast<size_t>(pixels.width) * pixels.height * 4);
    winrt::check_hresult(converter->CopyPixels(nullptr, pixels.width * 4, static_cast<UINT>(pixels.bytes.size()), pixels.bytes.data()));
    return pixels;
}

// Types that run what is in the file and that Windows' own list (AssocIsDangerous) lacks, as the programs that run them
// are often installed: installers and packages, scripts, add-ins, and files that start a program or a connection.
constexpr wchar_t const *programTypes[] = {
    L".ahk", L".application", L".appinstaller", L".appx", L".appxbundle", L".au3", L".cab", L".deskthemepack", L".diagcab",
    L".diagcfg", L".diagpkg", L".ica", L".jar", L".jnlp", L".job", L".msix", L".msixbundle", L".php", L".py", L".pyc", L".pyw",
    L".pyz", L".pyzw", L".rb", L".rdp", L".search-ms", L".searchconnector-ms", L".sh", L".themepack", L".vsix", L".vsto", L".wcx",
    L".wll", L".wsb", L".xbap", L".xll",
};

// Whether opening the file at `path` can run what is in it, by its type: Windows' list, the types that a command line runs
// without their extension (PATHEXT), and the list above.
bool isProgram(std::wstring path) {
    // The name that Windows opens: whole, without the dots and spaces that it drops at the end, and long.
    std::vector<wchar_t> buffer(32768);
    DWORD length = GetFullPathNameW(path.c_str(), static_cast<DWORD>(buffer.size()), buffer.data(), nullptr);
    if (length == 0 || length >= buffer.size()) {
        return true;
    }
    path.assign(buffer.data(), length);
    length = GetLongPathNameW(path.c_str(), buffer.data(), static_cast<DWORD>(buffer.size()));
    if (length > 0 && length < buffer.size()) {
        path.assign(buffer.data(), length);
    }
    size_t separator = path.find_last_of(L"\\/");
    std::wstring name = separator == std::wstring::npos ? path : path.substr(separator + 1);
    // A stream of a file ("run.bat::$DATA").
    if (name.find(L':') != std::wstring::npos) {
        return true;
    }
    size_t dot = name.find_last_of(L'.');
    if (dot == std::wstring::npos) {
        // Without a type, Windows asks for the app.
        return false;
    }
    std::wstring type = name.substr(dot);
    if (AssocIsDangerous(type.c_str())) {
        return true;
    }
    for (wchar_t const *each : programTypes) {
        if (_wcsicmp(type.c_str(), each) == 0) {
            return true;
        }
    }
    length = GetEnvironmentVariableW(L"PATHEXT", buffer.data(), static_cast<DWORD>(buffer.size()));
    std::wstring types = length < buffer.size() ? std::wstring(buffer.data(), length) : std::wstring();
    for (size_t start = 0; start < types.size();) {
        size_t end = std::min(types.find(L';', start), types.size());
        if (_wcsicmp(type.c_str(), types.substr(start, end - start).c_str()) == 0) {
            return true;
        }
        start = end + 1;
    }
    return false;
}

winrt::fire_and_forget openFile(winrt::hstring path) {
    // Not out of the coroutine: an exception leaving a fire_and_forget one ends the process.
    try {
        auto file = co_await winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(path);
        // By the file that Windows found too. The Launcher refuses programs only to an app in a sandbox.
        if (isProgram(std::wstring(file.Path()))) {
            fail("open file", "the file is a program");
            co_return;
        }
        bool opened = co_await winrt::Windows::System::Launcher::LaunchFileAsync(file);
        if (!opened) {
            fail("open file", "Windows did not open the file");
        }
    } catch (winrt::hresult_error const &error) {
        fail("open file", error);
    } catch (...) {
        fail("open file", "an unknown C++ exception");
    }
}

} // namespace

} // namespace actionui_winui

using namespace actionui_winui;

extern "C" {

char *actionUIWinUICopyFileKind(const char *name) {
    char *copy = nullptr;
    guarded("file kind", [&]() {
        copy = copyString(typeInfo(name, SHGFI_TYPENAME).szTypeName);
        return true;
    });
    return copy;
}

char *actionUIWinUICopyByteSize(int64_t bytes) {
    char *copy = nullptr;
    guarded("byte size", [&]() {
        wchar_t text[64] = L"";
        if (StrFormatByteSizeW(bytes, text, ARRAYSIZE(text)) == nullptr) {
            return fail("byte size", "Windows wrote no text");
        }
        copy = copyString(text);
        return true;
    });
    return copy;
}

bool actionUIWinUIImageShowFileIcon(ActionUIWinUIObject *image, const char *name, bool *large) {
    return guarded("image show file icon", [&]() {
        int index = typeInfo(name, SHGFI_SYSICONINDEX).iIcon;
        Pixels pixels = iconPixels(index, SHIL_JUMBO);
        // A type without a large icon has its small one in the corner of an empty large one.
        bool isLarge = pixels.fillsItsBox();
        if (!isLarge) {
            pixels = iconPixels(index, SHIL_EXTRALARGE);
        }
        if (large != nullptr) {
            *large = isLarge;
        }
        return actionUIWinUIImageShowPixels(image, pixels.width, pixels.height, pixels.bytes.data());
    });
}

bool actionUIWinUIFileIsProgram(const char *path) {
    // An error counts as a program, which is not opened.
    bool program = true;
    guarded("file is program", [&]() {
        program = isProgram(std::wstring(toHString(path)));
        return true;
    });
    return program;
}

bool actionUIWinUIOpenFile(const char *path) {
    return guarded("open file", [&]() {
        std::wstring text(toHString(path));
        if (text.empty()) {
            return fail("open file", "there is no path");
        }
        // Windows' file functions here take no slashes.
        std::replace(text.begin(), text.end(), L'/', L'\\');
        if (isProgram(text)) {
            return fail("open file", "the file is a program");
        }
        openFile(winrt::hstring(text));
        return true;
    });
}

} // extern "C"
