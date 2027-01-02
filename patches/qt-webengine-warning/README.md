# qt-webengine-warning

Stops SBIE2189 ("QtWebEngineProcess.exe is likely a Chromium-based application, but the image type is not Chrome") for Qt WebEngine apps.

Qt WebEngine (PySide, PyQt, any Qt app with a web view) hosts Chromium inside the app's own exe and starts `QtWebEngineProcess.exe` with Chromium switches. Sandboxie only gives an app the Chrome image type when it finds `chrome_*.pak`, `resources.pak` or `chrome_elf.dll` beside the exe (or a loaded `chrome_elf.dll`); Qt keeps its files elsewhere, so the host stays "unspecified" and `Proc_CreateProcessInternalW` logs the warning on every start. The apps work without the Chrome hacks, so the warning is a false positive.

`0001-skip-sbie2189-for-qtwebengineprocess.patch` adds `Proc_IsQtWebEngineHelper` and skips the warning only when both hold:

- the child exe is named `QtWebEngineProcess.exe`, and
- it sits in the same folder as a `Qt6WebEngineCore.dll` / `Qt5WebEngineCore.dll` (or the `d` debug builds) that the starting process has loaded.

Qt starts the child as `<dir>\.\QtWebEngineProcess.exe`, so the child path goes through `GetFullPathNameW` before the folders are compared (a raw string compare never matched). Anything else, including a failed lookup or a path longer than MAX_PATH, keeps the warning. SBIE2189 is diagnostic only: it blocks nothing and changes no image type, token or hook, so the patch changes what is logged and nothing about isolation.
