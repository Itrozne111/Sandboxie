# AllowScreenCapturePath

`BlockScreenCapture=y` is a whole-box setting: it hooks `GetDC`, `GetWindowDC`, `GetDCEx`, `CreateDC("DISPLAY")` and
`PrintWindow` in every process of the box and hands back a dummy device context for the desktop and for windows outside
the box. That breaks programs that need a real display DC or real screen capture, for example a Chromium-based
program with an in-process GPU (QtWebEngine shows a black page and floods the console with `gl_factory_win` /
`SharedImageStub` errors), or a tool that captures a game window.

This patch adds `AllowScreenCapturePath`: a program whose full image path matches it is not restricted by
`BlockScreenCapture`. The rest of the box stays restricted.

```
BlockScreenCapture=y
AllowScreenCapturePath=G:\Games-Shared\GameVault\Installations\(8122)Sugoi Toolkit\Files\Code\Python311\python.exe
AllowScreenCapturePath=G:\Games-Shared\GameVault\Installations\(8122)Sugoi Toolkit\Files\Code\Python311\Lib\site-packages\PySide6\QtWebEngineProcess.exe
```

- The value is a path pattern with the usual `*` wildcard, case-insensitive, matched against the full image path as
  the process sees it (`G:\...`).
- `AllowScreenCapturePath=<program>,<path>` limits an entry to one program name, like other per-program settings.
- Repeat the line for more entries. Without `BlockScreenCapture=y` the setting does nothing.

## What changes

Only `Sandboxie/core/dll`: `gdi.c` and `gui.c` decide `Gui_UseBlockCapture` through the new `Gui_IsBlockCaptureEnabled()`
(`guiclass.c`, declared in `gui_p.h`) instead of reading `BlockScreenCapture` directly. A matching process gets no
capture hooks at all. The driver is untouched. `SbieSettings.ini` gets a `[AllowScreenCapturePath]` entry so the
setting is known to the schema. If the image path cannot be copied, the capture stays blocked.

## Security impact

A program matched by the setting can screenshot the desktop and windows outside the box, which is what
`BlockScreenCapture` exists to prevent. Keep the patterns to the exact executables that need it. A box that also has
`OpenFilePath` over the folder lets boxed code write there directly, so a pattern inside such a tree can be spoofed by
dropping a program at a matching path.

## Applying

`patches/apply-patches.ps1` applies it after `disc-mount` (folders in name order), on top of the string patches. The
patch is written against that state, so regenerate it from a tree that has the earlier patches applied, not from
upstream.
