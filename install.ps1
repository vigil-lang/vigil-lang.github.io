# Installs the Vigil compiler, `vigil.exe`, on Windows, from the binaries
# of the GitHub releases of its repository:
#
#     irm https://vigil-lang.github.io/install.ps1 | iex
#
# The standard library is built into the binary, so the install is one
# file, put in a directory of the user (no administrator needed) that is
# added to the user's PATH.  Then, for the editors it finds (VS Code,
# VSCodium and Cursor; Neovim 0.11+; Emacs 29+), it installs the Vigil
# support, which runs the language server of the compiler (`vigil lsp`),
# without editing the configuration of any editor.  In a console it asks
# first.  Settings, as environment variables:
#
#     VIGIL_VERSION       a release tag (`v0.1.0`); the latest one by default
#     VIGIL_INSTALL_DIR   where to put `vigil.exe`;
#                         `%LOCALAPPDATA%\Programs\vigil` by default
#     VIGIL_DOWNLOAD_URL  where the archives are, instead of the releases
#     VIGIL_EDITORS       `auto` (the default: the editors found), `none`, a
#                         list such as `vscode,nvim,emacs`, or `uninstall`
#                         to remove the editor support (and nothing else)
#
# clang 15 or newer is needed only to build eBPF objects through LLVM
# (`winget install LLVM.LLVM`); `vigil check` and `--emit ir` do without.
#
# Everything is in a function, called on the last line: a download cut
# short runs nothing.

