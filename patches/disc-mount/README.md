# Disc mounts inside a box

Old games often want their CD in the drive: setups that ask for disc 2, games that read data or check the label at
startup. This patch lets a box use ISO and UDF images as real CD-ROM drives. The drive letter exists only for the
processes of that box. Nothing outside the box sees it, and the box gets no access to other drives or devices.

## How it works

SbieSvc attaches the image with Windows' VirtualDisk API, read-only and without a drive letter, so Windows creates a
normal `\Device\CdRomN` that no host program can see under a letter. SbieSvc then gives the box its own DosDevices
directory (a copy of the session's drive links plus the new letter, `Q:` by default) and sets it as the device map of
every process in that box. That map is what `GetLogicalDrives` and `GetDriveType` read.

In a hardened box (security or privacy mode) the process token is a restricted one, and on every system call the
driver runs the thread with the box's real token. Windows then looks up `\??\Q:` in the user's logon session, not in
the process device map, so the kernel never finds the letter. SbieDll therefore doesn't look the letter up: it asks
the driver which device belongs to each of the box's disc letters, puts that in its drive table, and passes paths on
to the kernel as `\Device\CdRomN\...`. That covers files, directories, the raw drive (`\\.\Q:`) and starting a
program from the disc, where the image path goes to `NtCreateUserProcess` as a device path. `QueryDosDevice("Q:")`
still fails in such a box.

The driver keeps a short list of "disc devices of box X in session Y". Only SbieSvc can change it. Processes of that
box may open those devices: the files on them for reading, the device itself for disc checks and SCSI pass-through
(the attach itself is read-only). Sandboxie does not otherwise filter CD-ROM devices, so the driver also closes a
registered disc device to every other box, which would else read it by its `\Device\CdRomN` name. The raw-disk block
is unchanged: `\??\X:` raw opens stay blocked and `AllowRawDiskRead` keeps its meaning (SbieDll opens the box's own
disc by its device path). These grants override a `ClosedFilePath` that names the box's own disc device.

## When a disc gets mounted

- A game is started from a game folder (a direct subfolder of a `DiscGameRoot`) that has `_disc\*.iso` in it. SbieDll
  asks SbieSvc to mount those images before the game's own code runs. They belong to that process and every process
  it starts (also from outside the game folder, so a launcher can start the game and exit), and go away when the
  last of them exits. This hooks the exe's entry point, which Windows skips for a .NET (IL-only) exe, so a .NET game
  needs `Start.exe /disc:` instead.
- The host runs `Start.exe /box:<box> /disc:Q:=<image> <program>`. `/disc-swap:Q:=<image>` puts a different disc in
  the same drive (for "insert disc 2"), and `/disc-unmount:Q:` or `/disc-unmount:*` takes discs out. These mounts stay
  until they are unmounted or the box empties.

A swap attaches the new image as a new CD-ROM device and then moves the letter to it; if anything fails, the letter
keeps the old disc. Programs see a drive go away and another appear, not a media change in the same drive: a handle
still open on the old disc fails like one on a removed drive, and `IOCTL_STORAGE_CHECK_VERIFY` pollers see removal.

Several discs can be mounted at once. Letters start at `DiscFirstLetter` and take the next free one, in file name
order, so a game gets the same letter at install time and when it is played, as long as no other disc game holds it.

## Which images are allowed

Boxed programs can often write to the game library folders, so a game could plant an image of its own and have the kernel parse
it. To stop that, images are only taken from places the box can read but not write, and that includes the folders
themselves: a box that may rename `Extract` could fill a folder of its own and rename it to `Extract`.

```
ReadFilePath=X:\Library\Downloads\*\Extract
ReadFilePath=X:\Library\Downloads\*\Extract\*
ReadFilePath=X:\Library\Installations\*\_disc
ReadFilePath=X:\Library\Installations\*\_disc\*
```

The host fills those folders (the library client's extraction, and the install tooling copying discs into `_disc`).
SbieSvc checks every image against the box's own rules: the image and every folder between it and the game or title
folder must be read-only for the box, or the mount is refused. For a host request the rules are those of a running
process of the box; when none runs, the host's choice stands. SbieSvc also checks that the image is a local path under
a `DiscImageRoot` before it opens anything, takes the real path from the open file (so junctions can't point
elsewhere), looks for an ISO 9660 or UDF signature, and keeps the file open without write sharing while it is mounted.

Only ISO and UDF images are mounted. Raw `bin`/`img`, `ccd`, `mdf`, `nrg` and CHD images are converted when the
library is prepared: the data track becomes an `.iso`, CD audio tracks become FLAC files, and a `.cue` lists them.
The music is not this patch's business: a CD-audio emulation DLL beside the game (a `winmm.dll` wrapper such as
Direct-WinMM, playing `Music\TrackNN.flac`) answers the game's MCI `cdaudio` calls.

## Two fixes that came with it

- **Folder rules under rule specificity.** With `UseRuleSpecificity`, `ReadFilePath=X:\Folder\*` lost to a broader
  `OpenFilePath=X:\*` for the folder `X:\Folder` itself (an "aux" match), so a read-only folder could still be
  renamed or replaced. A folder now stays read-only when a longer read rule covers it
  (`Pattern_ReadCoversFolder`). The image checks above depend on it.
- **Profile folders in a privacy-mode listing.** In privacy mode, listing `C:\Users` showed none of the box's own
  profile folders: the listing is built from the path rules, and the box's user, Public and All Users folders are
  mapped rather than ruled. Old setups that create a Start Menu group check each folder by listing its parent, decided
  `C:\Users\<name>` was missing, failed to create it and aborted. Those folders are now listed under their parent.

## Settings

All in the box section of `Sandboxie.ini`. The feature is off until `DiscImageRoot` is set.

```
DiscImageRoot=X:\Library\Installations
DiscImageRoot=X:\Library\Downloads
DiscGameRoot=X:\Library\Installations
DiscFirstLetter=Q
```

## Building the patch

The patch is a plain `git diff` of the source changes against the upstream commit the work started from:

```
git diff <base> -- Sandboxie SandboxieTools > patches/disc-mount/0001-box-disc-mount.patch
```

`patches/disc-mount/make-patch.ps1` writes it from the source changes of a checkout (it uses a temporary git index).
`patches/apply-patches.ps1` applies it after the string patches, with `git apply --check` first; a tree that already
has the changes (a development checkout) is detected and left as it is. If a new upstream breaks the patch, the CI
build stops. Regenerate the patch on the new upstream instead of editing hunks by hand. `patches/build-local.ps1`
builds the patched tree locally. Only `patches/` and the workflows are committed: the fork's master is upstream plus
those, so source edits made while working on the patch go into the patch file, not into a commit.

Tests live in `patches/disc-mount/tests/`: `build-policy-test.ps1` for the pure helper functions, `Run-DiscTests.ps1`
for end-to-end checks against an installed build. The end-to-end run needs the Visual Studio C++ tools: its stand-in
game (`discgame.c`) has to be a native exe.
