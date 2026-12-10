#!/bin/bash
#
# release-macos.sh - build, sign, notarize and package ActionUI's macOS release.
#
# It archives the shipped macOS products, stages them into ActionUI-Demo_<version>/ alongside a freshly
# built agent skill, signs everything with a Developer ID, zips, notarizes, staples, and verifies. The
# browser demo is staged beside that folder, not in it, and zipped on its own. Without the signing steps
# (build skill assemble web zip) it makes the same release unsigned, as the Release workflow does: nothing in it is specific to one machine or one developer, and
# the signing identity and the notary profile are given to it (--identity, --notary-profile, or the
# environment), for instance by a script of your own that calls this one.
#
# Shipped products
#   ActionUISwiftTestApp   the element demo app                 (ActionUI.xcodeproj)
#   ActionUIAddOnTestApp   the add-on demo app - NEW in 0.7      (Add-ons/ActionUIAddOnTestApp)
#   ActionUIViewer         the JSON preview CLI (a bare binary)  (Apps/ActionUIViewer)
#   actionui-verify        the JSON verifier CLI - NEW in 0.11   (Apps/ActionUIVerifier, a SwiftPM package)
#                          with ActionUI_ActionUIVerifier.bundle beside it: its schemas, the add-ons' included
#   Skill/                 the agent skill, all three flavors    (Skill/build_skill.py)
#
# Shipped on its own, not in the macOS zip
#   ActionUIWeb/           the browser demo + renderer - NEW in 0.7: ActionUIWeb-Web_<version>.zip, ready to
#                          upload to a web host
#
# Requirements
#   - Xcode + command line tools
#   - for the sign step: a "Developer ID Application" identity in the keychain, given with --identity
#     (its name or its team ID)
#   - for the notarize step: a notarytool keychain profile, given with --notary-profile, stored once with:
#       xcrun notarytool store-credentials <profile> \
#           --apple-id <id> --team-id <team id> --password <app-specific-password>
#   - network at build time: the add-on packages resolve ChatView / RichText / AsyncImageCache
#     from GitHub, so a fully offline machine cannot build the viewer or the add-on test app.
#
# Style: no `set -e` anywhere. Every command runs on its own line, its status is captured, and the
# failure is reported with the command that produced it - see run_step() below.

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)

DIST_ROOT="${ACTIONUI_DIST_ROOT:-$REPO_ROOT/.build/release-macos}"
# Needed only by the steps that sign (sign) and notarize (notarize); empty: none.
IDENTITY="${ACTIONUI_SIGN_IDENTITY:-}"
NOTARY_PROFILE="${ACTIONUI_NOTARY_PROFILE:-}"
PYTHON3="${ACTIONUI_PYTHON3:-/usr/bin/python3}"
# The apps have shipped with com.apple.security.automation.apple-events since 0.1.
ENTITLEMENTS="${ACTIONUI_ENTITLEMENTS:-$SCRIPT_DIR/release-macos.entitlements}"
# Where the web demo is reachable once uploaded. Empty by default so a release never ships a link
# to a page that may not exist yet; pass --web-url once the upload location is settled.
WEB_URL="${ACTIONUI_WEB_URL:-}"

# The add-on demo app and the web demo both ship from 0.7 onward; earlier releases predate the
# add-on architecture and the browser renderer.
ADDON_APP_FROM="0.7"
WEB_DEMO_FROM="0.7"
# The verifier ships from 0.11 onward (built from Apps/ActionUIVerifier, a SwiftPM package).
VERIFIER_FROM="0.11"

VERSION=""
DRY_RUN="no"
FORCE="no"
WITH_ADDON="auto"
WITH_WEB="auto"
WITH_VERIFIER="auto"
STEPS=""

ALL_STEPS="build skill assemble web sign zip notarize staple verify"

# -- plumbing --------------------------------------------------------------------------------------

say() {
    printf '\n\033[1m==> %s\033[0m\n' "$*"
}

info() {
    printf '    %s\n' "$*"
}

warn() {
    printf '\033[33mwarning:\033[0m %s\n' "$*" >&2
}

die() {
    printf '\033[31merror:\033[0m %s\n' "$*" >&2
    exit 1
}

# Run a command whose failure must abort the release, or just print it under --dry-run.
#
# This is what replaces `set -e`: the status is captured and checked, and a failure names the exact
# command that failed instead of the shell vanishing without a word. Use it for commands whose
# OUTPUT does not matter; when the output matters, capture it into a variable at the call site and
# check the status there.
run_step() {
    if [ "$DRY_RUN" = "yes" ]; then
        printf '    [dry-run] %s\n' "$*"
        return 0
    fi
    "$@"
    local status=$?
    if [ $status -ne 0 ]; then
        die "command failed (status $status): $*"
    fi
    return 0
}

# Strip what must never ship: Finder droppings, agent-tooling scratch directories, and the
# quarantine/provenance xattrs that would otherwise be sealed into a signature or the zip.
scrub_dir() {
    local dir="$1"
    run_step /usr/bin/find "$dir" -name '.DS_Store' -delete
    run_step /usr/bin/find "$dir" -name '.claude' -type d -prune -exec /bin/rm -rf {} +
    run_step /usr/bin/xattr -cr "$dir"
}

