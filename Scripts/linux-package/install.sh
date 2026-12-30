#!/bin/bash
#
# install.sh - installs this ActionUI package for the current user, without root:
#   - checks that the system has the libraries the programs need (GNOME 48 or later)
#   - copies this folder to ~/.local/opt/<name>, replacing an earlier installation of it
#   - links the programs in bin/ into ~/.local/bin
#   - adds the desktop entries: the apps in the desktop's app list, the MCP server's window icon
# Run it again to update. uninstall.sh in the installed folder takes it all away again.
#
# Usage: ./install.sh [--prefix <folder>] [--bin <folder>] [--no-links] [--no-desktop] [--force]
#   --prefix <folder>  where the package folder goes (default ~/.local/opt): <folder>/<name>
#   --bin <folder>     where the program links go (default ~/.local/bin)
#   --no-links         no program links
#   --no-desktop       no desktop entries
#   --force            install even when libraries are missing
# Exit status: 0 installed, 1 a step failed, 64 bad arguments.
#
# The package's name comes from package.info beside this script (name=actionui or name=actionui-mcp).

usage() {
    /usr/bin/sed -n '3,16s/^# \{0,1\}//p' "$0"
}

fail() {
    printf 'install: %s\n' "$1" >&2
    exit 1
}

# Prints the command that installs the packages $1 (Debian and Ubuntu names) or $2 (Fedora names) here, or both when the
# system has neither tool. apt asks for the versions in its own list of packages, and with an old list those are gone
# from the server ("404 Not Found"), so the list is updated first; dnf does that by itself.
print_install_command() {
    if [ -x /usr/bin/apt-get ]; then
        printf '    sudo apt-get update && sudo apt-get install %s\n' "$1"
    elif [ -x /usr/bin/dnf ]; then
        printf '    sudo dnf install %s\n' "$2"
    else
        printf '    the packages %s (Debian, Ubuntu) or %s (Fedora)\n' "$1" "$2"
    fi
}

here="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd -P)"
if [ -z "$here" ]; then
    fail "could not find the folder of $0"
fi

# package.info: key=value lines, read as text (never run).
name=""
title=""
while IFS='=' read -r key value; do
    case "$key" in
        name) name="$value" ;;
        title) title="$value" ;;
    esac
done < "$here/package.info"
case "$name" in
    ''|*[!a-z0-9-]*)
        fail "$here/package.info names no package (name=...): is this an unpacked ActionUI package?"
        ;;
esac

prefix="$HOME/.local/opt"
bin_dir="$HOME/.local/bin"
links="yes"
desktop="yes"
force="no"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --prefix)
            if [ "$#" -lt 2 ]; then
                usage >&2
                exit 64
            fi
            prefix="$2"
            shift
            ;;
        --bin)
            if [ "$#" -lt 2 ]; then
                usage >&2
                exit 64
            fi
            bin_dir="$2"
            shift
            ;;
        --no-links) links="no" ;;
        --no-desktop) desktop="no" ;;
        --force) force="yes" ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 64
            ;;
    esac
    shift
done
case "$prefix" in
    /*) ;;
    *) prefix="$PWD/$prefix" ;;
esac
case "$bin_dir" in
    /*) ;;
    *) bin_dir="$PWD/$bin_dir" ;;
esac

printf 'Installing %s\n' "${title:-$name}"

# The libraries: every program, asked through ldd, which lists what the loader cannot find (a library, or a
# version of the C library newer than the system's).
missing=""
programs=""
for program in "$here"/bin/* "$here"/*.app/*; do
    if [ ! -f "$program" ] || [ ! -x "$program" ]; then
        continue
    fi
    case "$program" in
        *.py|*.sh) continue ;;
    esac
    programs="$programs $program"
    linked="$(/usr/bin/ldd "$program" 2>&1)"
    status=$?
    if [ "$status" -ne 0 ]; then
        missing="$missing
    ${program#$here/}: ldd could not read it ($linked)"
        continue
    fi
    not_found="$(printf '%s\n' "$linked" | /usr/bin/grep 'not found')"
    if [ -n "$not_found" ]; then
        missing="$missing
    ${program#$here/}:
$(printf '%s\n' "$not_found" | /usr/bin/sed 's/^[[:space:]]*/        /')"
    fi
done
if [ -z "$programs" ]; then
    fail "no programs in $here: is this an unpacked ActionUI package?"
