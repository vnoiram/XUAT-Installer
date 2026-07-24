#Requires -Version 5.1

<#

.SYNOPSIS

    XUnity.AutoTranslator キット管理 / 自動判別導入スクリプト



.DESCRIPTION

    - update : GitHub の最新 Release からローダー + XUAT を取得し、キットを構築/更新する

               TMP_Font_AssetBundles も取得し、共有フォントを更新する

               (フォルダが無い場合は新規作成、既にある場合はバージョン差分がある時だけ再構築)

    - detect : ゲームフォルダを解析して Mono / IL2CPP / x86 / x64 / Unity バージョンを表示

    - install: 判別結果に対応するキットをゲームフォルダへ展開し、共通設定と辞書を配置

    - status : 現在のキットの構成とバージョンを表示



.EXAMPLE

    .\xuat.ps1 update

    .\xuat.ps1 detect  "D:\Steam\steamapps\common\SomeGame"

    .\xuat.ps1 install "D:\Steam\steamapps\common\SomeGame"

    .\xuat.ps1 install "D:\Games\Foo\Foo.exe" -Loader melon -LinkDictionaries -Force

    .\xuat.ps1 install "D:\Games\Foo" -TMPFont auto

    .\xuat.ps1 install "D:\Games\Foo" -TMPFont arialuni_sdf_u2019



.NOTES

    オンライン要素のあるゲーム (EAC/BattlEye 等) には絶対に導入しないこと。

#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('update', 'detect', 'install', 'status')]
    [string]$Command = 'status',

    [Parameter(Position = 1)]
    [string]$GamePath,

    # キットの置き場所。既定はこのスクリプトが置かれているフォルダ

    [string]$KitRoot = $PSScriptRoot,

    # auto = 判別結果に任せる / bepinex / melon / reipatcher で強制指定

    [ValidateSet('auto', 'bepinex', 'melon', 'reipatcher')]
    [string]$Loader = 'auto',

    # 翻訳先言語 (辞書フォルダ名に使用)

    [string]$Language = 'ja',

    # 既存の BepInEx / MelonLoader を上書きする

    [switch]$Force,

    # 共通辞書をコピーではなくハードリンクで配置する (同一ドライブのみ)

    [switch]$LinkDictionaries,

    # update 時に IL2CPP 以外も prerelease を許可する

    [switch]$IncludePrerelease,

    # TextMesh Pro フォント。auto=Unityバージョンから自動選択 / none=配置しない / ファイル名=明示指定

    [string]$TMPFont = 'auto',

    # 実際には書き込まず、やることだけ表示

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # Invoke-WebRequest の速度が数倍変わる

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

if ([string]::IsNullOrWhiteSpace($KitRoot)) { $KitRoot = (Get-Location).Path }
$CacheDir  = Join-Path $KitRoot '_cache'
$SharedDir = Join-Path $KitRoot '_Shared'
$TMPFontsDir = Join-Path $SharedDir 'TMP_Font_AssetBundles'
$StateFile = Join-Path $KitRoot 'kit-state.json'

# ---------------------------------------------------------------------------

# ログ

# ---------------------------------------------------------------------------

function Write-Step { param($m) Write-Host "==> $m" -ForegroundColor Cyan }
function Write-Ok   { param($m) Write-Host "    $m" -ForegroundColor Green }
function Write-Info { param($m) Write-Host "    $m" -ForegroundColor Gray }
function Write-Warn2{ param($m) Write-Host "[!] $m" -ForegroundColor Yellow }
function Write-Err  { param($m) Write-Host "[x] $m" -ForegroundColor Red }

# ---------------------------------------------------------------------------

# 取得元の定義

#   Pattern はリリース資産のファイル名にかける正規表現。

#   アセット名は将来変わる可能性があるので、緩めに書いてある。

# ---------------------------------------------------------------------------

