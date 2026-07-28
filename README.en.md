# XUAT-Installer

Japanese version: [README.md](README.md)

A PowerShell script for managing XUnity.AutoTranslator kits and installing the matching setup into Unity game folders. It downloads BepInEx, MelonLoader, ReiPatcher, XUnity.AutoTranslator, and TMP font asset bundles from GitHub Releases, then deploys the layout that matches the target game.

Do not install this into games with online features or anti-cheat. In particular, do not use it with games protected by EAC, BattlEye, or similar systems.

## Requirements

- Windows PowerShell 5.1 or later
- Network access to GitHub Releases
- Write permission for the target game folder

If the unauthenticated GitHub API rate limit is too restrictive, set the `GITHUB_TOKEN` environment variable.

## Commands

```powershell
.\xuat.ps1 status
.\xuat.ps1 update
.\xuat.ps1 detect  "D:\Steam\steamapps\common\SomeGame"
.\xuat.ps1 install "D:\Steam\steamapps\common\SomeGame"
```

- `status`: Shows the current kit layout and versions.
- `update`: Downloads loaders and XUAT from the latest GitHub releases and builds or updates the local kit. It also downloads `TMP_Font_AssetBundles`.
- `detect`: Inspects a game folder and reports Mono/IL2CPP, x86/x64, and the Unity version.
- `install`: Deploys the matching kit into the game folder and places shared settings and dictionaries.

## Install Examples

```powershell
.\xuat.ps1 install "D:\Games\Foo\Foo.exe" -Loader melon -LinkDictionaries -Force
.\xuat.ps1 install "D:\Games\Foo" -TMPFont auto
.\xuat.ps1 install "D:\Games\Foo" -TMPFont arialuni_sdf_u2019
.\xuat.ps1 install "D:\Games\Foo" -DryRun
```

## Main Options

- `-KitRoot`: Location of the kit. Defaults to the folder that contains `xuat.ps1`.
- `-Loader`: Selects `auto`, `bepinex`, `melon`, or `reipatcher`.
- `-Language`: Target translation language. Used as the dictionary folder name. Defaults to `ja`.
- `-Force`: Overwrites an existing BepInEx or MelonLoader installation.
- `-LinkDictionaries`: Places shared dictionaries as hard links instead of copies. This only works on the same drive.
- `-IncludePrerelease`: Allows prereleases during `update` for assets other than IL2CPP as well.
- `-TMPFont`: Selects `auto`, `none`, or an explicit font asset bundle file name.
- `-DryRun`: Prints the planned actions without writing files.

## Managed Files

The script creates and updates `_cache`, `_Shared`, and `kit-state.json` under the kit root. `_Shared` contains common dictionaries and TMP font asset bundles. During installation, the script deploys the loader and XUnity.AutoTranslator files that match the detected runtime and architecture.