usage() {
    /bin/cat <<'EOF'
release-macos.sh - build, sign, notarize and package ActionUI's macOS release.

Usage:
  Scripts/release-macos.sh [options] <version> [step ...]

Steps (run in this order; "all" is the default):
  build      xcodebuild archive each app and the viewer, swift build the verifier, into <version>/archives/
  skill      Skill/build_skill.py - regenerate Skill/dist/{claude,capable,lite}
  assemble   stage <version>/ActionUI-Demo_<version>/ from the archives + the skill
  web        stage the ActionUIWeb demo into the payload and emit the upload zip
  sign       sign the apps (their nested code first) and the CLI (hardened runtime, secure timestamp)
  zip        ditto the staging folder into ActionUI-Demo_<version>.zip
  notarize   xcrun notarytool submit --wait, dumping the notary log on rejection
  staple     xcrun stapler staple each .app, then rebuild the zip so it ships stapled
  verify     codesign --verify, stapler validate, spctl assessment

Options:
  -n, --dry-run            print what would run; write nothing
  -f, --force              re-archive even when <version>/archives/<name>.xcarchive exists
      --with-addon-app     force-include ActionUIAddOnTestApp (default: version >= 0.7)
      --without-addon-app  exclude ActionUIAddOnTestApp
      --with-web           force-include the ActionUIWeb demo (default: version >= 0.7)
      --without-web        exclude the ActionUIWeb demo
      --web-url <url>      live demo URL, linked from the staged web landing page
      --identity <id>      signing identity, for sign (no default)
      --entitlements <f>   entitlements plist for the apps ("none" to sign without)
      --dist-root <dir>    output root (default: .build/release-macos in the repository)
      --notary-profile <p> notarytool keychain profile, for notarize (no default)
  -h, --help               this help

Examples:
  Scripts/release-macos.sh --identity "Developer ID Application: ..." --notary-profile <p> 0.9.0
                                                    # everything, end to end
  Scripts/release-macos.sh 0.9.0 build skill assemble web zip   # unsigned, as the Release workflow
  Scripts/release-macos.sh 0.9.0 build              # archive only
  Scripts/release-macos.sh --identity <id> 0.9.0 assemble web sign zip
  Scripts/release-macos.sh --notary-profile <p> 0.9.0 notarize staple   # resume after a submission
  Scripts/release-macos.sh --dry-run 0.9.0          # see the whole plan first

Environment: ACTIONUI_DIST_ROOT, ACTIONUI_SIGN_IDENTITY, ACTIONUI_NOTARY_PROFILE,
             ACTIONUI_ENTITLEMENTS, ACTIONUI_WEB_URL,
             ACTIONUI_PYTHON3
EOF
    exit 1
}

# Echoes "yes" when version $1 >= version $2 (dot-separated numeric), "no" otherwise. Returns the
# answer on stdout rather than as an exit status, so callers capture it and branch on the value
# instead of running this in an `if` line.
version_at_least() {
    local lowest=$(printf '%s\n%s\n' "$2" "$1" | /usr/bin/sort -t. -k1,1n -k2,2n -k3,3n | /usr/bin/head -1)
    if [ "$lowest" = "$2" ]; then
        printf 'yes'
    else
        printf 'no'
    fi
}

# -- arguments -------------------------------------------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            ;;
        -n|--dry-run)
            DRY_RUN="yes"
            ;;
        -f|--force)
            FORCE="yes"
            ;;
        --with-addon-app)
            WITH_ADDON="yes"
            ;;
        --without-addon-app)
            WITH_ADDON="no"
            ;;
        --with-web)
            WITH_WEB="yes"
            ;;
        --without-web)
            WITH_WEB="no"
            ;;
        --web-url)
            shift
            WEB_URL="${1:-}"
            ;;
        --identity)
            shift
            IDENTITY="${1:-}"
            ;;
        --entitlements)
            shift
            ENTITLEMENTS="${1:-}"
            ;;
        --dist-root)
            shift
            DIST_ROOT="${1:-}"
            ;;
        --notary-profile)
            shift
            NOTARY_PROFILE="${1:-}"
            ;;
        -*)
            die "unknown option: $1"
            ;;
        build|skill|assemble|web|sign|zip|notarize|staple|verify)
            STEPS="$STEPS $1"
            ;;
        all)
            STEPS="$STEPS $ALL_STEPS"
            ;;
        *)
            if [ -z "$VERSION" ]; then
                VERSION="$1"
            else
                die "unexpected argument: $1 (version is already $VERSION)"
            fi
            ;;
    esac
    shift
done

if [ -z "$VERSION" ]; then
    usage
fi
if [ -z "$STEPS" ]; then
    STEPS="$ALL_STEPS"
fi
# A release is built from the version the code states (ActionUIVersion.swift and the manifests
# Scripts/set-version.sh keeps equal to it), so a build never says another version than its name.
# Checked only when the build step runs: notarizing or verifying an older version's archives works
# after the code has moved on.
case " $STEPS " in
    *" build "*)
        "$SCRIPT_DIR/set-version.sh" --check > /dev/null
        check_status=$?
        code_version=$(/usr/bin/sed -n 's/.*public static let string = "\([^"]*\)".*/\1/p' "$REPO_ROOT/ActionUI/Core/Common/ActionUIVersion.swift")
        if [ "$check_status" -ne 0 ]; then
            die "the files stating ActionUI's version disagree (Scripts/set-version.sh --check lists them)"
        fi
        if [ "$code_version" != "$VERSION" ]; then
            die "the code is version $code_version, not $VERSION: run Scripts/set-version.sh $VERSION and commit first"
        fi
        ;;
esac

if [ "$WITH_ADDON" = "auto" ]; then
    WITH_ADDON=$(version_at_least "$VERSION" "$ADDON_APP_FROM")
fi
if [ "$WITH_WEB" = "auto" ]; then
    WITH_WEB=$(version_at_least "$VERSION" "$WEB_DEMO_FROM")
fi
if [ "$WITH_VERIFIER" = "auto" ]; then
    WITH_VERIFIER=$(version_at_least "$VERSION" "$VERIFIER_FROM")
fi

VER_DIR="$DIST_ROOT/$VERSION"
ARCHIVE_DIR="$VER_DIR/archives"
LOG_DIR="$VER_DIR/logs"
STAGE_NAME="ActionUI-Demo_$VERSION"
STAGE_DIR="$VER_DIR/$STAGE_NAME"
ZIP_PATH="$VER_DIR/$STAGE_NAME.zip"
# Beside the macOS payload, not in it: the web demo ships only in its own zip.
WEB_DIR="$VER_DIR/ActionUIWeb"
WEB_ZIP="$VER_DIR/ActionUIWeb-Web_$VERSION.zip"