$Sources = [ordered]@{
    'BepInEx5-x64'       = @{ Repo = 'BepInEx/BepInEx';                Pattern = '^BepInEx_(win_)?x64_5\..*\.zip$';        Pre = $false }
    'BepInEx5-x86'       = @{ Repo = 'BepInEx/BepInEx';                Pattern = '^BepInEx_(win_)?x86_5\..*\.zip$';        Pre = $false }
    'BepInEx6-IL2CPP-x64'= @{ Repo = 'BepInEx/BepInEx';                Pattern = 'IL2CPP.*win.*x64.*\.zip$';               Pre = $true  }
    'BepInEx6-IL2CPP-x86'= @{ Repo = 'BepInEx/BepInEx';                Pattern = 'IL2CPP.*win.*x86.*\.zip$';               Pre = $true  }
    'XUAT-BepInEx'       = @{ Repo = 'bbepis/XUnity.AutoTranslator';   Pattern = 'AutoTranslator-BepInEx-\d.*\.zip$';      Pre = $false }
    'XUAT-BepInEx-IL2CPP'= @{ Repo = 'bbepis/XUnity.AutoTranslator';   Pattern = 'AutoTranslator-BepIn.*IL2CPP.*\.zip$';   Pre = $false }
    'XUAT-MelonMod'      = @{ Repo = 'bbepis/XUnity.AutoTranslator';   Pattern = 'MelonMod.*\.zip$';                       Pre = $false }
    'XUAT-ReiPatcher'    = @{ Repo = 'bbepis/XUnity.AutoTranslator';   Pattern = 'ReiPatcher.*\.zip$';                     Pre = $false }
    'TMP-Font-AssetBundles'= @{ Repo = 'bbepis/XUnity.AutoTranslator'; Pattern = '^TMP_Font_AssetBundles.*\.zip$';          Pre = $false }
    'MelonLoader-x64'    = @{ Repo = 'LavaGang/MelonLoader';           Pattern = '^MelonLoader\.(Windows\.)?x64.*\.zip$';  Pre = $false }
    'MelonLoader-x86'    = @{ Repo = 'LavaGang/MelonLoader';           Pattern = '^MelonLoader\.(Windows\.)?x86.*\.zip$';  Pre = $false }
}

# キット名 -> 展開する資産の順序 (後勝ちで上書きされる)

$Kits = [ordered]@{
    'Mono-x64'   = @('BepInEx5-x64',        'XUAT-BepInEx')
    'Mono-x86'   = @('BepInEx5-x86',        'XUAT-BepInEx')
    'IL2CPP-x64' = @('BepInEx6-IL2CPP-x64', 'XUAT-BepInEx-IL2CPP')
    'IL2CPP-x86' = @('BepInEx6-IL2CPP-x86', 'XUAT-BepInEx-IL2CPP')
    'Melon-x64'  = @('MelonLoader-x64',     'XUAT-MelonMod')
    'Melon-x86'  = @('MelonLoader-x86',     'XUAT-MelonMod')
    'ReiPatcher' = @('XUAT-ReiPatcher')
}

# ---------------------------------------------------------------------------

# 状態ファイル

# ---------------------------------------------------------------------------

