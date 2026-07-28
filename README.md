# XUAT-Installer

English version: [README.en.md](README.en.md)

XUnity.AutoTranslator 用の kit を管理し、Unity game folder を自動判別して導入する PowerShell script です。BepInEx、MelonLoader、ReiPatcher、XUnity.AutoTranslator、TMP font asset bundle を GitHub Releases から取得し、game に合う構成を展開します。

オンライン要素や anti-cheat を含む game には導入しないでください。特に EAC や BattlEye などが有効な game では使用しないでください。

## 必要環境

- Windows PowerShell 5.1 以降
- GitHub Releases へアクセスできる network
- 対象 game folder への write permission

GitHub API の未認証 rate limit が厳しい場合は、環境変数 `GITHUB_TOKEN` を設定してください。

## コマンド

```powershell
.\xuat.ps1 status
.\xuat.ps1 update
.\xuat.ps1 detect  "D:\Steam\steamapps\common\SomeGame"
.\xuat.ps1 install "D:\Steam\steamapps\common\SomeGame"
```

- `status`: 現在の kit 構成と version を表示します。
- `update`: GitHub の latest release から loader と XUAT を取得し、kit を構築または更新します。`TMP_Font_AssetBundles` も取得します。
- `detect`: game folder を解析し、Mono/IL2CPP、x86/x64、Unity version を表示します。
- `install`: 判別結果に対応する kit を game folder へ展開し、共通設定と辞書を配置します。

## Install examples

```powershell
.\xuat.ps1 install "D:\Games\Foo\Foo.exe" -Loader melon -LinkDictionaries -Force
.\xuat.ps1 install "D:\Games\Foo" -TMPFont auto
.\xuat.ps1 install "D:\Games\Foo" -TMPFont arialuni_sdf_u2019
.\xuat.ps1 install "D:\Games\Foo" -DryRun
```

## 主な option

- `-KitRoot`: kit の置き場所です。既定は `xuat.ps1` が置かれている folder です。
- `-Loader`: `auto`, `bepinex`, `melon`, `reipatcher` から loader を指定します。
- `-Language`: 翻訳先言語です。辞書 folder 名に使われます。既定は `ja` です。
- `-Force`: 既存の BepInEx または MelonLoader を上書きします。
- `-LinkDictionaries`: 共通辞書を copy ではなく hard link で配置します。同一 drive の場合だけ有効です。
- `-IncludePrerelease`: `update` 時に IL2CPP 以外でも prerelease を許可します。
- `-TMPFont`: `auto`, `none`, または明示的な font asset bundle file name を指定します。
- `-DryRun`: 実際には書き込まず、実行予定の内容だけ表示します。

## 生成・管理される内容

script は kit root 配下に `_cache`, `_Shared`, `kit-state.json` を作成・更新します。`_Shared` には共通辞書や TMP font asset bundle が置かれます。game への install 時には、判別された runtime と architecture に合う loader と XUnity.AutoTranslator files が展開されます。