fi
if [ -n "$missing" ]; then
    printf 'The system lacks what these programs need:%s\n' "$missing" >&2
    printf '%s\n' \
        "They need GNOME 48 or later (GTK 4.18, libadwaita 1.7, libsoup 3) and glibc 2.41 or later:" \
        "Debian 13, Ubuntu 25.04, Fedora 42 or later. To install the libraries:" >&2
    print_install_command "libgtk-4-1 libadwaita-1-0 libsoup-3.0-0" "gtk4 libadwaita libsoup3" >&2
    printf '%s\n' "A missing GLIBC version means the system is older than that: no package adds it." >&2
    if [ -f "$here/bin/actionui-verify" ]; then
        printf '%s\n' "actionui-verify alone needs no GTK: --force installs on a machine without a desktop, where it runs." >&2
    fi
    if [ "$force" != "yes" ]; then
        printf 'install: nothing was installed (--force installs anyway)\n' >&2
        exit 1
    fi
    printf 'install: installing anyway (--force)\n' >&2
fi

/usr/bin/mkdir -p "$prefix"
status=$?
if [ "$status" -ne 0 ]; then
    fail "could not make $prefix"
fi
# By its physical path (no symbolic link in it, as when /home links to /var/home): the program links point
# there, and uninstall.sh, which knows its folder by its physical path, removes only links that point into it.
prefix_real="$(CDPATH= cd "$prefix" && pwd -P)"
if [ -z "$prefix_real" ]; then
    fail "could not open $prefix"
fi
prefix="$prefix_real"
dest="$prefix/$name"

# The folder. Run from the installed folder itself (to put back links or entries), it stays as it is.
dest_real=""
if [ -d "$dest" ]; then
    dest_real="$(CDPATH= cd "$dest" && pwd -P)"
fi
old_links=""
if [ "$dest_real" = "$here" ]; then
    printf '  %s is already installed there\n' "$dest"
else
    if [ -e "$dest" ]; then
        old_name=""
        if [ -f "$dest/package.info" ]; then
            old_name="$(/usr/bin/sed -n 's/^name=//p' "$dest/package.info")"
        fi
        if [ "$old_name" != "$name" ]; then
            fail "$dest exists and is not an installation of $name: move it away, or pass --prefix"
        fi
        if [ -f "$dest/installed-links.txt" ]; then
            old_links="$(/usr/bin/cat "$dest/installed-links.txt")"
        fi
    fi
    # Copied beside the destination first, then moved into place, so a failed copy leaves an earlier
    # installation as it was.
    staging="$prefix/.$name.installing.$$"
    /usr/bin/rm -rf "$staging"
    /usr/bin/cp -R "$here" "$staging"
    status=$?
    if [ "$status" -ne 0 ]; then
        /usr/bin/rm -rf "$staging"
        fail "could not copy $here to $staging"
    fi
    /usr/bin/rm -f "$staging/installed-links.txt"
    if [ -e "$dest" ]; then
        retired="$prefix/.$name.old.$$"
        /usr/bin/mv "$dest" "$retired"
        status=$?
        if [ "$status" -ne 0 ]; then
            /usr/bin/rm -rf "$staging"
            fail "could not move the earlier installation $dest aside"
        fi
        /usr/bin/mv -T "$staging" "$dest"
        status=$?
        if [ "$status" -ne 0 ]; then
            /usr/bin/rm -rf "$staging"
            /usr/bin/mv -T "$retired" "$dest"
            status=$?
            if [ "$status" -ne 0 ]; then
                fail "could not move the new copy to $dest, nor the earlier installation back from $retired"
            fi
            fail "could not move the new copy to $dest; the earlier installation is back"
        fi
        /usr/bin/rm -rf "$retired"
        printf '  updated %s\n' "$dest"
    else
        /usr/bin/mv -T "$staging" "$dest"
        status=$?
        if [ "$status" -ne 0 ]; then
            /usr/bin/rm -rf "$staging"
            fail "could not move the new copy to $dest"
        fi
        printf '  copied to %s\n' "$dest"
    fi
fi

# Links, recorded in installed-links.txt for uninstall.sh. A file of the same name that is not a link
# into this installation is left alone.
record="$dest/installed-links.txt"
if [ ! -f "$record" ]; then
    : > "$record"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail "could not write $record"
    fi