function Read-State {
    if (Test-Path $StateFile) {
        try { return (Get-Content $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { }
    }
    return (New-Object psobject)
}
function Write-State { param($state)
    if ($DryRun) { return }
    $state | ConvertTo-Json -Depth 5 | Set-Content -Path $StateFile -Encoding UTF8
}
function Set-Prop { param($obj, $name, $value)
    if ($obj.PSObject.Properties[$name]) { $obj.PSObject.Properties[$name].Value = $value }
    else { $obj | Add-Member -MemberType NoteProperty -Name $name -Value $value }
}
function Get-Prop { param($obj, $name)
    if ($obj -and $obj.PSObject.Properties[$name]) { return $obj.PSObject.Properties[$name].Value }
    return $null
}

# ---------------------------------------------------------------------------

# GitHub API

# ---------------------------------------------------------------------------

function Invoke-GitHub {
    param([string]$Url)
    $headers = @{ 'User-Agent' = 'xuat-kit-manager'; 'Accept' = 'application/vnd.github+json' }
    # レート制限 (未認証は 60req/h) が厳しい場合は環境変数 GITHUB_TOKEN を設定しておく

    if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
    return Invoke-RestMethod -Uri $Url -Headers $headers -Method Get
}

$script:ReleaseCache = @{}
function Get-Releases {
    param([string]$Repo)
    if ($script:ReleaseCache.ContainsKey($Repo)) { return $script:ReleaseCache[$Repo] }
    Write-Info "GitHub から $Repo のリリース一覧を取得中..."
    $rel = Invoke-GitHub "https://api.github.com/repos/$Repo/releases?per_page=30"
    $script:ReleaseCache[$Repo] = $rel
    return $rel
}

# 指定パターンに一致する資産を持つ最新リリースを探す

function Resolve-Asset {
    param([string]$Key)
    $src  = $Sources[$Key]
    $rels = Get-Releases $src.Repo
    $allowPre = $src.Pre -or $IncludePrerelease

    foreach ($r in $rels) {
        if ($r.draft) { continue }
        if ($r.prerelease -and -not $allowPre) { continue }
        $asset = $r.assets | Where-Object { $_.name -match $src.Pattern } | Select-Object -First 1
        if ($asset) {
            return [pscustomobject]@{
                Key   = $Key
                Tag   = $r.tag_name
                Name  = $asset.name
                Url   = $asset.browser_download_url
                Size  = $asset.size
                Pre   = [bool]$r.prerelease
            }
        }
    }
    return $null
}

function Save-Asset {
    param($Asset)
    if (-not (Test-Path $CacheDir) -and -not $DryRun) {
        New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null
    }
    $safeTag = ($Asset.Tag -replace '[^\w\.\-]', '_')
    $dest = Join-Path $CacheDir "$($Asset.Key)__$safeTag__$($Asset.Name)"
    if ((Test-Path $dest) -and ((Get-Item $dest).Length -eq $Asset.Size)) {
        Write-Info "キャッシュ済み: $($Asset.Name)"
        return $dest
    }
    Write-Info "ダウンロード: $($Asset.Name) ($([math]::Round($Asset.Size/1MB,1)) MB)"
    if ($DryRun) { return $dest }
    Invoke-WebRequest -Uri $Asset.Url -OutFile $dest -Headers @{ 'User-Agent' = 'xuat-kit-manager' }
    return $dest
}

function Expand-Into {
    param([string]$Zip, [string]$Dest)
    if ($DryRun) { Write-Info "(dry-run) 展開: $(Split-Path $Zip -Leaf) -> $Dest"; return }
    if (-not (Test-Path $Dest)) { New-Item -ItemType Directory -Path $Dest -Force | Out-Null }
    Expand-Archive -Path $Zip -DestinationPath $Dest -Force
}

# ---------------------------------------------------------------------------

# update : キットの構築 / 更新

# ---------------------------------------------------------------------------

function Update-Kits {
    Write-Step "キットを更新します: $KitRoot"
    foreach ($d in @($KitRoot, $CacheDir, $SharedDir)) {
        if (-not (Test-Path $d) -and -not $DryRun) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    Initialize-Shared

    $state    = Read-State
    $resolved = @{}
    $failed   = @()

    # 1) 全資産のバージョン解決

    foreach ($key in $Sources.Keys) {
        try {
            $a = Resolve-Asset $key
            if ($a) {
                $resolved[$key] = $a
                Write-Info ("{0,-22} {1} ({2})" -f $key, $a.Tag, $a.Name)
            } else {
                $failed += $key
                Write-Warn2 "$key : 条件に合う資産が見つかりませんでした (アセット名の変更かも)"
            }
        } catch {
            $failed += $key
            Write-Warn2 "$key : 取得失敗 - $($_.Exception.Message)"
        }
    }

    # 2) TMP フォントAssetBundleを共有フォルダへ更新

    if ($resolved.ContainsKey('TMP-Font-AssetBundles')) {
        $fontAsset = $resolved['TMP-Font-AssetBundles']
        $fontSig = "$($fontAsset.Tag)/$($fontAsset.Name)"
        $oldFontSig = Get-Prop $state 'TMP-Font-AssetBundles'
        if ((Test-Path $TMPFontsDir) -and $oldFontSig -eq $fontSig -and -not $Force) {
            Write-Ok "TMPフォント: 最新です"
        } else {
            Write-Step "TMPフォントAssetBundleを更新中..."
            $fontZip = Save-Asset $fontAsset
            if (-not $DryRun) {
                if (Test-Path $TMPFontsDir) { Remove-Item $TMPFontsDir -Recurse -Force }
                New-Item -ItemType Directory -Path $TMPFontsDir -Force | Out-Null
            }
            Expand-Into $fontZip $TMPFontsDir
            Repair-KitLayout $TMPFontsDir
            Set-Prop $state 'TMP-Font-AssetBundles' $fontSig
            Write-Ok "TMPフォント完了 ($($fontAsset.Tag))"
        }
    } else {
        Write-Warn2 "TMPフォントAssetBundleを取得できなかったため、フォント更新をスキップします。"
    }

    # 3) キットごとに差分チェック -> 再構築

    foreach ($kitName in $Kits.Keys) {
        $needs   = $Kits[$kitName]
        $kitDir  = Join-Path $KitRoot $kitName
        $missing = $needs | Where-Object { -not $resolved.ContainsKey($_) }
        if ($missing) {
            Write-Warn2 "$kitName : スキップ (未解決: $($missing -join ', '))"
            continue
        }

        $sig = ($needs | ForEach-Object { "$_=$($resolved[$_].Tag)/$($resolved[$_].Name)" }) -join '|'
        $old = Get-Prop $state $kitName

        if ((Test-Path $kitDir) -and $old -eq $sig -and -not $Force) {
            Write-Ok "$kitName : 最新です"
            continue
        }

        Write-Step "$kitName を構築中..."
        $zips = @()
        foreach ($k in $needs) { $zips += (Save-Asset $resolved[$k]) }

        if (-not $DryRun) {
            if (Test-Path $kitDir) { Remove-Item $kitDir -Recurse -Force }
            New-Item -ItemType Directory -Path $kitDir -Force | Out-Null
        }
        foreach ($z in $zips) { Expand-Into $z $kitDir }

        # BepInEx 6 の zip は中に BepInEx フォルダを含む構成のことがあるので正規化

        Repair-KitLayout $kitDir

        Set-Prop $state $kitName $sig
        Write-Ok "$kitName 完了 ($(($needs | ForEach-Object { $resolved[$_].Tag }) -join ' + '))"
    }

    Write-State $state
    if ($failed.Count -gt 0) {
        Write-Warn2 "未取得: $($failed -join ', ')"
        Write-Info  "BepInEx 6 (IL2CPP) は正式版が無い時期があります。その場合は https://builds.bepinex.dev から手動で IL2CPP-x64 フォルダに展開してください。"
    }
    Write-Step "完了"
}

# zip によっては 1階層余計にネストしていることがあるので、その場合は引き上げる

function Repair-KitLayout {
    param([string]$KitDir)
    if ($DryRun -or -not (Test-Path $KitDir)) { return }
    $entries = Get-ChildItem $KitDir -Force
    if ($entries.Count -eq 1 -and $entries[0].PSIsContainer) {
        $inner = $entries[0]
        # 中身が BepInEx / MelonLoader / winhttp.dll 等を持つなら 1階層上げる

        $probe = Get-ChildItem $inner.FullName -Force | Select-Object -ExpandProperty Name
        if ($probe -match '^(BepInEx|MelonLoader|winhttp\.dll|version\.dll|doorstop_config\.ini|dotnet)$') {
            Write-Info "ネスト解消: $($inner.Name)/ を引き上げます"
            Get-ChildItem $inner.FullName -Force | Move-Item -Destination $KitDir -Force
            Remove-Item $inner.FullName -Recurse -Force
        }
    }
}

# 共有フォルダ (マスター設定 + 共通辞書) の雛形を用意

function Initialize-Shared {
    if ($DryRun) { return }
    $textDir = Join-Path $SharedDir 'Text'
    foreach ($d in @($SharedDir, $textDir, $TMPFontsDir)) {
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    $cfg = Join-Path $SharedDir 'AutoTranslatorConfig.ini'
    if (-not (Test-Path $cfg)) {
        @'
; ===========================================================================
;  XUAT マスター設定 (全ゲーム共通)
;  install 実行時にこのファイルがゲーム側の設定として配置されます。
;  ゲーム固有の調整はゲーム内 ALT+0 の設定UIから行い、良い値はここへ反映する。
; ===========================================================================
[Service]
Endpoint=GoogleTranslateV2
FallbackEndpoint=

[General]
Language=ja
FromLanguage=en

[Behaviour]
MaxCharactersPerTranslation=1000
IgnoreWhitespaceInDialogue=True
EnableUIResizing=True
OverrideFont=
OverrideFontTextMeshPro=
FallbackFontTextMeshPro=
ResizeUILineSpacingScale=0.8
ForceUIResizing=False
Delay=0
MaxTextParserRecursion=1

[Files]
Directory=Translation
OutputFile=Translation\{Lang}\Text\_AutoGeneratedTranslations.txt
SubstitutionFile=Translation\{Lang}\Text\_Substitutions.txt
PreprocessorsFile=Translation\{Lang}\Text\_Preprocessors.txt
PostprocessorsFile=Translation\{Lang}\Text\_Postprocessors.txt

[Http]
UserAgent=
DisableCertificateValidation=False

[TextFrameworks]
EnableUGUI=True
EnableNGUI=True
EnableTextMeshPro=True
EnableTextMesh=False
EnableIMGUI=False

[Debug]
EnableConsole=False
EnableLog=False
'@ | Set-Content -Path $cfg -Encoding UTF8

        Write-Ok "マスター設定を作成: $cfg"
    }
    $common = Join-Path $textDir '_Common.txt'
    if (-not (Test-Path $common)) {
        "# 全ゲーム共通の用語辞書 (原文=訳文 の形式で1行ずつ)`r`n# 例: Inventory=インベントリ`r`n" |
            Set-Content -Path $common -Encoding UTF8
        Write-Ok "共通辞書を作成: $common"
    }
}

# ---------------------------------------------------------------------------

# detect : ゲーム解析

# ---------------------------------------------------------------------------

function Get-PEArch {
    param([string]$Path)
    try {
        $fs = [IO.File]::OpenRead($Path)
        try {
            $br = New-Object IO.BinaryReader($fs)
            $fs.Position = 0x3C
            $peOff = $br.ReadInt32()
            if ($peOff -le 0 -or $peOff -gt $fs.Length - 6) { return 'unknown' }
            $fs.Position = $peOff
            if ($br.ReadUInt32() -ne 0x00004550) { return 'unknown' }   # "PE\0\0"

            switch ($br.ReadUInt16()) {
                0x014C  { return 'x86' }
                0x8664  { return 'x64' }
                default { return 'unknown' }
            }
        } finally { $fs.Dispose() }
    } catch { return 'unknown' }
}

function Get-GameInfo {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'ゲームのパスを指定してください。' }
    if (-not (Test-Path $Path)) { throw "パスが存在しません: $Path" }

    $item = Get-Item $Path
    $root = if ($item.PSIsContainer) { $item.FullName } else { $item.DirectoryName }

    # exe が直接指定された場合は、まず同名の <Name>_Data を優先する。

    # ランチャー等が同居するゲームで、別タイトルの _Data を拾う事故を防ぐ。

    $dataDir = $null
    if (-not $item.PSIsContainer -and $item.Extension -ieq '.exe') {
        $expectedData = Join-Path $root ($item.BaseName + '_Data')
        if (Test-Path $expectedData -PathType Container) {
            $dataDir = Get-Item $expectedData
        }
    }

    # フォルダ指定時または同名 _Data が無い場合は候補から選ぶ。

    if (-not $dataDir) {
        $dataDir = Get-ChildItem $root -Directory -Filter '*_Data' -ErrorAction SilentlyContinue |
                   Sort-Object { $_.GetFiles().Count } -Descending | Select-Object -First 1
    }
    if (-not $dataDir) {
        throw "Unity ゲームのルートに見えません (*_Data が見つからない): $root"
    }

    $baseName = $dataDir.Name -replace '_Data$', ''
    $exe = if (-not $item.PSIsContainer -and $item.Extension -ieq '.exe') {
        $item.FullName
    } else {
        Join-Path $root "$baseName.exe"
    }
    if (-not $exe -or -not (Test-Path $exe -PathType Leaf)) {
        $exe = (Get-ChildItem $root -Filter '*.exe' -File |
                Where-Object { $_.Name -notmatch 'unins|crash|setup|launcher' } |
                Sort-Object Length -Descending | Select-Object -First 1).FullName
    }

    # バックエンド判定

    $backend = 'Unknown'
    if ((Test-Path (Join-Path $root 'GameAssembly.dll')) -or
        (Test-Path (Join-Path $dataDir.FullName 'il2cpp_data'))) {
        $backend = 'IL2CPP'
    } elseif ((Test-Path (Join-Path $dataDir.FullName 'Managed\Assembly-CSharp.dll')) -or
              (Test-Path (Join-Path $dataDir.FullName 'Managed\UnityEngine.dll'))) {
        $backend = 'Mono'
    }

    $arch = if ($exe) { Get-PEArch $exe } else { 'unknown' }
    if ($arch -eq 'unknown' -and (Test-Path (Join-Path $root 'GameAssembly.dll'))) {
        $arch = Get-PEArch (Join-Path $root 'GameAssembly.dll')
    }

    # Unity バージョン

    $unity = $null
    $up = Join-Path $root 'UnityPlayer.dll'
    if (Test-Path $up) { $unity = (Get-Item $up).VersionInfo.FileVersion }
    if (-not $unity) {
        $ggm = Join-Path $dataDir.FullName 'globalgamemanagers'
        if (Test-Path $ggm) {
            $fs = [IO.File]::OpenRead($ggm)
            try {
                $buf = New-Object byte[] 128
                [void]$fs.Read($buf, 0, $buf.Length)
                $txt = [Text.Encoding]::ASCII.GetString($buf)
                if ($txt -match '(\d+\.\d+\.\d+[fpabx]\d+)') { $unity = $Matches[1] }
            } finally { $fs.Dispose() }
        }
    }

    $existing = @()
    if (Test-Path (Join-Path $root 'BepInEx'))     { $existing += 'BepInEx' }
    if (Test-Path (Join-Path $root 'MelonLoader')) { $existing += 'MelonLoader' }
    if (Test-Path (Join-Path $root 'AutoTranslator')) { $existing += 'XUAT(既存翻訳フォルダ)' }

    return [pscustomobject]@{
        Root     = $root
        Exe      = $exe
        DataDir  = $dataDir.FullName
        Backend  = $backend
        Arch     = $arch
        Unity    = $unity
        Existing = $existing
    }
}

function Show-GameInfo {
    param($info)
    Write-Step "解析結果"
    Write-Host  ("    ルート      : {0}" -f $info.Root)
    $exeName = if ($info.Exe) { Split-Path $info.Exe -Leaf } else { '(見つかりません)' }
    Write-Host  ("    実行ファイル: {0}" -f $exeName)
    Write-Host  ("    バックエンド: {0}" -f $info.Backend) -ForegroundColor Yellow
    Write-Host  ("    アーキテクチャ: {0}" -f $info.Arch)  -ForegroundColor Yellow
    Write-Host  ("    Unity       : {0}" -f ($info.Unity  -as [string]))
    if ($info.Existing.Count) { Write-Warn2 "既存の導入物: $($info.Existing -join ', ')" }
    Write-Host  ("    推奨キット  : {0}" -f (Select-Kit $info)) -ForegroundColor Green
}

function Select-Kit {
    param($info)
    $arch = if ($info.Arch -eq 'unknown') { 'x64' } else { $info.Arch }
    switch ($Loader) {
        'melon'      { return "Melon-$arch" }
        'reipatcher' { return 'ReiPatcher' }
        default {
            switch ($info.Backend) {
                'IL2CPP' { return "IL2CPP-$arch" }
                'Mono'   { return "Mono-$arch" }
                default  { return "Mono-$arch" }
            }
        }
    }
}

# フォルダのマージコピー。

# Copy-Item -Recurse は「同名の既存フォルダがあると中に入れ子でコピーする」事故が起きるので

# Windows では robocopy を使う (終了コード 8 未満が成功)。

function Copy-Tree {
    param([string]$Source, [string]$Dest)
    $rc = Get-Command robocopy.exe -ErrorAction SilentlyContinue
    if ($rc) {
        & robocopy.exe $Source $Dest /E /IS /IT /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy が失敗しました (exit $LASTEXITCODE)" }
        $global:LASTEXITCODE = 0
    } else {
        Get-ChildItem $Source -Force | ForEach-Object {
            Copy-Item $_.FullName -Destination $Dest -Recurse -Force -Container
        }
    }
}

# TMPフォント候補を列挙する。ZIP内のREADME等は除外する。

function Get-TMPFontFiles {
    if (-not (Test-Path $TMPFontsDir)) { return @() }
    return @(Get-ChildItem $TMPFontsDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -notmatch '\.(txt|md|json|xml|meta|ini|png|jpg|jpeg)$' -and
            $_.Name -match '(?i)(arialuni|tmp|font).*(u20\d{2}|u55to2017)'
        })
}

function Get-UnityYear {
    param([string]$UnityVersion)
    if ($UnityVersion -match '^(20\d{2})\.') { return [int]$Matches[1] }
    if ($UnityVersion -match '^5\.') { return 2017 }
    return $null
}

function Select-TMPFontFile {
    param($info)

    if ([string]::IsNullOrWhiteSpace($TMPFont) -or $TMPFont -ieq 'none') { return $null }
    $fonts = @(Get-TMPFontFiles)
    if (-not $fonts.Count) { return $null }

    if ($TMPFont -ine 'auto') {
        $exact = $fonts | Where-Object { $_.Name -ieq $TMPFont -or $_.BaseName -ieq $TMPFont } | Select-Object -First 1
        if (-not $exact) { throw "指定されたTMPフォントが見つかりません: $TMPFont ($TMPFontsDir)" }
        return $exact
    }

    $year = Get-UnityYear $info.Unity
    $scored = foreach ($f in $fonts) {
        $fy = $null
        if ($f.Name -match '(?i)u(20\d{2})') { $fy = [int]$Matches[1] }
        elseif ($f.Name -match '(?i)u55to2017') { $fy = 2017 }

        # AssetBundleは同一Unity世代を最優先。次に過去年、最後に未来年。

        $score = 100000
        if ($year -and $fy) {
            if ($fy -eq $year) { $score = 0 }
            elseif ($fy -lt $year) { $score = 100 + ($year - $fy) }
            else { $score = 1000 + ($fy - $year) }
        }
        [pscustomobject]@{ File = $f; Score = $score; FontYear = $fy }
    }
    return ($scored | Sort-Object Score, @{Expression={$_.File.Name}} | Select-Object -First 1).File
}

function Set-IniValue {
    param([string]$Text, [string]$Section, [string]$Key, [string]$Value)
    $escapedSection = [regex]::Escape($Section)
    $sectionPattern = '(?ms)^\[' + $escapedSection + '\][^\r\n]*(?:\r?\n|$).*?(?=^\[|\z)'
    $m = [regex]::Match($Text, $sectionPattern)
    if ($m.Success) {
        $block = $m.Value
        $keyPattern = "(?m)^$([regex]::Escape($Key))=.*$"
        if ($block -match $keyPattern) { $newBlock = $block -replace $keyPattern, "$Key=$Value" }
        else { $newBlock = $block.TrimEnd("`r","`n") + "`r`n$Key=$Value`r`n" }
        return $Text.Substring(0, $m.Index) + $newBlock + $Text.Substring($m.Index + $m.Length)
    }
    return $Text.TrimEnd("`r","`n") + "`r`n`r`n[$Section]`r`n$Key=$Value`r`n"
}

function Deploy-TMPFont {
    param($info, [string]$ConfigTarget)
    if ($TMPFont -ieq 'none') {
        Write-Info "TMPフォント配置を無効化しました (-TMPFont none)"
        return $null
    }

    $font = Select-TMPFontFile $info
    if (-not $font) {
        Write-Warn2 "TMPフォントAssetBundleがありません。先に update を実行するか、-TMPFont none を指定してください。"
        return $null
    }

    $dest = Join-Path $info.Root $font.Name
    if ($DryRun) {
        Write-Info "(dry-run) TMPフォントを配置: $($font.FullName) -> $dest"
    } else {
        Copy-Item $font.FullName $dest -Force
        Write-Ok "TMPフォントを配置: $($font.Name)"
    }
    return $font.Name
}

# ---------------------------------------------------------------------------

# install

# ---------------------------------------------------------------------------

function Install-Kit {
    param($info)

    $kitName = Select-Kit $info
    $kitDir  = Join-Path $KitRoot $kitName

    if ($info.Backend -eq 'Unknown') {
        Write-Warn2 "バックエンドを判別できませんでした。Mono として続行します (誤りなら -Loader で明示指定)。"
    }
    if ($info.Arch -eq 'unknown') {
        Write-Warn2 "アーキテクチャを判別できませんでした。x64 と仮定します。"
    }

    if (-not (Test-Path $kitDir)) {
        Write-Warn2 "$kitName キットが未作成です。先に update を実行します。"
        Update-Kits
    }
    if (-not (Test-Path $kitDir)) {
        if ($DryRun) {
            Write-Info "(dry-run) update 後に作成される想定: $kitDir"
        } else {
            throw "$kitName キットを用意できませんでした。手動で $kitDir に展開してください。"
        }
    }

    if ($TMPFont -ine 'none' -and @(Get-TMPFontFiles).Count -eq 0) {
        Write-Warn2 "TMPフォントが未取得です。update を実行します。"
        Update-Kits
    }

    if ($info.Existing.Count -and -not $Force) {
        throw "既に $($info.Existing -join ', ') が導入されています。上書きするなら -Force を付けてください。"
    }

    Write-Step "$kitName を導入します -> $($info.Root)"
    if ($DryRun) {
        Write-Info "(dry-run) $kitDir\* をコピー"
    } else {
        Copy-Tree -Source $kitDir -Dest $info.Root
    }
    Write-Ok "ローダー + XUAT を配置しました"

    $configTarget = Get-ConfigTarget -info $info -KitName $kitName
    $tmpFontName = Deploy-TMPFont -Info $info -ConfigTarget $configTarget
    Deploy-Config  -Info $info -KitName $kitName -TMPFontName $tmpFontName
    Deploy-Dictionaries -Info $info

    Write-Step "導入完了"
    Write-Info "1) 一度ゲームを起動して設定ファイルとログを生成させる"
    Write-Info "2) ゲーム内 ALT+0 で設定UI / ALT+T 翻訳ON-OFF / ALT+R 辞書リロード"
    Write-Info "3) TMPフォントは自動配置済み。文字化け時は -TMPFont で別AssetBundleを指定"
    if ($kitName -like 'IL2CPP*') {
        Write-Info "4) IL2CPP は初回起動時に interop 生成で数分かかることがあります"
    }
}

function Get-ConfigTarget {
    param($info, [string]$KitName)
    if ($KitName -like 'Melon*') {
        return (Join-Path $info.Root 'UserData\AutoTranslatorConfig.ini')
    }
    return (Join-Path $info.Root 'BepInEx\config\AutoTranslatorConfig.ini')
}

function Deploy-Config {
    param($info, [string]$KitName, [string]$TMPFontName)
    $master = Join-Path $SharedDir 'AutoTranslatorConfig.ini'
    if (-not (Test-Path $master)) { return }
    $target = Get-ConfigTarget -info $info -KitName $KitName
    $dir = Split-Path $target -Parent
    if ($DryRun) { Write-Info "(dry-run) 設定を配置: $target (Language=$Language, TMPFont=$TMPFontName)"; return }
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    # 既存設定があれば保持し、必要な項目だけ更新する。初回のみマスター設定を基礎にする。

    $configSource = if (Test-Path $target) { $target } else { $master }
    $configText = Get-Content $configSource -Raw -Encoding UTF8
    $configText = Set-IniValue -Text $configText -Section 'General' -Key 'Language' -Value $Language
    if ($TMPFontName) {
        # 既存フォントを全面置換せず、日本語グリフが無い時だけ補う。

        $configText = Set-IniValue -Text $configText -Section 'Behaviour' -Key 'FallbackFontTextMeshPro' -Value $TMPFontName
    }
    Set-Content -Path $target -Value $configText -Encoding UTF8
    Write-Ok "設定を配置・更新: $($target.Substring($info.Root.Length).TrimStart('\'))"
}

function Deploy-Dictionaries {
    param($info)
    $srcDir = Join-Path $SharedDir 'Text'
    if (-not (Test-Path $srcDir)) { return }
    $files = Get-ChildItem $srcDir -File -Filter '*.txt' -ErrorAction SilentlyContinue
    if (-not $files) { return }

    $dstDir = Join-Path $info.Root "AutoTranslator\Translation\$Language\Text"
    if ($DryRun) { Write-Info "(dry-run) 辞書 $($files.Count) 件を $dstDir へ"; return }
    if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }

    $linkedCount = 0
    $copiedCount = 0
    foreach ($f in $files) {
        $dst = Join-Path $dstDir $f.Name
        if (Test-Path $dst) { Remove-Item $dst -Force }
        $linked = $false
        if ($LinkDictionaries) {
            try {
                New-Item -ItemType HardLink -Path $dst -Target $f.FullName -ErrorAction Stop | Out-Null
                $linked = $true
                $linkedCount++
            } catch {
                Write-Warn2 "ハードリンク失敗 ($($f.Name)) - 別ドライブの可能性。コピーします。"
            }
        }
        if (-not $linked) {
            Copy-Item $f.FullName $dst -Force
            $copiedCount++
        }
    }
    Write-Ok ("共通辞書 {0} 件を配置 (link: {1}, copy: {2})" -f $files.Count, $linkedCount, $copiedCount)
}

# ---------------------------------------------------------------------------

# status

# ---------------------------------------------------------------------------

function Show-Status {
    Write-Step "キット: $KitRoot"
    if (-not (Test-Path $KitRoot)) { Write-Warn2 'キットフォルダがありません。update を実行してください。'; return }
    $state = Read-State
    foreach ($kitName in $Kits.Keys) {
        $dir = Join-Path $KitRoot $kitName
        if (Test-Path $dir) {
            $sig = Get-Prop $state $kitName
            $tags = if ($sig) { (($sig -split '\|') | ForEach-Object { ($_ -split '=')[1] -replace '/.*$','' }) -join ' + ' } else { '(不明)' }
            $n = (Get-ChildItem $dir -Recurse -File -ErrorAction SilentlyContinue).Count
            Write-Host ("    [OK]  {0,-12} {1,-28} {2} files" -f $kitName, $tags, $n) -ForegroundColor Green
        } else {
            Write-Host ("    [--]  {0,-12} 未作成" -f $kitName) -ForegroundColor DarkGray
        }
    }
    $shared = Join-Path $SharedDir 'Text'
    if (Test-Path $shared) {
        $d = (Get-ChildItem $shared -File -Filter '*.txt' -ErrorAction SilentlyContinue).Count
        Write-Info "共通辞書: $d 件 ($shared)"
    }
    $fonts = @(Get-TMPFontFiles)
    if ($fonts.Count) {
        Write-Info "TMPフォント: $($fonts.Count) 件 ($TMPFontsDir)"
        foreach ($f in $fonts) { Write-Info "  - $($f.Name)" }
    } else {
        Write-Warn2 "TMPフォント: 未取得 (update を実行してください)"
    }
}

# ---------------------------------------------------------------------------

# エントリポイント

# ---------------------------------------------------------------------------

try {
    switch ($Command) {
        'update'  { Update-Kits }
        'status'  { Show-Status }
        'detect'  { Show-GameInfo (Get-GameInfo $GamePath) }
        'install' {
            $info = Get-GameInfo $GamePath
            Show-GameInfo $info
            Install-Kit $info
        }
    }
} catch {
    Write-Err $_.Exception.Message
    exit 1
}

