#!/bin/sh
# Installs the Vigil compiler, `vigil`, from the binaries of the GitHub
# releases of its repository:
#
#     curl -fsSL https://vigil-lang.github.io/install.sh | sh
#
# The standard library is built into the binary, so the install is one
# file.  Then, for the editors it finds (VS Code, VSCodium and Cursor;
# Neovim 0.11+; Emacs 29+), it installs the Vigil support, which runs the
# language server of the compiler (`vigil lsp`).  It never edits the
# configuration of an editor: the VS Code extension goes through `code
# --install-extension`, the Neovim package into the `pack` directory of
# Neovim's data, and `vigil-mode` through Emacs's package manager.  In a
# terminal it asks first.
#
# Settings, as environment variables:
#
#     VIGIL_VERSION       a release tag (`v0.1.0`); the latest one by default
#     VIGIL_INSTALL_DIR   where to put `vigil`; `~/.local/bin` by default
#     VIGIL_DOWNLOAD_URL  where the archives are, instead of the releases
#     VIGIL_EDITORS       `auto` (the default: the editors found), `none`, or
#                         a list such as `vscode,nvim,emacs`
#
# or as options, after `sh -s --`:
#
#     --editors=auto|none|LIST   as VIGIL_EDITORS
#     --uninstall-editors        remove the editor support and exit
#     --yes                      do not ask
#
# clang 15 or newer is needed only to build eBPF objects through LLVM;
# `vigil check` and `--emit ir` do without.
#
# Everything is in functions, called on the last line: a download cut short
# runs nothing.

set -eu

REPO="vigil-lang/vigil"
STD_REPO="vigil-lang/std"

say() {
    printf 'vigil-install: %s\n' "$*" >&2
}

die() {
    say "error: $*"
    exit 1
}

need() {
    command -v "$1" >/dev/null 2>&1 || die "needs \`$1\`"
}

# The Rust target of the binary for this machine.
target() {
    os=$(uname -s)
    arch=$(uname -m)
    case "$arch" in
        x86_64 | amd64) arch=x86_64 ;;
        aarch64 | arm64) arch=aarch64 ;;
        *) die "no binary for the architecture $arch; build from source: $(from_source)" ;;
    esac
    case "$os" in
        Linux) echo "$arch-unknown-linux-musl" ;;
        Darwin) echo "$arch-apple-darwin" ;;
        # Git Bash, MSYS2 or Cygwin: the binary for Windows is a zip,
        # installed by the PowerShell script
        MINGW* | MSYS* | CYGWIN*)
            die "on Windows, install from PowerShell: irm https://vigil-lang.github.io/install.ps1 | iex" ;;
        *) die "no binary for $os; build from source: $(from_source)" ;;
    esac
}

# The compiler embeds the standard library from `../std`, a repository of
# its own, so the two are cloned side by side.
from_source() {
    echo "git clone https://github.com/$REPO compiler && git clone https://github.com/$STD_REPO std && cargo install --path compiler/crates/vigil-cli"
}

download() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --proto '=https,http' -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$2" "$1"
    else
        die "needs \`curl\` or \`wget\`"
    fi
}

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d ' ' -f 1
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d ' ' -f 1
    else
        die "needs \`sha256sum\` or \`shasum\` to check the download"
    fi
}

# ---------------------------------------------------------------------------
# editors

# the major and minor version in the first line of `$1 --version`, as
# `major minor`, or nothing
version_of() {
    "$1" --version 2>/dev/null | head -n 1 | grep -Eo '[0-9]+\.[0-9]+' | head -n 1 | tr '.' ' '
}