function Install-Vigil {
    $ErrorActionPreference = 'Stop'
    # Windows PowerShell 5 shows a progress bar that makes downloads slow
    $ProgressPreference = 'SilentlyContinue'
    $repo = 'vigil-lang/vigil'

    function Say($text) { [Console]::Error.WriteLine("vigil-install: $text") }
    function Fail($text) {
        Say "error: $text"
        throw "vigil-install: $text"
    }

    # the Neovim package goes in the `pack` directory of Neovim's data
    # directory, as Neovim reports it (it follows NVIM_APPNAME)
    function Get-NvimPackDir {
        $data = & nvim --headless -u NONE -c 'lua io.stdout:write(vim.fn.stdpath("data"))' -c 'qa!' 2>$null
        if ($data) { Join-Path $data 'site\pack\vigil\start\vigil' }
    }

    # the major and minor version in the first line of `<cmd> --version`
    function Get-Version($cmd) {
        $line = (& $cmd --version 2>$null | Select-Object -First 1)
        if ($line -match '(\d+)\.(\d+)') { [version]"$($Matches[1]).$($Matches[2])" }
    }

    function Uninstall-Editors {
        foreach ($cmd in 'code', 'codium', 'cursor') {
            if (Get-Command $cmd -ErrorAction SilentlyContinue) {
                & $cmd --uninstall-extension vigil-lang.vigil *> $null
                if ($LASTEXITCODE -eq 0) { Say "removed the Vigil extension from $cmd" }
            }
        }
        if (Get-Command nvim -ErrorAction SilentlyContinue) {
            $dest = Get-NvimPackDir
            if ($dest -and (Test-Path $dest)) {
                Remove-Item -Recurse -Force $dest
                Say "removed the Vigil package for Neovim from $dest"
            }
        }
        if (Get-Command emacs -ErrorAction SilentlyContinue) {
            & emacs --batch --eval "(progn (require 'package) (package-initialize) (let ((d (cadr (assq 'vigil-mode package-alist)))) (if d (package-delete d) (kill-emacs 1))))" *> $null
            if ($LASTEXITCODE -eq 0) { Say 'removed vigil-mode from Emacs' }
        }
    }

    # installing the editor support for the editors of $wanted (`auto` or a
    # list), from the release at $base, downloading into $tmp
    function Install-Editors($wanted, $base, $tmp) {
        $list = @($wanted.ToLower() -split ',' | ForEach-Object { $_.Trim() })
        $any = $list -contains 'auto'
        $found = @()
        if ($any -or $list -contains 'vscode') {
            foreach ($cmd in 'code', 'codium', 'cursor') {
                if (Get-Command $cmd -ErrorAction SilentlyContinue) { $found += "vscode:$cmd" }
            }
        }
        if (($any -or $list -contains 'nvim') -and (Get-Command nvim -ErrorAction SilentlyContinue)) {
            if ((Get-Version nvim) -ge [version]'0.11') { $found += 'nvim:nvim' }
            else { Say 'Neovim is older than 0.11: install the Vigil package by hand (see https://vigil-lang.github.io)' }
        }
        if (($any -or $list -contains 'emacs') -and (Get-Command emacs -ErrorAction SilentlyContinue)) {
            if ((Get-Version emacs) -ge [version]'29.1') { $found += 'emacs:emacs' }
            else { Say 'Emacs is older than 29.1: install vigil-mode by hand (see https://vigil-lang.github.io)' }
        }
        if (-not $found) {
            if (-not $any) { Say "none of the editors $wanted found" }
            return
        }
        $names = ($found | ForEach-Object { ($_ -split ':', 2)[1] }) -join ', '
        if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
            $answer = Read-Host "vigil-install: install the Vigil support for ${names}? [Y/n]"
            if ($answer -and $answer -notmatch '^(y|yes|s|sim)$') {
                Say 'editors skipped; set VIGIL_EDITORS and run again to install them'
                return
            }
        }
        # the extension and the Neovim and Emacs files, checked like the binary
        $have = @{}
        foreach ($file in 'vigil.vsix', 'vigil-editors.tar.gz') {
            try {
                Invoke-WebRequest -UseBasicParsing -Uri "$base/$file" -OutFile (Join-Path $tmp $file)
                Invoke-WebRequest -UseBasicParsing -Uri "$base/$file.sha256" -OutFile (Join-Path $tmp "$file.sha256")
                $expected = ((Get-Content -Raw (Join-Path $tmp "$file.sha256")).Trim() -split '\s+')[0].ToLower()
                $actual = (Get-FileHash -Algorithm SHA256 (Join-Path $tmp $file)).Hash.ToLower()
                $have[$file] = ($expected -eq $actual)
            } catch {
                $have[$file] = $false
            }
        }
        $editors = Join-Path $tmp 'editors'
        if ($have['vigil-editors.tar.gz']) {
            New-Item -ItemType Directory -Force -Path $editors | Out-Null
            & tar -xzf (Join-Path $tmp 'vigil-editors.tar.gz') -C $editors
        }
        foreach ($entry in $found) {
            $kind, $cmd = $entry -split ':', 2
            switch ($kind) {
                'vscode' {
                    $ok = $false
                    if ($have['vigil.vsix']) {
                        & $cmd --install-extension (Join-Path $tmp 'vigil.vsix') --force *> $null
                        $ok = ($LASTEXITCODE -eq 0)
                    }
                    if (-not $ok) {
                        & $cmd --install-extension vigil-lang.vigil --force *> $null
                        $ok = ($LASTEXITCODE -eq 0)
                    }
                    if ($ok) { Say "installed the Vigil extension in $cmd" }
                    else { Say "could not install the Vigil extension in $cmd" }
                }
                'nvim' {
                    $source = Join-Path $editors 'nvim'
                    $dest = Get-NvimPackDir
                    if (-not (Test-Path $source)) { Say 'no Neovim package in this release' }
                    elseif (-not $dest) { Say 'could not find the data directory of Neovim' }
                    else {
                        Remove-Item -Recurse -Force $dest -ErrorAction SilentlyContinue
                        New-Item -ItemType Directory -Force -Path $dest | Out-Null
                        Copy-Item -Recurse -Force (Join-Path $source '*') $dest
                        Say "installed the Vigil package for Neovim in $dest"
                    }
                }
                'emacs' {
                    $mode = Join-Path $editors 'emacs\vigil-mode.el'
                    if (-not (Test-Path $mode)) { Say 'no vigil-mode in this release' }
                    else {
                        $lisp = $mode -replace '\\', '/'
                        & emacs --batch --eval "(progn (require 'package) (package-initialize) (package-install-file `"$lisp`"))" *> $null
                        if ($LASTEXITCODE -eq 0) { Say 'installed vigil-mode for Emacs; M-x eglot in a .vg buffer starts the language server' }
                        else { Say 'could not install vigil-mode for Emacs' }
                    }
                }
            }
        }
    }

    $editorsWanted = if ($env:VIGIL_EDITORS) { $env:VIGIL_EDITORS } else { 'auto' }
    if ($editorsWanted -eq 'uninstall') {
        Uninstall-Editors
        return
    }

    # the architecture of the system, not of this PowerShell: a 32-bit or
    # emulated PowerShell gives its own in PROCESSOR_ARCHITECTURE
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    switch ($arch) {
        'AMD64' { $target = 'x86_64-pc-windows-msvc' }
        'ARM64' { $target = 'aarch64-pc-windows-msvc' }
        default {
            Fail ("no binary for the architecture $arch; build from source: " +
                "git clone https://github.com/$repo compiler; " +
                "git clone https://github.com/vigil-lang/std std; " +
                "cargo install --path compiler/crates/vigil-cli")
        }
    }

    $version = if ($env:VIGIL_VERSION) { $env:VIGIL_VERSION } else { 'latest' }
    if ($env:VIGIL_DOWNLOAD_URL) {
        $base = $env:VIGIL_DOWNLOAD_URL.TrimEnd('/')
    } elseif ($version -eq 'latest') {
        $base = "https://github.com/$repo/releases/latest/download"
    } else {
        $base = "https://github.com/$repo/releases/download/$version"
    }
    $dir = if ($env:VIGIL_INSTALL_DIR) {
        $env:VIGIL_INSTALL_DIR
    } else {
        Join-Path $env:LOCALAPPDATA 'Programs\vigil'
    }
    $archive = "vigil-$target.zip"

    # older Windows PowerShell may not offer TLS 1.2 by default
    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("vigil-install-" + [Guid]::NewGuid())
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        Say "downloading $archive ($version)"
        foreach ($file in @($archive, "$archive.sha256")) {
            try {
                Invoke-WebRequest -UseBasicParsing -Uri "$base/$file" -OutFile (Join-Path $tmp $file)
            } catch {
                Fail "could not download $base/$file"
            }
        }
        $expected = ((Get-Content -Raw (Join-Path $tmp "$archive.sha256")).Trim() -split '\s+')[0].ToLower()
        $actual = (Get-FileHash -Algorithm SHA256 (Join-Path $tmp $archive)).Hash.ToLower()
        if ($expected -ne $actual) {
            Fail "the checksum of $archive does not match (expected $expected, got $actual)"
        }

        Expand-Archive -Path (Join-Path $tmp $archive) -DestinationPath $tmp -Force
        $exe = Join-Path $tmp 'vigil.exe'
        if (-not (Test-Path $exe)) { Fail "$archive has no vigil.exe" }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        # through a temporary name in the same directory, so that a
        # `vigil.exe` already there is replaced at once, never half written
        $new = Join-Path $dir '.vigil.new.exe'
        Copy-Item $exe $new -Force
        Move-Item $new (Join-Path $dir 'vigil.exe') -Force

        # the editor support runs `vigil lsp`, so `vigil` must be on the PATH
        # the editors see, which the end of this function arranges
        if ($editorsWanted -ne 'none') {
            if (($env:Path -split ';') -notcontains $dir) { $env:Path = "$env:Path;$dir" }
            try {
                Install-Editors $editorsWanted $base $tmp
            } catch {
                Say "the editor support was not installed: $_"
            }
        }
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }

    $installed = & (Join-Path $dir 'vigil.exe') --version 2>$null
    if (-not $installed) { $installed = 'vigil.exe' }
    Say "installed $installed in $dir"

    # the user's PATH, kept in the registry, and this session's
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($userPath -split ';' | Where-Object { $_ })
    if ($entries -notcontains $dir) {
        [Environment]::SetEnvironmentVariable('Path', (($entries + $dir) -join ';'), 'User')
        Say "added $dir to the user's PATH; open a new terminal to use vigil"
    }
    if (($env:Path -split ';') -notcontains $dir) {
        $env:Path = "$env:Path;$dir"
    }

    $clang = if ($env:VIGIL_CLANG) { $env:VIGIL_CLANG } else { 'clang' }
    if (-not (Get-Command $clang -ErrorAction SilentlyContinue)) {
        Say 'clang not found: needed only for `vigil build` to objects through LLVM (winget install LLVM.LLVM)'
    }
}

Install-Vigil
