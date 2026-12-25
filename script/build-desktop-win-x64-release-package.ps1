<#
.SYNOPSIS
    LingxiCode 桌面版（Windows x64，免安装版）的打包脚本。

.DESCRIPTION
    使用构建脚本生成的应用目录制作部署包。依次执行以下步骤：
    1. 环境检查：命令行版的产物及其校验值
    2. 检查应用目录的结构
    3. 压缩为 zip
    4. 生成校验清单

    与命令行版的做法相同：构建和打包分为两个脚本，本脚本不负责构建。
    应用目录由 script\build-desktop-win-x64.ps1 生成，位于工程根目录下的 dist\desktop\app。
    还没有构建时，本脚本会提示先运行构建脚本。

    压缩包与命令行版相同，其中不带有顶层的文件夹：解压后，各个文件和文件夹直接位于
    解压的目标位置。

    命令行程序直接使用已经构建并验证过的命令行版产物（packages\cli\dist\cli-windows-x64），
    桌面版的构建不会重新构建它。如果还没有构建命令行版，请先运行 script\build-win-x64.ps1。

    压缩包超过 100 MB，不纳入版本管理。请用 7-Zip 把它分卷后入库，并把各卷的校验值
    补充到 artifacts\desktop-win-x64\release\SHA256SUMS 中。

.PARAMETER SkipZip
    跳过压缩步骤。

.EXAMPLE
    .\script\build-desktop-win-x64-release-package.ps1
#>

param(
    [switch]$SkipZip
)

# ============================================================
# 输出与辅助函数
# ============================================================

function Write-Step {
    param([string]$Text)
    Write-Host ""
    Write-Host "[$Text]" -ForegroundColor Yellow
}

function Write-Info {
    param([string]$Text)
    Write-Host "    $Text"
}

function Stop-WithError {
    param([string]$Text)
    Write-Host ""
    Write-Host "错误：$Text" -ForegroundColor Red
    exit 1
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLowerInvariant()
}

# ============================================================
# 路径与常量
# ============================================================

$Root = Split-Path -Parent $PSScriptRoot
$CliBinDir = Join-Path $Root "packages\cli\dist\cli-windows-x64\bin"
$AttachedDir = Join-Path $Root "artifacts\desktop-win-x64\attached"
$ReleaseDir = Join-Path $Root "artifacts\desktop-win-x64\release"

# 构建脚本生成的应用目录
$PackedDir = Join-Path $Root "dist\desktop\app"

$Version = (Get-Content (Join-Path $Root "packages\desktop\package.json") -Raw | ConvertFrom-Json).version
$ZipName = "lingxicode-desktop-offline-v$Version-win-x64.zip"
$ZipPath = Join-Path $ReleaseDir $ZipName

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  LingxiCode 桌面版  v$Version  Windows x64 免安装版：打包" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Info "工程目录：$Root"

# ============================================================
# 步骤 1：环境检查
# ============================================================

Write-Step "步骤 1：环境检查"

# 第 2 步要核对应用包中的命令行程序与命令行版的产物是否一致，所以先读取产物及其校验值
$CliExe = Join-Path $CliBinDir "opencode.exe"
$CliChecksums = Join-Path $CliBinDir "opencode.exe.sha256"
if (-not (Test-Path $CliExe)) {
    Stop-WithError "没有找到命令行版的产物 $CliExe。请先运行 script\build-win-x64.ps1 构建命令行版"
}
$expectedCliHash = ((Get-Content $CliChecksums | Where-Object { $_ -match "\s+opencode\.exe\s*$" } | Select-Object -First 1) -split "\s+")[0]
$actualCliHash = Get-Sha256 $CliExe
if (-not $expectedCliHash -or $expectedCliHash -ne $actualCliHash) {
    Stop-WithError "命令行版产物的校验值与记录的不一致，请重新构建命令行版"
}
Write-Info "命令行版的产物：校验值一致（$actualCliHash）"

if (-not (Test-Path $PackedDir)) {
    Stop-WithError "没有找到应用目录 $PackedDir。请先运行构建脚本 script\build-desktop-win-x64.ps1"
}
Write-Info "应用目录：$PackedDir"

# ============================================================
# 步骤 2：检查应用目录的结构
# ============================================================

Write-Step "步骤 2：检查应用目录的结构"

# 应用被运行过之后，命令行程序会在配置目录中生成一些文件，例如保存后台服务访问密码的 service.json。
# 这些文件只对运行过的那台电脑有意义，不应该进入部署包。
# 这里把应用目录中的配置目录恢复为只包含部署素材中的文件。
$expectedConfigFiles = @(Get-ChildItem (Join-Path $AttachedDir "config") -Recurse -File | ForEach-Object { $_.FullName.Substring($AttachedDir.Length + 1) })
$configDirectory = Join-Path $PackedDir "config"
foreach ($file in @(Get-ChildItem $configDirectory -Recurse -File)) {
    $relative = $file.FullName.Substring($PackedDir.Length + 1)
    if ($expectedConfigFiles -notcontains $relative) {
        Remove-Item $file.FullName -Force
        Write-Info "已从应用目录中删除运行时生成的文件：$relative"
    }
}
# 删除因此变空的子目录
@(Get-ChildItem $configDirectory -Recurse -Directory) | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
    if (@(Get-ChildItem $_.FullName -Recurse -File).Count -eq 0) { Remove-Item $_.FullName -Force }
}

$requiredFiles = @(
    "LingxiCode.exe",
    "README.txt",
    "config\opencode.json",
    "resources\app.asar",
    "resources\opencode-cli.exe",
    "resources\opencode-cli.version",
    "resources\bin\rg.exe",
    "resources\parsers\_core\tree-sitter.wasm"
)
foreach ($item in $requiredFiles) {
    if (-not (Test-Path (Join-Path $PackedDir $item))) {
        Stop-WithError "应用目录中缺少应有的文件：$item"
    }
}

