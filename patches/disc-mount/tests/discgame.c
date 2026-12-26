// A native stand-in for a game, used by Run-DiscTests.ps1: discgame.exe [-nowait] <probe.ps1> [probe arguments]
// starts the probe with 64-bit Windows PowerShell and returns its exit code (with -nowait it exits at once
// and leaves the probe running, like a launcher that starts the real game).  It has to be native:
// for an IL-only (.NET) exe the loader skips the PE entry point, where SbieDll mounts the game's discs.

#include <windows.h>
#include <stdio.h>
#include <wchar.h>

int wmain(void)
{
    wchar_t ps[MAX_PATH], *args = GetCommandLineW(), *cmd;
    size_t len;
    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    DWORD code = 1;
    BOOL nowait = FALSE;

    // skip our own name
    if (*args == L'"') {
        args = wcschr(args + 1, L'"');
        args = args ? args + 1 : L"";
    } else {
        while (*args && *args != L' ')
            ++args;
    }
    while (*args == L' ')
        ++args;
    if (wcsncmp(args, L"-nowait ", 8) == 0) {
        nowait = TRUE;
        args += 8;
    }

    ExpandEnvironmentStringsW(L"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", ps, MAX_PATH);
    len = wcslen(ps) + wcslen(args) + 64;
    cmd = (wchar_t *)HeapAlloc(GetProcessHeap(), 0, len * sizeof(wchar_t));
    if (! cmd)
        return 1;
    swprintf(cmd, len, L"\"%s\" -NoProfile -ExecutionPolicy Bypass -File %s", ps, args);

    if (! CreateProcessW(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
        return 1;
    if (nowait)
        return 0;
    WaitForSingleObject(pi.hProcess, INFINITE);
    GetExitCodeProcess(pi.hProcess, &code);
    return (int)code;
}