# Pure `case` on a string - no tool runs here, so this is safe to use as an `if` condition.
has_step() {
    case " $STEPS " in
        *" $1 "*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# -- the product table -----------------------------------------------------------------------------
#
# One line per product: <name>|<project path relative to the repo root>|<scheme>|<app|tool>, or
# <name>|<SwiftPM package folder>|<executable product>|swiftpm for a command line tool built with swift build
# (with its resource bundles beside it, where the tool's Bundle.module finds them).
# Bash 3.2 has no associative arrays, so this stays a plain list, read with a herestring (NOT a
# pipe) so the loop body runs in this shell and `die` can abort the script.

products() {
    echo "ActionUISwiftTestApp|ActionUI.xcodeproj|ActionUISwiftTestApp|app"
    if [ "$WITH_ADDON" = "yes" ]; then
        echo "ActionUIAddOnTestApp|Add-ons/ActionUIAddOnTestApp/ActionUIAddOnTestApp.xcodeproj|ActionUIAddOnTestApp|app"
    fi
    echo "ActionUIViewer|Apps/ActionUIViewer/ActionUIViewer.xcodeproj|ActionUIViewer|tool"
    if [ "$WITH_VERIFIER" = "yes" ]; then
        echo "actionui-verify|Apps/ActionUIVerifier|actionui-verify|swiftpm"
    fi
}

# Where the build step leaves the products of SwiftPM tool $1 (the tool and its resource bundles), for
# the assemble step to stage.
swiftpm_products() {
    printf '%s' "$ARCHIVE_DIR/$1.products"
}

# The resource bundles built with SwiftPM tool $1, by name, one per line (none: nothing).
swiftpm_bundles() {
    local _products="$(swiftpm_products "$1")"
    local _bundle
    for _bundle in "$_products"/*.bundle; do
        if [ -d "$_bundle" ]; then
            printf '%s\n' "${_bundle##*/}"
        fi
    done
    return 0
}

field() {
    printf '%s' "$1" | /usr/bin/cut -d'|' -f"$2"
}

# Locate a built product inside an .xcarchive, echoing its path (empty when not found). Apps land in
# Products/Applications and command line tools in Products/usr/local/bin, but INSTALL_PATH can move
# a tool, so fall back to a search.
archive_product() {
    local archive="$1"
    local name="$2"
    local kind="$3"

    if [ "$kind" = "app" ]; then
        local bundled="$archive/Products/Applications/$name.app"
        if [ -d "$bundled" ]; then
            printf '%s' "$bundled"
            return 0
        fi
        local searched=$(/usr/bin/find "$archive/Products" -maxdepth 3 -name "$name.app" -type d 2>/dev/null | /usr/bin/head -1)
        printf '%s' "$searched"
        return 0
    fi

    local installed="$archive/Products/usr/local/bin/$name"
    if [ -f "$installed" ]; then
        printf '%s' "$installed"
        return 0
    fi
    local searched=$(/usr/bin/find "$archive/Products" -maxdepth 5 -name "$name" -type f -perm -u+x 2>/dev/null | /usr/bin/head -1)
    printf '%s' "$searched"
    return 0
}

# Where the archive of product $1 keeps the Swift packages it was built with (xcodebuild's
# -clonedSourcePackagesDirPath): beside the archive, so the licenses of the packages linked into it can
# be read from the revisions it used.
product_packages() {
    printf '%s' "$ARCHIVE_DIR/$1.packages"
}

# Copies the license of every Swift package checked out for product $1 (name, project) into the staged
# folder as LICENSE-<package>.txt. A product whose project pins packages but has no checkouts was archived
# before the build kept them: the script stops and asks for --force. A SwiftPM tool (kind $3 swiftpm) pins
# its packages in its package folder's Package.resolved, and its build's scratch folder is product_packages,
# so its checkouts are found at the same place.
stage_package_licenses() {
    local _name="$1"
    local _project="$2"
    local _kind="$3"
    local _resolved="$REPO_ROOT/$_project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    if [ "$_kind" = "swiftpm" ]; then
        _resolved="$REPO_ROOT/$_project/Package.resolved"
    fi
    local _checkouts="$(product_packages "$_name")/checkouts"
    if [ ! -f "$_resolved" ]; then
        return 0
    fi
    local _pins
    _pins="$(/usr/bin/jq -r '.pins | length' "$_resolved")"
    local _jq_status=$?
    if [ $_jq_status -ne 0 ] || [ -z "$_pins" ]; then
        die "$_name: could not read the package pins in $_resolved"
    fi
    if [ "$_pins" = "0" ]; then
        return 0
    fi
    if [ ! -d "$_checkouts" ]; then
        die "$_name: no package checkouts at $_checkouts (archived before the build kept them) - rebuild with --force"
    fi
    local _package
    for _package in "$_checkouts"/*; do
        if [ ! -d "$_package" ]; then
            continue
        fi
        local _license=""
        local _candidate
        for _candidate in LICENSE LICENSE.txt LICENSE.md; do
            if [ -z "$_license" ] && [ -f "$_package/$_candidate" ]; then
                _license="$_package/$_candidate"
            fi
        done
        if [ -z "$_license" ]; then
            die "$_name: the package ${_package##*/} has no LICENSE file in $_package"
        fi
        # Several products link the same packages (the viewer and the add-on demo app share
        # AsyncImageCache, ChatView, DiffView and RichText), so a license may be staged already.
        # SwiftPM checkouts are read-only and cp keeps the mode, so a second cp onto the first copy
        # failed with "Permission denied". The same text is staged once; a different text (two pins of
        # one package) is staged beside it under the product's name, so neither notice is dropped.
        local _staged="$STAGE_DIR/LICENSE-${_package##*/}.txt"
        if [ -f "$_staged" ]; then
            /usr/bin/cmp -s "$_license" "$_staged"
            local _cmp_status=$?
            if [ $_cmp_status -eq 0 ]; then
                continue
            fi
            _staged="$STAGE_DIR/LICENSE-${_package##*/}-$_name.txt"
            warn "$_name: ${_package##*/}'s license differs from the one staged for another product; staging it as ${_staged##*/}"
        fi
        run_step /bin/cp "$_license" "$_staged"
        run_step /bin/chmod 0644 "$_staged"
    done
    return 0
}

# -- steps -----------------------------------------------------------------------------------------

