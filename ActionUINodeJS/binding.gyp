{
  "targets": [{
    "target_name": "actionui",
    "sources": ["src/actionui_node.c"],
    "conditions": [
      ["OS=='mac'", {
        "variables": {
          "fw_dir": "<!(node -p \"process.env.ACTIONUI_FRAMEWORKS_DIR || require('path').resolve('frameworks', 'Release')\")"
        },
        "sources": ["src/actionui_uv_pump_apple.c"],
        "xcode_settings": {
          "MACOSX_DEPLOYMENT_TARGET": "14.6",
          "OTHER_CFLAGS": [
            "-F<(fw_dir)",
            "-mmacosx-version-min=14.6"
          ],
          "OTHER_LDFLAGS": [
            "-F<(fw_dir)",
            "-framework ActionUI",
            "-framework ActionUICAdapter",
            "-framework ActionUIAppKitApplication",
            "-framework ActionUIRemote",
            "-framework ActionUIHostSurface",
            "-framework QuartzCore",
            "-framework Metal",
            "-framework IOSurface",
            "-framework Foundation",
            "-framework SwiftUI",
            "-framework AppKit",
            "-framework AVKit",
            "-framework Charts",
            "-mmacosx-version-min=14.6"
          ]
        }
      }],
      ["OS=='linux'", {
        "variables": {
          "lib_dir": "<!(node -p \"require('path').resolve(process.env.ACTIONUI_LIBRARY_DIR || 'library')\")"
        },
        "sources": ["src/actionui_uv_pump_glib.c"],
        "include_dirs": ["<(lib_dir)/include"],
        "cflags": ["<!@(pkg-config --cflags glib-2.0)"],
        "libraries": [
          "-L<(lib_dir)/lib",
          "-lActionUI",
          "<!@(pkg-config --libs glib-2.0)"
        ],
        "ldflags": ["-Wl,-rpath,'$$ORIGIN'", "-Wl,-z,nodelete"],
        "copies": [{
          "destination": "<(PRODUCT_DIR)",
          "files": [
            "<(lib_dir)/lib/libActionUI.so",
            "<(lib_dir)/LICENSE.txt",
            "<(lib_dir)/LICENSE-MaterialSymbols.txt",
            "<(lib_dir)/LICENSE-FluentSystemIcons.txt",
            "<(lib_dir)/LICENSE-RichText.txt",
            "<(lib_dir)/LICENSE-AsyncImageCache.txt",
            "<(lib_dir)/LICENSE-DiffView.txt",
            "<(lib_dir)/LICENSE-ChatView.txt",
            "<(lib_dir)/LICENSE-Swift.txt"
          ]
        }]
      }],
      ["OS=='win'", {
        "variables": {
          "lib_dir": "<!(node -p \"require('path').resolve(process.env.ACTIONUI_LIBRARY_DIR || 'library')\")"
        },
        "sources": ["src/actionui_uv_pump_windows.c"],
        "include_dirs": ["<(lib_dir)/include"],
        "libraries": ["<(lib_dir)/lib/ActionUI.lib"],
        "msbuild_toolset": "ClangCL",
        "msvs_settings": {
          "VCCLCompilerTool": { "AdditionalOptions": ["/std:c11", "/utf-8"] }
        },
        "copies": [{
          "destination": "<(PRODUCT_DIR)",
          "files": [
            "<!@(node -p \"const p=require('path'),d=p.join(require('path').resolve(process.env.ACTIONUI_LIBRARY_DIR || 'library'),'bin');require('fs').readdirSync(d).filter(f=>f.toLowerCase().endsWith('.dll')).map(f=>p.join(d,f)).join(' ')\")",
            "<(lib_dir)/LICENSE.txt",
            "<(lib_dir)/LICENSE-MaterialSymbols.txt",
            "<(lib_dir)/LICENSE-FluentSystemIcons.txt",
            "<(lib_dir)/LICENSE-WebView2.txt",
            "<(lib_dir)/LICENSE-WindowsAppSDK.txt",
            "<(lib_dir)/LICENSE-CppWinRT.txt",
            "<(lib_dir)/LICENSE-Swift.txt",
            "<(lib_dir)/LICENSE-RichText.txt",
            "<(lib_dir)/LICENSE-AsyncImageCache.txt",
            "<(lib_dir)/LICENSE-DiffView.txt"
          ]
        }]
      }],
      ["OS!='mac' and OS!='linux' and OS!='win'", {
        "actions": [{
          "action_name": "abort",
          "inputs": [],
          "outputs": [],
          "action": ["sh", "-c", "echo 'ERROR: ActionUINodeJS supports macOS, Linux and Windows' >&2; exit 1"]
        }]
      }]
    ]
  }]
}