# is the version of `$1` at least `$2.$3`?
at_least() {
    set -- "$(version_of "$1")" "$2" "$3"
    [ -n "$1" ] || return 1
    major=${1% *}
    minor=${1#* }
    [ "$major" -gt "$2" ] || { [ "$major" -eq "$2" ] && [ "$minor" -ge "$3" ]; }
}

# the editors found, as `name:command` words, for the kinds in $1 (`auto`
# or a list); the ones skipped are reported
find_editors() {
    wanted=$1
    found=""
    case ",$wanted," in
        *,auto,* | *,vscode,* | *,code,*)
            for cmd in code codium cursor; do
                command -v "$cmd" >/dev/null 2>&1 && found="$found vscode:$cmd"
            done ;;
    esac
    case ",$wanted," in
        *,auto,* | *,nvim,* | *,neovim,*)
            if command -v nvim >/dev/null 2>&1; then
                if at_least nvim 0 11; then
                    found="$found nvim:nvim"
                else
                    say "Neovim is older than 0.11: install the Vigil package by hand (see https://vigil-lang.github.io)"
                fi
            fi ;;
    esac
    case ",$wanted," in
        *,auto,* | *,emacs,*)
            if command -v emacs >/dev/null 2>&1; then
                if at_least emacs 29 1; then
                    found="$found emacs:emacs"
                else
                    say "Emacs is older than 29.1: install vigil-mode by hand (see https://vigil-lang.github.io)"
                fi
            fi ;;
    esac
    echo "$found"
}

# downloading `$2` (and its `.sha256`) from `$1` into `$3`, checked
fetch_checked() {
    download "$1/$2" "$3/$2" 2>/dev/null || return 1
    download "$1/$2.sha256" "$3/$2.sha256" 2>/dev/null || return 1
    [ "$(cut -d ' ' -f 1 <"$3/$2.sha256")" = "$(sha256 "$3/$2")" ]
}

nvim_pack_dir() {
    data=$(nvim --headless -u NONE -c 'lua io.stdout:write(vim.fn.stdpath("data"))' -c 'qa!' 2>/dev/null)
    [ -n "$data" ] && echo "$data/site/pack/vigil/start/vigil"
}

install_editor() {
    kind=${1%%:*}
    cmd=${1#*:}
    case $kind in
        vscode)
            if [ -f "$tmp/vigil.vsix" ] && "$cmd" --install-extension "$tmp/vigil.vsix" --force >/dev/null 2>&1; then
                say "installed the Vigil extension in $cmd"
            elif "$cmd" --install-extension vigil-lang.vigil --force >/dev/null 2>&1; then
                say "installed the Vigil extension in $cmd, from its marketplace"
            else
                say "could not install the Vigil extension in $cmd"
                return 1
            fi ;;
        nvim)
            [ -d "$tmp/editors/nvim" ] || { say "no Neovim package in this release"; return 1; }
            dest=$(nvim_pack_dir) || { say "could not find the data directory of Neovim"; return 1; }
            rm -rf "$dest"
            mkdir -p "$dest"
            cp -R "$tmp/editors/nvim/." "$dest/"
            say "installed the Vigil package for Neovim in $dest" ;;
        emacs)
            [ -f "$tmp/editors/emacs/vigil-mode.el" ] || { say "no vigil-mode in this release"; return 1; }
            if emacs --batch --eval "(progn (require 'package) (package-initialize) (package-install-file \"$tmp/editors/emacs/vigil-mode.el\"))" >/dev/null 2>&1; then
                say "installed vigil-mode for Emacs; M-x eglot in a .vg buffer starts the language server"
            else
                say "could not install vigil-mode for Emacs"
                return 1
            fi ;;
    esac
}

uninstall_editors() {
    for cmd in code codium cursor; do
        if command -v "$cmd" >/dev/null 2>&1 &&
            "$cmd" --uninstall-extension vigil-lang.vigil >/dev/null 2>&1; then
            say "removed the Vigil extension from $cmd"
        fi
    done
    if command -v nvim >/dev/null 2>&1 && dest=$(nvim_pack_dir) && [ -d "$dest" ]; then
        rm -rf "$dest"
        say "removed the Vigil package for Neovim from $dest"
    fi
    if command -v emacs >/dev/null 2>&1 &&
        emacs --batch --eval "(progn (require 'package) (package-initialize) (let ((d (cadr (assq 'vigil-mode package-alist)))) (if d (package-delete d) (kill-emacs 1))))" >/dev/null 2>&1; then
        say "removed vigil-mode from Emacs"
    fi
}