# Builds SwiftPM tool $1 (package folder $2, executable product $3) for release, universal, logging to $4,
# and copies it with the resource bundles beside it into swiftpm_products. SwiftPM's scratch folder is
# product_packages, where stage_package_licenses reads the checkouts. The linker's ad hoc signature only:
# the sign step signs it with the Developer ID.
build_swiftpm_tool() {
    local _name="$1"
    local _package="$REPO_ROOT/$2"
    local _product="$3"
    local _log="$4"
    local _out="$(swiftpm_products "$_name")"
    local _scratch="$(product_packages "$_name")"

    if [ -d "$_out" ] && [ "$FORCE" != "yes" ]; then
        info "$_name: built products exist, skipping (--force to rebuild)"
        return 0
    fi
    info "$_name -> ${_out#$DIST_ROOT/}"
    if [ "$DRY_RUN" = "yes" ]; then
        info "[dry-run] /usr/bin/xcrun swift build -c release --arch arm64 --arch x86_64 --package-path $2 --product $_product --scratch-path $_scratch"
        return 0
    fi
    run_step /bin/rm -rf "$_out" "$_scratch"

    /usr/bin/xcrun swift build -c release --arch arm64 --arch x86_64 --package-path "$_package" \
        --product "$_product" --scratch-path "$_scratch" > "$_log" 2>&1
    local _build_status=$?
    if [ $_build_status -ne 0 ]; then
        /usr/bin/tail -40 "$_log" >&2
        die "$_name: swift build failed (status $_build_status, full log: $_log)"
    fi
    local _bin
    _bin=$(/usr/bin/xcrun swift build -c release --arch arm64 --arch x86_64 --package-path "$_package" \
        --product "$_product" --scratch-path "$_scratch" --show-bin-path 2>> "$_log")
    local _bin_status=$?
    if [ $_bin_status -ne 0 ] || [ ! -f "$_bin/$_product" ]; then
        die "$_name: built, but no $_product in ${_bin:-the products folder} (status $_bin_status, log: $_log)"
    fi
    local _archs
    _archs=$(/usr/bin/lipo -archs "$_bin/$_product")
    local _lipo_status=$?
    local _universal="yes"
    case " $_archs " in
        *" arm64 "*) ;;
        *) _universal="no" ;;
    esac
    case " $_archs " in
        *" x86_64 "*) ;;
        *) _universal="no" ;;
    esac
    if [ "$_universal" != "yes" ]; then
        die "$_name: $_bin/$_product is not universal (arm64 + x86_64): '$_archs' (lipo status $_lipo_status)"
    fi

    run_step /bin/mkdir -p "$_out"
    run_step /bin/cp "$_bin/$_product" "$_out/$_name"
    local _bundle
    for _bundle in "$_bin"/*.bundle; do
        if [ -d "$_bundle" ]; then
            run_step /bin/cp -R "$_bundle" "$_out/"
        fi
    done
    return 0
}

# Puts every add-on's schemas into the staged verifier's bundle, at Schemas/add-ons/<AddOn>/, where the
# verifier finds them (as the Linux and Windows packages place them in share/actionui/schemas/add-ons):
# otherwise only the ActionUI checkout it was built from has them. Then runs the staged tool on the
# demo apps' documents, so a tool that cannot find its bundle or rejects a shipped document stops the release.
stage_verifier_add_on_schemas() {
    local _tool="$STAGE_DIR/actionui-verify"
    local _schemas="$STAGE_DIR/ActionUI_ActionUIVerifier.bundle/Contents/Resources/Schemas"
    if [ ! -x "$_tool" ] || [ ! -d "$_schemas" ]; then
        die "actionui-verify: not staged with its schemas at $_schemas"
    fi
    info "actionui-verify: add-on schemas"
    local _folder
    for _folder in "$REPO_ROOT"/Add-ons/*/Schemas; do
        if [ ! -d "$_folder" ]; then
            continue
        fi
        local _add_on="${_folder%/Schemas}"
        _add_on="${_add_on##*/}"
        local _schema
        for _schema in "$_folder"/*.json; do
            # An add-on with no schemas leaves the pattern as it is, naming no file.
            if [ -f "$_schema" ]; then
                run_step /bin/mkdir -p "$_schemas/add-ons/$_add_on"
                run_step /bin/cp "$_schema" "$_schemas/add-ons/$_add_on/"
            fi
        done
    done

    # Twice. As a user runs it, which proves the tool finds its bundle; but built from this checkout, it
    # also reads the checkout's Add-ons/*/Schemas, so a schema missing from the bundle would not show.
    # Then with --schemas on the staged folder, which reads only the schemas that ship.
    info "actionui-verify: checking the demo apps' documents with the staged tool"
    check_demo_documents_with_verifier "with its bundle"
    check_demo_documents_with_verifier "with the shipped schemas only" --schemas "$_schemas"
    return 0
}

# Runs the staged verifier, with its options $2..., on the demo apps' documents, and stops the release
# when it fails ($1 says how it was run).
check_demo_documents_with_verifier() {
    local _how="$1"
    shift
    local _output
    _output=$("$STAGE_DIR/actionui-verify" "$@" "$REPO_ROOT/ActionUISwiftTestApp/Resources/" \
        "$REPO_ROOT/Add-ons/ActionUIAddOnTestApp/Resources/" 2>&1)
    local _verify_status=$?
    if [ $_verify_status -ne 0 ]; then
        printf '%s\n' "$_output" | /usr/bin/grep -v '^\[OK\]' >&2
        die "actionui-verify: the staged tool failed on the demo documents $_how (status $_verify_status)"
    fi
    return 0
}

step_build() {
    say "Archiving products (Release, universal arm64 + x86_64)"
    run_step /bin/mkdir -p "$ARCHIVE_DIR" "$LOG_DIR"

    local line=""
    while IFS= read -r line; do
        local name=$(field "$line" 1)
        local project=$(field "$line" 2)
        local scheme=$(field "$line" 3)
        local kind=$(field "$line" 4)
        local archive="$ARCHIVE_DIR/$name.xcarchive"
        local log="$LOG_DIR/$name-archive.log"

        if [ ! -e "$REPO_ROOT/$project" ]; then
            die "missing project: $project (run xcodegen generate in its directory?)"
        fi

        if [ "$kind" = "swiftpm" ]; then
            build_swiftpm_tool "$name" "$project" "$scheme" "$LOG_DIR/$name-build.log"
            continue
        fi

        if [ -d "$archive" ] && [ "$FORCE" != "yes" ]; then
            info "$name: archive exists, skipping (--force to rebuild)"
            continue
        fi

        info "$name -> ${archive#$DIST_ROOT/}"
        run_step /bin/rm -rf "$archive"

        # Signing is deliberately OFF here - every product is deep-signed with the Developer ID in
        # the `sign` step. That also re-signs the ad-hoc identity the add-on test app's project.yml
        # bakes in for local runs, and keeps archiving independent of each project's automatic
        # signing state.
        if [ "$DRY_RUN" = "yes" ]; then
            info "[dry-run] /usr/bin/xcodebuild archive -project $project -scheme $scheme -archivePath $archive"
            continue
        fi

        /usr/bin/xcodebuild archive \
            -project "$REPO_ROOT/$project" \
            -scheme "$scheme" \
            -configuration Release \
            -destination 'generic/platform=macOS' \
            -archivePath "$archive" \
            -clonedSourcePackagesDirPath "$(product_packages "$name")" \
            ARCHS="arm64 x86_64" \
            ONLY_ACTIVE_ARCH=NO \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            CODE_SIGN_IDENTITY="" \
            > "$log" 2>&1
        local archive_status=$?
        if [ $archive_status -ne 0 ]; then
            /usr/bin/tail -40 "$log" >&2
            die "$name: archive failed (status $archive_status, full log: $log)"
        fi

        local built=$(archive_product "$archive" "$name" "$kind")
        if [ -z "$built" ]; then
            die "$name: archived, but no $kind product under $archive/Products"
        fi
    done <<< "$(products)"
}