fi
if [ "$links" = "yes" ]; then
    /usr/bin/mkdir -p "$bin_dir"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail "could not make $bin_dir"
    fi
    for program in "$dest"/bin/*; do
        if [ ! -f "$program" ] || [ ! -x "$program" ]; then
            continue
        fi
        link="$bin_dir/${program##*/}"
        if [ -L "$link" ]; then
            target="$(/usr/bin/readlink "$link")"
            case "$target" in
                "$dest"/*) ;;
                *)
                    printf '  not linked: %s already links to %s\n' "$link" "$target" >&2
                    continue
                    ;;
            esac
        elif [ -e "$link" ]; then
            printf '  not linked: %s is a file of its own\n' "$link" >&2
            continue
        fi
        /usr/bin/ln -sfn "$program" "$link"
        status=$?
        if [ "$status" -ne 0 ]; then
            fail "could not link $link to $program"
        fi
        listed="$(/usr/bin/grep -c -x -F "$link" "$record")"
        if [ "$listed" = "0" ]; then
            printf '%s\n' "$link" >> "$record"
        fi
        printf '  linked %s\n' "$link"
    done
fi
# Links of an earlier version to programs this one no longer has.
printf '%s\n' "$old_links" | while IFS= read -r link; do
    if [ -n "$link" ] && [ -L "$link" ] && [ ! -e "$link" ]; then
        target="$(/usr/bin/readlink "$link")"
        case "$target" in
            "$dest"/*)
                /usr/bin/rm -f "$link"
                printf '  removed the link %s (its program is gone)\n' "$link"
                ;;
        esac
    elif [ -n "$link" ]; then
        listed="$(/usr/bin/grep -c -x -F "$link" "$record")"
        if [ "$listed" = "0" ] && [ -L "$link" ]; then
            printf '%s\n' "$link" >> "$record"
        fi
    fi
done

# Desktop entries.
if [ "$desktop" = "yes" ]; then
    for app in "$dest"/*.app; do
        if [ ! -f "$app/Info.plist" ]; then
            continue
        fi
        if [ ! -x /usr/bin/python3 ]; then
            printf '  not in the app list: %s (adding it needs python3)\n' "${app##*/}" >&2
            continue
        fi
        /usr/bin/python3 -I "$dest/linux-app-entry.py" install "$app"
        status=$?
        if [ "$status" -ne 0 ]; then
            printf '  not in the app list: %s (linux-app-entry.py failed)\n' "${app##*/}" >&2
        else
            printf '  added %s to the app list\n' "${app##*/}"
        fi
    done
    if [ -x "$dest/bin/actionui-mcp" ]; then
        "$dest/bin/actionui-mcp" --install-desktop-entry > /dev/null
        status=$?
        if [ "$status" -ne 0 ]; then
            printf '  the windows icon entry was not written (actionui-mcp --install-desktop-entry failed)\n' >&2
        else
            printf '  wrote the desktop entry that gives the server windows the ActionUI icon\n'
        fi
    fi
fi

printf 'Installed. To uninstall: %s/uninstall.sh\n' "$dest"
if [ "$links" = "yes" ]; then
    case ":$PATH:" in
        *":$bin_dir:"*) ;;
        *)
            printf '%s is not on your PATH: add it, or log out and back in (on Debian and Ubuntu, ~/.profile adds\n' "$bin_dir"
            printf '~/.local/bin when it exists at login).\n'
            ;;
    esac
fi
# What the programs load only when a window needs it. Without an answer from ldconfig nothing is said.
libraries="$(/sbin/ldconfig -p 2>/dev/null)"
if [ -n "$libraries" ]; then
    case "$libraries" in
        *libwebkitgtk-6.0.so.4*) ;;
        *)
            printf 'Optional: web pages and PDF files need WebKitGTK, which is not installed. To install it:\n'
            print_install_command libwebkitgtk-6.0-4 webkitgtk6.0
            ;;
    esac
    case "$libraries" in
        *libshumate-1.0.so.1*) ;;
        *)
            printf 'Optional: maps need libshumate, which is not installed. To install it:\n'
            print_install_command libshumate-1.0-1 libshumate
            ;;
    esac
fi
# A version from before there was an installer, unpacked by hand beside this one as its README said. It has no
# package.info. It stays: a client may still start it.
for earlier in "$prefix/$name"-[0-9]*-linux-*; do
    if [ -d "$earlier" ] && [ ! -f "$earlier/package.info" ]; then
        printf 'An earlier version is still in %s.\n' "$earlier"
        printf 'What was set up with that path still starts it: set it up with the new path, then delete that folder.\n'
    fi
done
if [ -x "$dest/bin/actionui-mcp" ]; then
    printf 'Add the server to your MCP client by its full path; for Claude Code:\n'
    printf '    claude mcp add --scope user actionui -- "%s/bin/actionui-mcp"\n' "$dest"
fi
exit 0
