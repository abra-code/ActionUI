#!/bin/bash
#
# Xcode's "Build the Rust guest" phase: builds ../rust for the platform and the architectures Xcode is
# building, into $TARGET_TEMP_DIR/rust/libshopping_list.a, which the app target links
# (LIBRARY_SEARCH_PATHS and -lshopping_list in project.yml). Cargo builds only what changed, so the phase
# runs on every build.
#
# Needs Rust (https://rustup.rs) and the targets for what you build:
#   rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin
# (x86_64-apple-ios and x86_64-apple-darwin for an Intel simulator or Mac).

# Where rustup installs cargo (Xcode's search path does not include it).
CARGO="${CARGO_HOME:-$HOME/.cargo}/bin/cargo"
if [ ! -x "$CARGO" ]; then
  echo "error: cargo is not at $CARGO. Install Rust from https://rustup.rs, or set CARGO_HOME" >&2
  exit 1
fi
if [ -z "$SRCROOT" ] || [ -z "$TARGET_TEMP_DIR" ] || [ -z "$PLATFORM_NAME" ] || [ -z "$ARCHS" ]; then
  echo "error: run this from Xcode's build phase (SRCROOT, TARGET_TEMP_DIR, PLATFORM_NAME and ARCHS are not set)" >&2
  exit 1
fi

MANIFEST="$SRCROOT/../rust/Cargo.toml"
# Named here, so a CARGO_TARGET_DIR in the environment does not move the libraries this script collects.
CARGO_TARGET="$SRCROOT/../rust/target"
OUT_DIR="$TARGET_TEMP_DIR/rust"

# Debug builds the dev profile; everything else, release.
PROFILE_FLAG=""
PROFILE_DIR="debug"
if [ "$CONFIGURATION" != "Debug" ]; then
  PROFILE_FLAG="--release"
  PROFILE_DIR="release"
fi

# On macOS the guest feature: the crate then links nothing itself (the app links ActionUI). Implied on iOS.
FEATURES=""
if [ "$PLATFORM_NAME" = "macosx" ]; then
  FEATURES="--features guest"
fi

LIBRARIES=()
for arch in $ARCHS; do
  rust_target=""
  case "$PLATFORM_NAME/$arch" in
    iphoneos/arm64) rust_target="aarch64-apple-ios" ;;
    iphonesimulator/arm64) rust_target="aarch64-apple-ios-sim" ;;
    iphonesimulator/x86_64) rust_target="x86_64-apple-ios" ;;
    macosx/arm64) rust_target="aarch64-apple-darwin" ;;
    macosx/x86_64) rust_target="x86_64-apple-darwin" ;;
  esac
  if [ -z "$rust_target" ]; then
    echo "error: no Rust target for $PLATFORM_NAME $arch" >&2
    exit 1
  fi
  echo "Building the Rust guest for $rust_target ($PROFILE_DIR)"
  # $FEATURES is unquoted on purpose: empty, or two words.
  "$CARGO" build --manifest-path "$MANIFEST" --target "$rust_target" --target-dir "$CARGO_TARGET" $PROFILE_FLAG $FEATURES
  status=$?
  if [ $status -ne 0 ]; then
    echo "error: cargo failed for $rust_target. If the target is missing: rustup target add $rust_target" >&2
    exit 1
  fi
  LIBRARIES+=("$CARGO_TARGET/$rust_target/$PROFILE_DIR/libshopping_list.a")
done

/bin/mkdir -p "$OUT_DIR"
status=$?
if [ $status -ne 0 ]; then
  echo "error: could not make $OUT_DIR" >&2
  exit 1
fi
# One library per architecture, joined into one. It replaces the linked library only when it changed, so an
# unchanged Rust build does not make Xcode link the app again.
LIBRARY="$OUT_DIR/libshopping_list.a"
/usr/bin/lipo -create "${LIBRARIES[@]}" -output "$LIBRARY.new"
status=$?
if [ $status -ne 0 ]; then
  echo "error: lipo could not make $LIBRARY.new from: ${LIBRARIES[*]}" >&2
  exit 1
fi
/usr/bin/cmp -s "$LIBRARY.new" "$LIBRARY"
same=$?
if [ $same -eq 0 ]; then
  /bin/rm -f "$LIBRARY.new"
  exit 0
fi
/bin/mv -f "$LIBRARY.new" "$LIBRARY"
status=$?
if [ $status -ne 0 ]; then
  echo "error: could not move $LIBRARY.new to $LIBRARY" >&2
  exit 1
fi
