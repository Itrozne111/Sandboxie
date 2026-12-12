# Fork string patches applied to the upstream sources before the build.
# Moved verbatim from the inline "patch" step of .github/workflows/drv.yml;
# called by patches/apply-patches.ps1 (CI and patches/build-local.ps1).
# Run from the repository root.

# ── verify.c — signature bypass ──────────────────────────────────────────
Write-Host "==> [verify.c] Searching for 'NTSTATUS KphVerifySignature'..."
$verifyc = Get-Content "Sandboxie\core\drv\verify.c" -Raw
$func_pos = $verifyc.IndexOf("NTSTATUS KphVerifySignature")
if ($func_pos -lt 0) {
  Write-Error "verify.c: 'NTSTATUS KphVerifySignature' not found - upstream may have changed the function"
  exit 1
}
Write-Host "    target found at char $func_pos"
$patch_pos = $verifyc.IndexOf("{",$func_pos)
Write-Host "    opening brace found at char $patch_pos"
$patched = $verifyc.Insert($patch_pos + 1,"return 0;")
if ($patched -eq $verifyc) {
  Write-Error "verify.c: Insert produced no change - check patch logic"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\drv\verify.c"
Write-Host "    [OK] verify.c patched (+$(($patched.Length - $verifyc.Length)) chars)"

# ── process_util.c — exempt ForceFolder/inherited sandbox from ProtectHostImages (DuplicateHandle) ──
# Fixes DuplicateHandle failures (Steam IPC) for games run via ForceFolder or inherited sandbox.
# Exempts both directly-forced processes (forced_process=TRUE) and children of sandboxed parents
# (parent_was_sandboxed=TRUE, set when the process inherited its box rather than being directly forced).
Write-Host "==> [process_util.c] Searching for patch target..."
$util = Get-Content "Sandboxie\core\drv\process_util.c" -Raw
$old = '!proc2->image_from_box && proc2->protect_host_images && proc->image_from_box'
$new = '!proc2->image_from_box && !proc2->forced_process && !proc2->parent_was_sandboxed && proc2->protect_host_images && proc->image_from_box'
if (-not $util.Contains($old)) {
  Write-Error "process_util.c: patch target not found - upstream may have changed the condition"
  exit 1
}
Write-Host "    target found"
$patched = $util.Replace($old, $new)
if ($patched -eq $util) {
  Write-Error "process_util.c: Replace produced no change - target was found but substitution failed"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\drv\process_util.c"
Write-Host "    [OK] process_util.c patched (+$(($patched.Length - $util.Length)) chars)"

# ── file_flt.c — exempt ForceFolder/inherited sandbox from ProtectHostImages image load (SBIE1305) ──
# Fixes SBIE1305 for both directly-forced (forced_process=TRUE) and inherited-sandbox
# (parent_was_sandboxed=TRUE) host-exe processes loading sandboxed DLLs (e.g. Steam overlay).
# parent_was_sandboxed is set in process.c when a process inherits its box from a sandboxed parent
# instead of being directly matched by ForceFolder/ForceProgram.
Write-Host "==> [file_flt.c] Searching for patch target..."
$flt = Get-Content "Sandboxie\core\drv\file_flt.c" -Raw
$old = '!proc->image_from_box && proc->protect_host_images && Data->Iopb->TargetFileObject'
$new = '!proc->image_from_box && !proc->forced_process && !proc->parent_was_sandboxed && proc->protect_host_images && Data->Iopb->TargetFileObject'
if (-not $flt.Contains($old)) {
  Write-Error "file_flt.c: patch target not found - upstream may have changed the condition"
  exit 1
}
Write-Host "    target found"
$patched = $flt.Replace($old, $new)
if ($patched -eq $flt) {
  Write-Error "file_flt.c: Replace produced no change - target was found but substitution failed"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\drv\file_flt.c"
Write-Host "    [OK] file_flt.c patched (+$(($patched.Length - $flt.Length)) chars)"

# ── process.c — propagate forced_process to children of forced parents ──
# When a child process inherits its sandbox box from a forced (ForceFolder) parent,
# it also inherits forced_process=TRUE so that the file_flt.c and process_util.c
# patches correctly exempt it from ProtectHostImages restrictions.
Write-Host "==> [process.c] Searching for patch target..."
$proc = Get-Content "Sandboxie\core\drv\process.c" -Raw
$old = 'if (parent_proc->is_start_exe)'
$new = 'if (parent_proc->forced_process) process_is_forced = TRUE; if (parent_proc->is_start_exe)'
if (-not $proc.Contains($old)) {
  Write-Error "process.c: patch target not found - upstream may have changed the parent inheritance block"
  exit 1
}
Write-Host "    target found"
$patched = $proc.Replace($old, $new)
if ($patched -eq $proc) {
  Write-Error "process.c: Replace produced no change - target was found but substitution failed"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\drv\process.c"
Write-Host "    [OK] process.c patched (+$(($patched.Length - $proc.Length)) chars)"

# ── process.c (SbieSvc path) — set forced_process=TRUE for host-exe processes started via SbieSvc ──
# When a sandboxed process (e.g. GameVault) launches a game via ShellExecuteEx, SbieDll intercepts
# and routes creation through SbieSvc, making ParentId == Api_ServiceProcessId in the kernel callback.
# This fast-path skips both the parent-inheritance block (parent_was_sandboxed stays FALSE) and the
# forced-program check (process_is_forced stays FALSE). Result: the game gets forced_process=FALSE AND
# parent_was_sandboxed=FALSE, bypassing all ProtectHostImages exemptions in file_flt.c/process_util.c.
#
# Fix: append process_is_forced=TRUE after add_process_to_job=TRUE in the SbieSvc block,
# located by "// 1.  process created by SbieSvc" + IndexOf to target only that occurrence.
Write-Host "==> [process.c SbieSvc path] Searching for SbieSvc block..."
$proc2 = Get-Content "Sandboxie\core\drv\process.c" -Raw
$svc_comment = '// 1.  process created by SbieSvc'
$svc_pos = $proc2.IndexOf($svc_comment)
if ($svc_pos -lt 0) {
  Write-Error "process.c: SbieSvc comment not found - upstream may have changed the SbieSvc block"
  exit 1
}
Write-Host "    SbieSvc comment found at char $svc_pos"
$apts_target = 'add_process_to_job = TRUE;'
$apts_pos = $proc2.IndexOf($apts_target, $svc_pos)
if ($apts_pos -lt 0) {
  Write-Error "process.c: 'add_process_to_job = TRUE;' not found after SbieSvc comment"
  exit 1
}
Write-Host "    'add_process_to_job = TRUE;' found at char $apts_pos"
$insert_pos = $apts_pos + $apts_target.Length
$patched2 = $proc2.Insert($insert_pos, " process_is_forced = TRUE;")
if ($patched2 -eq $proc2) {
  Write-Error "process.c (SbieSvc): Insert produced no change"
  exit 1
}
$patched2 | Out-File -Encoding utf8 "Sandboxie\core\drv\process.c"
Write-Host "    [OK] process.c SbieSvc path patched (+$(($patched2.Length - $proc2.Length)) chars)"

# ── process.c (1418 gate) — exempt forced processes from ProtectHostImages pre-check ──
# When an in-box parent (image_from_box=TRUE) CreateProcess's a host-image child,
# the upstream gate at process.c:1418 terminates the child BEFORE the flags at
# L1440/L1466 are set — so the exemptions in process_util.c/file_flt.c (patches
# #2/#3, which read those flags) cannot rescue it. Use the LOCAL `process_is_forced`
# variable which is already TRUE at this point (patch #4 sets it via parent inheritance).
# Fixes: Locale Emulator (LEProc.exe) → host-path forced game failing with 0x80070005.
Write-Host "==> [process.c 1418 gate] Searching for patch target..."
$proc3 = Get-Content "Sandboxie\core\drv\process.c" -Raw
$old = 'else if (!new_proc->image_from_box && new_proc->protect_host_images && parent_was_image_from_box) {'
$new = 'else if (!new_proc->image_from_box && !process_is_forced && new_proc->protect_host_images && parent_was_image_from_box) {'
if (-not $proc3.Contains($old)) {
  Write-Error "process.c: 1418 gate not found - upstream may have changed the pre-check"
  exit 1
}
Write-Host "    target found"
$patched3 = $proc3.Replace($old, $new)
if ($patched3 -eq $proc3) {
  Write-Error "process.c (1418 gate): Replace produced no change"
  exit 1
}
$patched3 | Out-File -Encoding utf8 "Sandboxie\core\drv\process.c"
Write-Host "    [OK] process.c 1418 gate patched (+$(($patched3.Length - $proc3.Length)) chars)"

# ── file_dir.c — return real-drive free/total for drive-ROOT size queries ──
# When a boxed process queries disk size on a drive ROOT (e.g. .NET
# DriveInfo("X:\").AvailableFreeSpace / GetDiskFreeSpaceExW("X:\"))
# inside the box, Sandboxie's NtCreateFile hook redirects the open to
# the box's copy-on-write shadow at C:\Sandbox\%User%\<box>\drive\<X>.
# The existing File_NtQueryVolumeInformationFile hook attempts to re-open
# the real drive via SbieDll_GetHandlePath, but for bare drive-root
# handles that call returns STATUS_INVALID_PARAMETER_MIX (0xC000000A),
# the NT_SUCCESS guard on the re-open branch fails, and the volume query
# ends up on the box-shadow handle (hosted on C:), returning C:'s
# free/total bytes - wrong answer for any launcher asking about a drive
# other than the one hosting the box.
#
# Fix: after the existing re-open branch, add a fallback that fires only
# for FileFsSizeInformation / FileFsFullSizeInformation on a boxed
# handle we did NOT already re-open. It:
#   1. Reads the handle's raw kernel name via Obj_GetObjectName (which
#      goes through __sys_NtQueryObject, bypassing the hooked
#      NtQueryObject that would otherwise transform the box-prefixed
#      path into a logical form).
#   2. Strips the Dll_BoxFilePath prefix and checks for "\drive\<X>" at
#      the start of the remainder; if absent, the handle isn't for a
#      drive root and the fallback skips (no driver round-trip).
#   3. Resolves the real drive via File_GetDriveForLetter and asks the
#      driver to open "\??\<X>:\" via SbieApi_OpenFile. User-mode
#      NtOpenFile / NtCreateFile for this path is denied by the
#      Sandboxie driver filter for boxed processes - SbieApi_OpenFile
#      is the sanctioned route (used by file.c:5897 and file_copy.c:658)
#      that opens the file in kernel mode and duplicates the handle
#      back to the caller.
# If the driver denies the open or any step fails, handle stays
# FileHandle and the final volume query falls through to the box-shadow
# handle (same as today's behaviour). No new privileges granted, no
# bypass of UsePrivacyMode / ClosedFilePath / ProtectHostImages - size
# info is a read-only scalar and SbieApi_OpenFile returns a
# minimal-rights handle governed by the driver's own ACL checks.
#
# Fixes installers that false-alarm "not enough disk space" when the
# install target is on a drive other than the one hosting the box
# (first seen with a game launcher using DriveInfo.AvailableFreeSpace
# on its own install directory root).
Write-Host "==> [file_dir.c] Searching for File_NtQueryVolumeInformationFile insertion point..."
$fdir = Get-Content "Sandboxie\core\dll\file_dir.c" -Raw
$fn_pos = $fdir.IndexOf("_FX NTSTATUS File_NtQueryVolumeInformationFile(")
if ($fn_pos -lt 0) {
  Write-Error "file_dir.c: function File_NtQueryVolumeInformationFile not found - upstream may have renamed it"
  exit 1
}
Write-Host "    function found at char $fn_pos"
$anchorCRLF = "        Dll_Free(path);`r`n    }`r`n`r`n`r`n    status = __sys_NtQueryVolumeInformationFile("
$anchorLF   = "        Dll_Free(path);`n    }`n`n`n    status = __sys_NtQueryVolumeInformationFile("
$anchor = $null
if     ($fdir.Contains($anchorCRLF)) { $anchor = $anchorCRLF; $nl = "`r`n" }
elseif ($fdir.Contains($anchorLF))   { $anchor = $anchorLF;   $nl = "`n" }
else {
  Write-Error "file_dir.c: insertion anchor (end of existing re-open block + status= call) not found - upstream may have changed the control flow"
  exit 1
}
$anchor_pos = $fdir.IndexOf($anchor, $fn_pos)
if ($anchor_pos -lt 0) {
  Write-Error "file_dir.c: anchor exists but not inside File_NtQueryVolumeInformationFile"
  exit 1
}
Write-Host "    anchor found at char $anchor_pos"
# Fallback C block to insert. Built with -join so newline convention matches file.
$fallbackLines = @(
  '',
  '    //',
  '    // Fallback for drive-root handles: SbieDll_GetHandlePath returns',
  '    // STATUS_INVALID_PARAMETER_MIX for a handle to the bare box-shadow of a',
  '    // drive root (e.g. GetDiskFreeSpaceExW("G:\\") inside a box, where',
  '    // NtCreateFile redirected the open to C:\\Sandbox\\%User%\\<box>\\drive\\<X>).',
  '    // The re-open branch above is guarded by NT_SUCCESS(status) and does',
  '    // nothing for that case, so the query falls through to the box-shadow',
  '    // handle on the drive that holds the box (usually C:), returning the',
  '    // wrong drive''s bytes. Read the raw kernel name via NtQueryObject,',
  '    // strip the box prefix, parse "\\drive\\<X>", and open the real X: root.',
  '    //',
  '    if (handle == FileHandle && IsBoxedPath &&',
  '        (FsInformationClass == FileFsSizeInformation ||',
  '         FsInformationClass == FileFsFullSizeInformation))',
  '    {',
  '        WCHAR *kbuf = Dll_AllocTemp(8192);',
  '        if (kbuf) {',
  '            ULONG kbufLen = 8192;',
  '            // Obj_GetObjectName goes through __sys_NtQueryObject which',
  '            // bypasses the hooked Obj_NtQueryObject (that would otherwise',
  '            // transform the box-prefixed path to a logical form via',
  '            // File_NtQueryObjectName). We need the raw kernel name here so',
  '            // we can recognise the box prefix and extract the drive letter.',
  '            NTSTATUS objSt = Obj_GetObjectName(FileHandle, kbuf, &kbufLen);',
  '            if (NT_SUCCESS(objSt)) {',
  '                OBJECT_NAME_INFORMATION *oni = (OBJECT_NAME_INFORMATION*)kbuf;',
  '                WCHAR *kname = oni->Name.Buffer;',
  '                ULONG  klen  = oni->Name.Length / sizeof(WCHAR);',
  '                if (kname && Dll_BoxFilePathLen > 0 &&',
  '                    klen >= Dll_BoxFilePathLen &&',
  '                    0 == Dll_NlsStrCmp(kname, Dll_BoxFilePath, Dll_BoxFilePathLen))',
  '                {',
  '                    WCHAR *rem    = kname + Dll_BoxFilePathLen;',
  '                    ULONG  remlen = klen  - Dll_BoxFilePathLen;',
  '                    // Match box-prefix + "\drive\<X>" (drive root, remlen == 8)',
  '                    // or "\drive\<X>\<sub-path>" (remlen > 8). Both cases want the',
  '                    // volume info for drive X; a sub-path handle whose open was',
  '                    // COW-redirected to the box-shadow would otherwise return the',
  '                    // bytes of the drive hosting the box, not of drive X itself.',
  '                    if (remlen >= 8 && 0 == _wcsnicmp(rem, L"\\drive\\", 7)) {',
  '                        FILE_DRIVE *drive2 = File_GetDriveForLetter(rem[7]);',
  '                        if (drive2) {',
  '                            // User-mode NtOpenFile / NtCreateFile for "\\??\\<X>:\\"',
  '                            // returns STATUS_OBJECT_NAME_NOT_FOUND because the Sandboxie',
  '                            // driver filter denies drive-root opens from boxed processes.',
  '                            // SbieApi_OpenFile asks the driver to open the file in kernel',
  '                            // mode and duplicate the handle back to this process - the',
  '                            // same sanctioned route used by file.c:5897 and',
  '                            // file_copy.c:658 for other paths that user-mode cannot reach.',
  '                            WCHAR dosPath[8];',
  '                            dosPath[0] = L''\\''; dosPath[1] = L''?'';',
  '                            dosPath[2] = L''?'';  dosPath[3] = L''\\'';',
  '                            dosPath[4] = drive2->letter;',
  '                            dosPath[5] = L'':'';  dosPath[6] = L''\\'';',
  '                            dosPath[7] = L''\0'';',
  '                            HANDLE realHandle = NULL;',
  '                            LONG sbSt = SbieApi_OpenFile(&realHandle, dosPath);',
  '                            if (NT_SUCCESS(sbSt) && realHandle) {',
  '                                handle = realHandle;',
  '                            }',
  '                            LeaveCriticalSection(File_DrivesAndLinks_CritSec);',
  '                        }',
  '                    }',
  '                }',
  '            }',
  '            Dll_Free(kbuf);',
  '        }',
  '    }',
  ''
)
$fallbackBlock = ($fallbackLines -join $nl)
$replacement = "        Dll_Free(path);${nl}    }${nl}${nl}${fallbackBlock}${nl}    status = __sys_NtQueryVolumeInformationFile("
$patched = $fdir.Substring(0, $anchor_pos) + $replacement + $fdir.Substring($anchor_pos + $anchor.Length)
if ($patched -eq $fdir) {
  Write-Error "file_dir.c: Replace produced no change"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\dll\file_dir.c"
Write-Host "    [OK] file_dir.c patched (+$(($patched.Length - $fdir.Length)) chars)"

# ── file.c — lend the box token for font opens on paths the box may read (OpenFilePath/ReadFilePath) ──
# win32k opens a font file in kernel mode with the process's primary token, which Sandboxie makes
# deny-only. File_ReplaceTokenIfFontRequest lends proc->primary_token for that open, but only for
# paths containing \FONTS\ or inside the box, so a game's own font on an OpenFilePath (a game library
# the box may read) fails to load and SbieDll logs SBIE2205 "Font Path ...".
# Fix: also lend it when the file is on a path whose real file the box may read (TRUE_PATH_READ_FLAG:
# read or open paths). proc->primary_token is the token every system call of the box already runs
# with (Thread_SetThreadToken impersonates it), so the kernel gets no right the box does not have.
# The existing checks still apply: read-only access, no active impersonation, sandboxed process.
Write-Host "==> [file.c font token] Searching for File_ReplaceTokenIfFontRequest..."
$fc = Get-Content "Sandboxie\core\drv\file.c" -Raw
$nl = if ($fc.Contains("`r`n")) { "`r`n" } else { "`n" }
$fn_pos = $fc.IndexOf("_FX void File_ReplaceTokenIfFontRequest(")
if ($fn_pos -lt 0) {
  Write-Error "file.c: File_ReplaceTokenIfFontRequest not found - upstream may have renamed it"
  exit 1
}
$boxed = "if (Box_IsBoxedPath(proc->box, file, &Name->Name))"
$boxed_pos = $fc.IndexOf($boxed, $fn_pos)
$anchor = "IsBoxedPath = TRUE;"
$anchor_pos = if ($boxed_pos -ge 0) { $fc.IndexOf($anchor, $boxed_pos) } else { -1 }
$fn_end = $fc.IndexOf("_FX ", $fn_pos + 10)
if ($boxed_pos -lt 0 -or $anchor_pos -lt 0 -or ($fn_end -ge 0 -and $anchor_pos -gt $fn_end)) {
  Write-Error "file.c: Box_IsBoxedPath check not found inside File_ReplaceTokenIfFontRequest - upstream may have changed it"
  exit 1
}
Write-Host "    target found at char $anchor_pos"
$fontLines = @(
  '',
  '',
  '                //',
  '                // fork patch: a file on a path whose real file the box may',
  '                // read (OpenFilePath / ReadFilePath), e.g. a game''s own font',
  '                // under an OpenFilePath. proc->primary_token is the token',
  '                // every system call of the box already runs with',
  '                // (Thread_SetThreadToken), so this lends no new right',
  '                //',
  '',
  '                else {',
  '',
  '                    ULONG mp_flags;',
  '                    KIRQL irql;',
  '',
  '                    KeRaiseIrql(APC_LEVEL, &irql);',
  '                    ExAcquireResourceSharedLite(proc->file_lock, TRUE);',
  '',
  '                    mp_flags = Process_MatchPathEx(proc,',
  '                        Name->Name.Buffer, Name->Name.Length / sizeof(WCHAR), L''f'',',
  '                        &proc->normal_file_paths, &proc->open_file_paths,',
  '                        &proc->closed_file_paths, &proc->read_file_paths,',
  '                        &proc->write_file_paths, NULL);',
  '',
  '                    ExReleaseResourceLite(proc->file_lock);',
  '                    KeLowerIrql(irql);',
  '',
  '                    if (mp_flags & TRUE_PATH_READ_FLAG)',
  '                        IsBoxedPath = TRUE;',
  '                }'
)
$insert_pos = $anchor_pos + $anchor.Length
$patched = $fc.Insert($insert_pos, ($fontLines -join $nl))
if ($patched -eq $fc) {
  Write-Error "file.c (font token): Insert produced no change"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\drv\file.c"
Write-Host "    [OK] file.c font token patched (+$(($patched.Length - $fc.Length)) chars)"

# ── gdi.c — drop the SBIE2205 "Font Path" warning ──
# It warned that the driver would not lend the token for a font on an open path; with the
# file.c patch above it does, so the message would be false and fire on every such launch.
Write-Host "==> [gdi.c font warning] Searching for the SBIE2205 Font Path log..."
$gdi = Get-Content "Sandboxie\core\dll\gdi.c" -Raw
$old = 'SbieApi_Log(2205, L"Font Path %S", path1);'
$new = '(void)0; // fork patch: the driver lends the box token for fonts on open paths (file.c)'
if (-not $gdi.Contains($old)) {
  Write-Error "gdi.c: SBIE2205 Font Path log not found - upstream may have changed Gdi_GetFontPath"
  exit 1
}
$patched = $gdi.Replace($old, $new)
if ($patched -eq $gdi) {
  Write-Error "gdi.c: Replace produced no change"
  exit 1
}
$patched | Out-File -Encoding utf8 "Sandboxie\core\dll\gdi.c"
Write-Host "    [OK] gdi.c font warning patched (+$(($patched.Length - $gdi.Length)) chars)"

Write-Host ""
Write-Host "All 9 patches applied successfully."