step_skill() {
    say "Building the agent skill (all flavors)"
    if [ ! -f "$REPO_ROOT/Skill/build_skill.py" ]; then
        die "missing Skill/build_skill.py"
    fi
    if [ ! -x "$PYTHON3" ]; then
        die "python3 not found at $PYTHON3 (override with ACTIONUI_PYTHON3)"
    fi
    run_step "$PYTHON3" "$REPO_ROOT/Skill/build_skill.py"

    if [ "$DRY_RUN" = "yes" ]; then
        return 0
    fi

    # build_skill.py also regenerates the COMMITTED Skill/SKILL.md. If that comes out different, the
    # checked-in skill was stale - worth committing before the release is tagged.
    /usr/bin/git -C "$REPO_ROOT" rev-parse --git-dir > /dev/null 2>&1
    local in_git=$?
    if [ $in_git -ne 0 ]; then
        return 0
    fi
    /usr/bin/git -C "$REPO_ROOT" diff --quiet -- Skill/SKILL.md
    local skill_clean=$?
    if [ $skill_clean -ne 0 ]; then
        warn "Skill/SKILL.md changed - the committed skill was out of date; commit it before tagging $VERSION"
    fi
    return 0
}

# The distribution's Skill/README.rtf is hand-authored and lives only in the release folders (it is
# not in the repo). Echo the newest copy to carry forward, or nothing when there is none.
find_skill_readme() {
    local pinned="$DIST_ROOT/Skill-README.rtf"
    if [ -f "$pinned" ]; then
        printf '%s' "$pinned"
        return 0
    fi
    local previous=$(/bin/ls -t "$DIST_ROOT"/*/ActionUI-Demo_*/Skill/README.rtf 2>/dev/null | /usr/bin/head -1)
    printf '%s' "$previous"
    return 0
}

step_assemble() {
    say "Staging $STAGE_NAME"
    run_step /bin/rm -rf "$STAGE_DIR"
    run_step /bin/mkdir -p "$STAGE_DIR"

    local line=""
    while IFS= read -r line; do
        local name=$(field "$line" 1)
        local kind=$(field "$line" 4)
        local archive="$ARCHIVE_DIR/$name.xcarchive"

        if [ "$DRY_RUN" = "yes" ]; then
            info "[dry-run] stage $name"
            continue
        fi

        if [ "$kind" = "swiftpm" ]; then
            local built="$(swiftpm_products "$name")"
            if [ ! -f "$built/$name" ]; then
                die "$name: not built at $built - run the build step first"
            fi
            info "$name <- ${built#$ARCHIVE_DIR/}"
            run_step /bin/cp -R "$built/." "$STAGE_DIR/"
            stage_package_licenses "$name" "$(field "$line" 2)" "$kind"
            continue
        fi

        if [ ! -d "$archive" ]; then
            die "$name: no archive at $archive - run the build step first"
        fi
        local src=$(archive_product "$archive" "$name" "$kind")
        if [ -z "$src" ]; then
            die "$name: no product inside $archive"
        fi
        info "$name <- ${src#$ARCHIVE_DIR/}"
        run_step /bin/cp -R "$src" "$STAGE_DIR/"
        stage_package_licenses "$name" "$(field "$line" 2)"
    done <<< "$(products)"

    if [ "$WITH_VERIFIER" = "yes" ] && [ "$DRY_RUN" != "yes" ]; then
        stage_verifier_add_on_schemas
    fi

    # ActionUI's license, beside the licenses of the packages the apps link (stage_package_licenses).
    # The Swift runtime is the system's on macOS, so it needs no notice here.
    run_step /bin/cp "$REPO_ROOT/LICENSE.txt" "$STAGE_DIR/LICENSE.txt"

    info "Skill"
    if [ ! -d "$REPO_ROOT/Skill/dist" ] && [ "$DRY_RUN" != "yes" ]; then
        die "Skill/dist missing - run the skill step first"
    fi
    run_step /bin/mkdir -p "$STAGE_DIR/Skill"
    run_step /bin/cp -R "$REPO_ROOT/Skill/dist" "$STAGE_DIR/Skill/dist"
    run_step /bin/cp "$REPO_ROOT/Skill/install_skill.py" "$STAGE_DIR/Skill/install_skill.py"

    local readme=$(find_skill_readme)
    if [ -n "$readme" ]; then
        info "Skill/README.rtf <- $readme"
        run_step /bin/cp "$readme" "$STAGE_DIR/Skill/README.rtf"
    else
        warn "no Skill/README.rtf found - keep a copy at $DIST_ROOT/Skill-README.rtf to carry it forward"
    fi

    # Seed the release notes NEXT TO the payload, not inside it (matching previous releases). Never
    # overwrite - once seeded the notes are edited by hand.
    local notes_src="$REPO_ROOT/Private/Release_Notes_v$VERSION.md"
    local notes_dst="$VER_DIR/Release notes.md"
    if [ -f "$notes_src" ] && [ ! -f "$notes_dst" ] && [ ! -f "$VER_DIR/Release notes.txt" ]; then
        info "Release notes <- ${notes_src#$REPO_ROOT/}"
        run_step /bin/cp "$notes_src" "$notes_dst"
    fi

    # 0.6 shipped several .DS_Store files this way.
    scrub_dir "$STAGE_DIR"

    if [ "$DRY_RUN" != "yes" ]; then
        info "staged:"
        /bin/ls -1 "$STAGE_DIR" | /usr/bin/sed 's/^/      /'
    fi
    return 0
}