$forbiddenFiles = @(
    "OpenCode.exe",
    "resources\app-update.yml"
)
foreach ($item in $forbiddenFiles) {
    if (Test-Path (Join-Path $PackedDir $item)) {
        Stop-WithError "应用目录中存在不应有的文件：$item"
    }
}

# 应用根目录只应有主程序、配置目录、使用说明，以及 Electron 自带的文件和目录。
# 应用被运行过后，可能在根目录留下日志等文件（例如 debug.log）。它们不属于部署包，
# 一旦出现就停止，提示重新构建，避免被带进压缩包。
$allowedRootItems = @(
    "LingxiCode.exe",
    "config",
    "README.txt",
    "resources",
    "locales",
    "LICENSE.electron.txt",
    "LICENSES.chromium.html",
    "chrome_100_percent.pak",
    "chrome_200_percent.pak",
    "icudtl.dat",
    "resources.pak",
    "snapshot_blob.bin",
    "v8_context_snapshot.bin",
    "vk_swiftshader_icd.json"
)
$unexpected = @(Get-ChildItem $PackedDir | Where-Object {
    $allowedRootItems -notcontains $_.Name -and $_.Extension -ne ".dll"
})
if ($unexpected.Count -gt 0) {
    $names = ($unexpected | ForEach-Object { $_.Name }) -join "、"
    Stop-WithError "应用目录的根目录中出现了预期之外的文件或目录：$names。它们可能是应用运行时生成的，请重新运行构建脚本后再打包"
}

# 主程序文件属性中的产品名称，用来确认这是 LingxiCode 的主程序。
# 图标位于 app.asar 内部，不作为单独的文件检查。
$productName = (Get-Item (Join-Path $PackedDir "LingxiCode.exe")).VersionInfo.ProductName
if ($productName -ne "LingxiCode") {
    Stop-WithError "主程序文件属性中的产品名称是“$productName”，不是 LingxiCode"
}

$bundledCli = Join-Path $PackedDir "resources\opencode-cli.exe"
$bundledCliHash = Get-Sha256 $bundledCli
if ($bundledCliHash -ne $actualCliHash) {
    Stop-WithError "应用包中的命令行程序与命令行版的产物不一致，请重新构建桌面版"
}
$bundledCliVersion = (Get-Content (Join-Path $PackedDir "resources\opencode-cli.version") -Raw).Trim()
if ($bundledCliVersion -ne $Version) {
    Stop-WithError "应用包中命令行程序的版本（$bundledCliVersion）与桌面版的版本（$Version）不一致"
}

$packedFiles = @(Get-ChildItem $PackedDir -Recurse -File)
$packedSize = ($packedFiles | Measure-Object -Property Length -Sum).Sum
Write-Info "应有的文件：齐全"
Write-Info "应用包中的命令行程序：与命令行版的产物一致，版本 $bundledCliVersion"
Write-Info ("应用目录共 {0} 个文件，{1:N0} MB" -f $packedFiles.Count, ($packedSize / 1MB))

# ============================================================
# 步骤 3：压缩
# ============================================================

Write-Step "步骤 3：压缩"

if ($SkipZip) {
    Write-Info "已跳过（-SkipZip）"
} else {
    if (-not (Test-Path $ReleaseDir)) { New-Item -ItemType Directory -Path $ReleaseDir -Force | Out-Null }
    if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }

    # 与命令行版相同，压缩包中不带有顶层的文件夹：应用目录中的各个文件和文件夹直接位于压缩包的根位置。
    # 逐个写入文件，并让压缩包内的路径统一使用正斜杠。
    # 不使用 ZipFile.CreateFromDirectory：在 Windows PowerShell 5.1 中，它写入的路径使用反斜杠，
    # 不符合 zip 格式的规范。
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::Open($ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $sourcePrefix = $PackedDir.TrimEnd("\") + "\"
        foreach ($file in Get-ChildItem $PackedDir -Recurse -File) {
            $relativePath = $file.FullName.Substring($sourcePrefix.Length).Replace("\", "/")
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, $file.FullName, $relativePath,
                [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    } finally {
        $archive.Dispose()
    }

    Write-Info ("压缩包：{0}（{1:N0} MB）" -f $ZipPath, ((Get-Item $ZipPath).Length / 1MB))
}

# ============================================================
# 步骤 4：生成校验清单
# ============================================================

Write-Step "步骤 4：生成校验清单"

if ($SkipZip) {
    Write-Info "已跳过（-SkipZip），校验清单保持不变"
} else {
    # 每次重新打包后，之前的分卷都会失效，所以清单只记录本次压缩包的校验值
    $zipHash = Get-Sha256 $ZipPath
    "$zipHash  $ZipName" | Set-Content -Path (Join-Path $ReleaseDir "SHA256SUMS") -Encoding Ascii
    Write-Info "$zipHash  $ZipName"
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  完成" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Info "应用目录（可直接运行）：$PackedDir"
if (-not $SkipZip) {
    Write-Info "压缩包：$ZipPath"
    Write-Info "校验清单：$(Join-Path $ReleaseDir "SHA256SUMS")"
    Write-Host ""
    Write-Info "后续步骤："
    Write-Info "  1. 在实机上验证解压后的应用"
    Write-Info "  2. 用 7-Zip 把压缩包分卷（每卷不超过 100 MB），放入 $ReleaseDir"
    Write-Info "  3. 把各卷的校验值补充到 SHA256SUMS 中"
}
Write-Host ""

# 正常结束时明确给出退出码
exit 0
