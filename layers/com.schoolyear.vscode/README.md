# Visual Studio Code

This layer installs Visual Studio Code in portable mode (`C:\VSCode`), without any language toolchain.

What it does:

- Installs VS Code from the official archive, version selected via the `vsCodeVersion` build parameter.
- Applies baseline settings: no welcome page, no extension recommendations, workspace trust disabled, VS Code auto update disabled.
- On each login, if the VDI browser sets `SY_AI_TOKEN` and `SY_AI_BASE_URL` (VDI browser 3.25.0 and later), fetches the models allowed for the exam from `<base>/models` and configures them in VS Code chat as custom endpoint models (`C:\VSCode\data\user-data\User\chatLanguageModels.json`). The request is retried with exponential back-off on network errors, 5xx and 429. If it still fails, the script fails. No GitHub sign-in is needed. Chat runs in the Local harness, because the Copilot harness requires a GitHub account.
- VS Code is pinned to a tested version. 1.148.0 hangs chat when no GitHub account is signed in.
- Installs the extensions listed in `install_scripts/install_extensions_vscode.ps1` (by default only a color blindness friendly theme). Add language extensions there as needed.
- Adds desktop, Start Menu and taskbar shortcuts.
- On each session host, blocks inbound traffic for VS Code and warms it up so the first start is faster for students.

Combine it with a language layer (for example Python) if students need a toolchain.
