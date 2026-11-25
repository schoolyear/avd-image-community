# Visual Studio Code

This layer installs Visual Studio Code in portable mode (`C:\VSCode`), without any language toolchain.

What it does:

- Installs VS Code from the official archive, version selected via the `vsCodeVersion` build parameter.
- Applies baseline settings: no welcome page, no extension recommendations, workspace trust disabled, AI/chat features disabled.
- Installs the extensions listed in `install_scripts/install_extensions_vscode.ps1` (by default only a color blindness friendly theme). Add language extensions there as needed.
- Adds desktop, Start Menu and taskbar shortcuts.
- On each session host, blocks inbound traffic for VS Code and warms it up so the first start is faster for students.

Combine it with a language layer (for example Python) if students need a toolchain.