# installing the editor support for the editors of `$1` (`auto`, `none` or
# a list), from the release at `$2`
editors() {
    [ "$1" = none ] && return 0
    found=$(find_editors "$1")
    if [ -z "$found" ]; then
        [ "$1" = auto ] || say "none of the editors $1 found"
        return 0
    fi
    names=$(for e in $found; do printf '%s, ' "${e#*:}"; done)
    names=${names%, }
    if [ "$yes" = 0 ] && [ -t 2 ] && { : </dev/tty; } 2>/dev/null; then
        printf 'vigil-install: install the Vigil support for %s? [Y/n] ' "$names" >&2
        read -r answer </dev/tty || answer=n
        case $answer in
            "" | y | Y | yes | s | S | sim) ;;
            *) say "editors skipped; run again with --editors=... to install them"; return 0 ;;
        esac
    fi
    mkdir -p "$tmp/editors"
    fetch_checked "$2" vigil.vsix "$tmp" || rm -f "$tmp/vigil.vsix"
    if fetch_checked "$2" vigil-editors.tar.gz "$tmp"; then
        tar -xzf "$tmp/vigil-editors.tar.gz" -C "$tmp/editors"
    fi
    for e in $found; do
        install_editor "$e" || true
    done
}

main() {
    editors_wanted=${VIGIL_EDITORS:-auto}
    yes=0
    for arg in "$@"; do
        case $arg in
            --editors=*) editors_wanted=${arg#--editors=} ;;
            --uninstall-editors) uninstall_editors; exit 0 ;;
            --yes | -y) yes=1 ;;
            *) die "unknown option $arg (see the comments at the top of the script)" ;;
        esac
    done
    need uname
    need tar
    target=$(target)
    version=${VIGIL_VERSION:-latest}
    if [ -n "${VIGIL_DOWNLOAD_URL:-}" ]; then
        base=$VIGIL_DOWNLOAD_URL
    elif [ "$version" = latest ]; then
        base="https://github.com/$REPO/releases/latest/download"
    else
        base="https://github.com/$REPO/releases/download/$version"
    fi
    dir=${VIGIL_INSTALL_DIR:-$HOME/.local/bin}
    archive="vigil-$target.tar.gz"

    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT INT TERM

    say "downloading $archive ($version)"
    download "$base/$archive" "$tmp/$archive" ||
        die "could not download $base/$archive"
    download "$base/$archive.sha256" "$tmp/$archive.sha256" ||
        die "could not download $base/$archive.sha256"
    expected=$(cut -d ' ' -f 1 <"$tmp/$archive.sha256")
    actual=$(sha256 "$tmp/$archive")
    [ "$expected" = "$actual" ] ||
        die "the checksum of $archive does not match (expected $expected, got $actual)"

    tar -xzf "$tmp/$archive" -C "$tmp"
    [ -f "$tmp/vigil" ] || die "$archive has no \`vigil\`"
    mkdir -p "$dir"
    # Through a temporary name in the same directory, so that a `vigil`
    # already there is replaced at once, never left half written.
    cp "$tmp/vigil" "$dir/.vigil.new"
    chmod 755 "$dir/.vigil.new"
    mv -f "$dir/.vigil.new" "$dir/vigil"

    say "installed $("$dir/vigil" --version) in $dir"
    case ":$PATH:" in
        *":$dir:"*) ;;
        *) say "$dir is not in PATH; add it, e.g.: export PATH=\"$dir:\$PATH\"" ;;
    esac
    if ! command -v "${VIGIL_CLANG:-clang}" >/dev/null 2>&1; then
        say "clang not found: needed only for \`vigil build\` to objects through LLVM"
    fi
    # the editor support runs `vigil lsp`, so it needs `vigil` on the PATH
    # that the editors see
    PATH="$dir:$PATH"
    editors "$editors_wanted" "$base"
}

main "$@"