# Writes the web root's landing page. Over HTTP it jumps straight to the demo; opened from the
# unzipped archive (file://) it does NOT redirect, because ES modules and fetch are blocked on
# file:// and the demo would just fail silently - so it explains how to serve it instead.
write_web_landing_page() {
    local target="$1"

    /bin/cat > "$target" <<'HTML_HEAD'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>ActionUIWeb Demo</title>
<style>
    body { font: 15px/1.6 -apple-system, system-ui, sans-serif; max-width: 42rem; margin: 4rem auto; padding: 0 1.5rem; }
    code, pre { font-family: ui-monospace, Menlo, monospace; }
    pre { background: rgba(127,127,127,.12); padding: .75rem 1rem; border-radius: 6px; overflow-x: auto; }
    @media (prefers-color-scheme: dark) { body { background: #1c1c1e; color: #e8e8ea; } }
</style>
<script>
    // Served over HTTP: go straight to the demo. From file:// stay here - ES modules and fetch
    // are blocked on file://, so the demo cannot run and the instructions below are the point.
    if (location.protocol !== "file:") {
        location.replace("demo/");
    }
</script>
</head>
<body>
<h1>ActionUIWeb Demo</h1>
<p>The demo needs to be served over HTTP - browsers block ES modules and <code>fetch</code> on
<code>file://</code>, so opening <code>demo/index.html</code> directly will not work.</p>
<p>From this folder:</p>
<pre>python3 -m http.server 8080 --protocol HTTP/1.1</pre>
<p>then open <a href="http://localhost:8080/demo/">http://localhost:8080/demo/</a>.</p>
HTML_HEAD
    local head_status=$?
    if [ $head_status -ne 0 ]; then
        return $head_status
    fi

    if [ -n "$WEB_URL" ]; then
        printf '<p>Or use the hosted copy: <a href="%s">%s</a>.</p>\n' "$WEB_URL" "$WEB_URL" >> "$target"
        local link_status=$?
        if [ $link_status -ne 0 ]; then
            return $link_status
        fi
    fi

    /bin/cat >> "$target" <<'HTML_TAIL'
<p>Icons come from the Material Symbols web font, loaded from Google Fonts - with no network
connection the glyphs fall back to their text names. See <code>README.md</code> for the details.</p>
</body>
</html>
HTML_TAIL
    return $?
}

step_web() {
    if [ "$WITH_WEB" != "yes" ]; then
        return 0
    fi
    say "Staging the ActionUIWeb demo"
    if [ ! -d "$REPO_ROOT/ActionUIWeb" ]; then
        die "missing ActionUIWeb"
    fi

    run_step /bin/rm -rf "$WEB_DIR"
    run_step /bin/mkdir -p "$WEB_DIR"

    # The whole renderer plus the demo, minus the development-only bits. demo/ resolves ../src,
    # ../providers and ../theme.css, and src/Helpers resolves ../../assets/symbols - so those five
    # have to keep their relative positions at the web root. Everything is relative, which is what
    # lets the same tree serve from any URL prefix (a subdirectory of a domain included).
    run_step /usr/bin/rsync -a \
        --exclude '.DS_Store' \
        --exclude '.claude/' \
        --exclude '.git*' \
        --exclude 'test/' \
        --exclude 'scripts/' \
        --exclude 'node_modules/' \
        --exclude 'package.json' \
        "$REPO_ROOT/ActionUIWeb/" "$WEB_DIR/"
    # ActionUI's license. The Fluent symbol font, when it was made (scripts/make-symbol-fonts.sh), brought
    # its own in assets/licenses with the rsync above; the Material Symbols font and the map libraries
    # are loaded from their own servers, not shipped.
    run_step /bin/cp "$REPO_ROOT/LICENSE.txt" "$WEB_DIR/LICENSE.txt"

    if [ "$DRY_RUN" = "yes" ]; then
        info "[dry-run] write $WEB_DIR/index.html (landing page)"
    else
        write_web_landing_page "$WEB_DIR/index.html"
        local page_status=$?
        if [ $page_status -ne 0 ]; then
            die "could not write the web landing page (status $page_status): $WEB_DIR/index.html"
        fi
        info "index.html landing page (live link: ${WEB_URL:-none})"
    fi

    scrub_dir "$WEB_DIR"

    # Zipped on its own: what gets uploaded to the web host. The macOS zip does not carry it.
    say "Packing the web upload bundle"
    run_step /bin/rm -f "$WEB_ZIP"
    run_step /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$WEB_DIR" "$WEB_ZIP"

    if [ "$DRY_RUN" != "yes" ]; then
        local tree_size=$(/usr/bin/du -sh "$WEB_DIR" | /usr/bin/awk '{print $1}')
        info "$tree_size tree -> $WEB_ZIP"
        info "upload the ActionUIWeb/ folder from that zip; the demo entry point is <prefix>/demo/"
    fi
    return 0
}

# Signs the code nested in `app` first, the deepest first (frameworks, libraries, bundles, helper apps,
# extensions, and executables beside the app's own), then the app with `ent` (empty: none), all with the
# hardened runtime and a secure timestamp. The shipped apps nest no code today (each is one executable);
# one that gains a framework or a helper is still signed inside out, as codesign --deep would not do right.
sign_app() {
    local app="$1"
    local ent="$2"
    local nested
    nested=$(/usr/bin/find "$app/Contents" -depth \( -name "*.framework" -o -name "*.dylib" -o -name "*.so" \
        -o -name "*.bundle" -o -name "*.xpc" -o -name "*.appex" -o -name "*.app" \) -print 2>/dev/null)
    local main_name
    main_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist" 2>/dev/null)
    local helpers
    helpers=$(/usr/bin/find "$app/Contents/MacOS" -maxdepth 1 -type f -perm -u+x ! -name "$main_name" -print 2>/dev/null)
    local item=""
    while IFS= read -r item; do
        if [ -n "$item" ]; then
            info "  nested: ${item#"$app/"}"
            run_step /usr/bin/codesign --force --timestamp --options runtime --sign "$IDENTITY" "$item"
        fi
    done <<< "$(printf '%s\n%s\n' "$nested" "$helpers")"
    if [ -n "$ent" ]; then
        run_step /usr/bin/codesign --force --timestamp --options runtime --entitlements "$ent" --sign "$IDENTITY" "$app"
    else
        run_step /usr/bin/codesign --force --timestamp --options runtime --sign "$IDENTITY" "$app"
    fi
    return 0
}

step_sign() {
    if [ -z "$IDENTITY" ]; then
        die "the sign step needs a signing identity: --identity <name or team ID>, or ACTIONUI_SIGN_IDENTITY"
    fi
    say "Signing with $IDENTITY"

    local ent_file=""
    if [ -n "$ENTITLEMENTS" ] && [ "$ENTITLEMENTS" != "none" ]; then
        if [ ! -f "$ENTITLEMENTS" ]; then
            die "entitlements file not found: $ENTITLEMENTS (pass --entitlements none to sign without)"
        fi
        ent_file="$ENTITLEMENTS"
        info "app entitlements: $ENTITLEMENTS"
    else
        info "app entitlements: none"
    fi

    local line=""
    while IFS= read -r line; do
        local name=$(field "$line" 1)
        local kind=$(field "$line" 4)

        if [ "$kind" = "app" ]; then
            local app="$STAGE_DIR/$name.app"
            if [ ! -d "$app" ] && [ "$DRY_RUN" != "yes" ]; then
                die "not staged: $app"
            fi
            info "signing $name.app"
            sign_app "$app" "$ent_file"
        elif [ "$kind" = "swiftpm" ]; then
            # A bare command line tool as the viewer, with its resource bundles beside it: they hold no
            # code, and are signed so that a change to them shows.
            local tool="$STAGE_DIR/$name"
            if [ ! -f "$tool" ] && [ "$DRY_RUN" != "yes" ]; then
                die "not staged: $tool"
            fi
            local bundles="$(swiftpm_bundles "$name")"
            if [ -z "$bundles" ] && [ "$DRY_RUN" != "yes" ]; then
                die "$name: no resource bundle in $(swiftpm_products "$name") - run the build step first"
            fi
            local bundle=""
            while IFS= read -r bundle; do
                if [ -n "$bundle" ]; then
                    info "signing $bundle"
                    run_step /usr/bin/codesign --force --timestamp --sign "$IDENTITY" "$STAGE_DIR/$bundle"
                fi
            done <<< "$bundles"
            info "signing $name (bare executable)"
            run_step /usr/bin/codesign --force --timestamp --options runtime --sign "$IDENTITY" "$tool"
        else
            # A bare command line tool: no bundle, no entitlements - same as previous releases.
            local tool="$STAGE_DIR/$name"
            if [ ! -f "$tool" ] && [ "$DRY_RUN" != "yes" ]; then
                die "not staged: $tool"
            fi
            info "signing $name (bare executable)"
            run_step /usr/bin/codesign --force --timestamp --options runtime --sign "$IDENTITY" "$tool"
        fi
    done <<< "$(products)"
    return 0
}

step_zip() {
    say "Zipping $STAGE_NAME.zip"
    if [ ! -d "$STAGE_DIR" ] && [ "$DRY_RUN" != "yes" ]; then
        die "nothing staged at $STAGE_DIR"
    fi
    run_step /bin/rm -f "$ZIP_PATH"
    # ditto --keepParent is what notarytool expects (the archive contains the folder, not its loose
    # contents), and ditto preserves the signatures that /usr/bin/zip would mangle.
    run_step /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$STAGE_DIR" "$ZIP_PATH"

    if [ "$DRY_RUN" != "yes" ]; then
        local zip_size=$(/usr/bin/du -h "$ZIP_PATH" | /usr/bin/awk '{print $1}')
        info "$zip_size -> $ZIP_PATH"
    fi
    return 0
}

step_notarize() {
    if [ -z "$NOTARY_PROFILE" ]; then
        die "the notarize step needs a notarytool keychain profile: --notary-profile <name>, or ACTIONUI_NOTARY_PROFILE"
    fi
    say "Notarizing (keychain profile: $NOTARY_PROFILE)"

    if [ "$DRY_RUN" = "yes" ]; then
        info "[dry-run] /usr/bin/xcrun notarytool submit $ZIP_PATH --keychain-profile $NOTARY_PROFILE --wait"
        return 0
    fi
    if [ ! -f "$ZIP_PATH" ]; then
        die "no zip at $ZIP_PATH - run the zip step first"
    fi

    run_step /bin/mkdir -p "$LOG_DIR"
    local log="$LOG_DIR/notarytool.log"

    /usr/bin/xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 | /usr/bin/tee "$log"
    local submit_status=${PIPESTATUS[0]}
    local submission=$(/usr/bin/awk '/^ *id: /{print $2; exit}' "$log")
    local status=$(/usr/bin/awk '/^ *status: /{print $2; exit}' "$log")

    if [ $submit_status -ne 0 ] || [ "$status" != "Accepted" ]; then
        warn "notarization did not succeed (submit status $submit_status, notary status ${status:-unknown})"
        if [ -n "$submission" ]; then
            say "Notary log for $submission"
            /usr/bin/xcrun notarytool log "$submission" --keychain-profile "$NOTARY_PROFILE" 2>&1 \
                | /usr/bin/tee "$LOG_DIR/notarytool-$submission.json"
        fi
        die "notarization failed"
    fi
    info "accepted (submission $submission)"
    return 0
}

step_staple() {
    say "Stapling"
    local line=""
    while IFS= read -r line; do
        local name=$(field "$line" 1)
        local kind=$(field "$line" 4)
        if [ "$kind" = "app" ]; then
            info "stapling $name.app"
            run_step /usr/bin/xcrun stapler staple "$STAGE_DIR/$name.app"
        else
            # A bare Mach-O has nowhere to hold a ticket; Gatekeeper checks it online instead.
            info "$name: bare executable, nothing to staple"
        fi
    done <<< "$(products)"

    # Rebuild the shipped zip so it carries the stapled tickets.
    step_zip
    return 0
}

# Print the signing facts worth eyeballing, from an already-captured `codesign -dvvv` dump.
show_signing_details() {
    printf '%s\n' "$1" \
        | /usr/bin/grep -E '^(Format|CodeDirectory|TeamIdentifier|Timestamp|Notarization)' \
        | /usr/bin/sed 's/^/        /'
}

# Assess a signed .app. Everything here is meaningful for a bundle: the signature seals the whole
# tree, the ticket is stapled into it, and Gatekeeper can render a real verdict. Echoes the problem
# count as its exit status.
verify_app() {
    local target="$1"
    local name="$2"
    local problems=0

    /usr/bin/codesign --verify --deep --strict "$target"
    local sign_status=$?
    if [ $sign_status -ne 0 ]; then
        warn "$name: codesign --verify failed (status $sign_status)"
        problems=$((problems + 1))
    fi

    /usr/bin/xcrun stapler validate "$target"
    local staple_status=$?
    if [ $staple_status -ne 0 ]; then
        warn "$name: stapler validate failed (status $staple_status)"
        problems=$((problems + 1))
    fi

    /usr/sbin/spctl -a -vv -t exec "$target"
    local spctl_status=$?
    if [ $spctl_status -ne 0 ]; then
        warn "$name: spctl assessment failed (status $spctl_status)"
        problems=$((problems + 1))
    fi

    local details=$(/usr/bin/codesign -dvvv "$target" 2>&1)
    show_signing_details "$details"
    return $problems
}

# Assess a signed command line tool.
#
# A bare Mach-O is NOT a Gatekeeper "app", so two checks that belong on a bundle are deliberately
# NOT run here: `spctl -a -t exec` answers "rejected (the code is valid but does not seem to be an
# app)" no matter how well the binary is signed, and `stapler` has no bundle to write a ticket into.
# Neither says anything about this binary, so running them only produces a warning that always
# fires. What IS checkable offline is the signature itself, the hardened runtime, and the secure
# timestamp - the two properties the notary service requires. Its notarization is established by the
# notarize step's Accepted verdict; Gatekeeper resolves that ticket online on first launch.
verify_tool() {
    local target="$1"
    local name="$2"
    local problems=0

    /usr/bin/codesign --verify --strict "$target"
    local sign_status=$?
    if [ $sign_status -ne 0 ]; then
        warn "$name: codesign --verify failed (status $sign_status)"
        problems=$((problems + 1))
    fi

    local details=$(/usr/bin/codesign -dvvv "$target" 2>&1)

    local runtime_hits=$(printf '%s\n' "$details" | /usr/bin/grep -c 'flags=.*runtime')
    if [ "$runtime_hits" -eq 0 ]; then
        warn "$name: signed WITHOUT the hardened runtime - the notary service rejects that"
        problems=$((problems + 1))
    fi

    local timestamp_hits=$(printf '%s\n' "$details" | /usr/bin/grep -c '^Timestamp=')
    if [ "$timestamp_hits" -eq 0 ]; then
        warn "$name: no secure timestamp - the notary service rejects that"
        problems=$((problems + 1))
    fi

    show_signing_details "$details"
    info "    (bare CLI: spctl and stapler do not apply; notarization is the submission's verdict)"
    return $problems
}

step_verify() {
    say "Verifying"
    local failures=0
    local line=""
    while IFS= read -r line; do
        local name=$(field "$line" 1)
        local kind=$(field "$line" 4)

        if [ "$DRY_RUN" = "yes" ]; then
            info "[dry-run] verify $name"
            continue
        fi

        if [ "$kind" = "app" ]; then
            info "$name.app"
            verify_app "$STAGE_DIR/$name.app" "$name.app"
            local app_problems=$?
            failures=$((failures + app_problems))
        else
            info "$name"
            verify_tool "$STAGE_DIR/$name" "$name"
            local tool_problems=$?
            failures=$((failures + tool_problems))
        fi
        if [ "$kind" = "swiftpm" ]; then
            local bundles="$(swiftpm_bundles "$name")"
            if [ -z "$bundles" ] && [ "$DRY_RUN" != "yes" ]; then
                die "$name: no resource bundle in $(swiftpm_products "$name") - run the build step first"
            fi
            local bundle=""
            while IFS= read -r bundle; do
                if [ -n "$bundle" ]; then
                    info "$bundle"
                    /usr/bin/codesign --verify --strict "$STAGE_DIR/$bundle"
                    local bundle_status=$?
                    if [ $bundle_status -ne 0 ]; then
                        warn "$bundle: codesign --verify failed (status $bundle_status)"
                        failures=$((failures + 1))
                    fi
                fi
            done <<< "$bundles"
        fi
    done <<< "$(products)"

    if [ $failures -ne 0 ]; then
        die "verification failed ($failures problem(s) above)"
    fi
    info "all products verified"
    return 0
}

# -- main ------------------------------------------------------------------------------------------

say "ActionUI $VERSION"
info "repo:       $REPO_ROOT"
info "output:     $VER_DIR"
info "identity:   ${IDENTITY:-none (the sign step would stop)}"
info "add-on app: $WITH_ADDON"
info "web demo:   $WITH_WEB${WEB_URL:+ ($WEB_URL)}"
info "verifier:   $WITH_VERIFIER"
info "steps:     $STEPS"
if [ "$DRY_RUN" = "yes" ]; then
    info "MODE:       dry run - nothing is written"
fi

if [ -d "$VER_DIR" ] && [ "$FORCE" != "yes" ] && has_step build; then
    info "note:       $VER_DIR exists - existing archives are reused (--force rebuilds them)"
fi
# What the signing steps need, checked before the build (which takes minutes) rather than when they are reached.
if has_step sign && [ -z "$IDENTITY" ]; then
    die "the sign step needs a signing identity: --identity <name or team ID>, or ACTIONUI_SIGN_IDENTITY"
fi
if has_step notarize && [ -z "$NOTARY_PROFILE" ]; then
    die "the notarize step needs a notarytool keychain profile: --notary-profile <name>, or ACTIONUI_NOTARY_PROFILE"
fi
run_step /bin/mkdir -p "$VER_DIR"

if has_step build; then
    step_build
fi
if has_step skill; then
    step_skill
fi
if has_step assemble; then
    step_assemble
fi
if has_step web; then
    step_web
fi
if has_step sign; then
    step_sign
fi
if has_step zip; then
    step_zip
fi
if has_step notarize; then
    step_notarize
fi
if has_step staple; then
    step_staple
fi
if has_step verify; then
    step_verify
fi

say "Done"
info "payload: $STAGE_DIR"
info "archive: $ZIP_PATH"
if [ "$WITH_WEB" = "yes" ]; then
    if [ -f "$WEB_ZIP" ] || [ "$DRY_RUN" = "yes" ]; then
        info "web:     $WEB_ZIP  (upload this; entry point <prefix>/demo/)"
    fi
fi
if [ -f "$VER_DIR/Release notes.md" ]; then
    info "notes:   $VER_DIR/Release notes.md"
fi
exit 0
