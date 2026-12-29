<#
.SYNOPSIS
    LingxiCode 桌面版（Windows x64，免安装版）的打包脚本。

.DESCRIPTION
    负责编译之外的全部工作。依次执行以下步骤：
    1. 环境检查：Bun、命令行版的产物及其校验值（不存在时从分卷恢复）、部署素材、
       Electron 的程序文件（不存在时自动下载）、编译产物及其校验清单
    2. 准备：把命令行程序复制到应用包的资源目录，复制图标
    3. 校验编译产物：逐个文件核对与入库时的校验清单
    4. 生成应用目录：调用上游的打包脚本，组装成完整的应用目录
    5. 检查应用目录的结构
    6. 压缩为 zip
    7. 生成校验清单

    与 CLI 版的做法相同，本脚本不负责编译。编译产物由
    script\build-desktop-win-x64.ps1 生成，位于
    packages\desktop\dist\desktop-windows-x64\。还没有编译时，本脚本会提示
    先运行构建脚本。

    涉及编译的修改（程序代码、界面文字、翻译）：先运行构建脚本，再运行本脚本。
    不涉及编译的修改（使用说明、配置文件、图标等）：直接运行本脚本。

    压缩包与命令行版相同，其中不带有顶层的文件夹：解压后，各个文件和文件夹直接
    位于解压的目标位置。

    压缩包超过 100 MB，不纳入版本管理。请用 7-Zip 把它分卷后入库，并把各卷的
    校验值补充到 artifacts\desktop-win-x64\release\SHA256SUMS 中。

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

# 在指定的目录中执行一条命令，把输出写入日志文件；命令失败时显示日志的末尾并退出。
function Invoke-Logged {
    param([string]$WorkingDirectory, [string]$Command, [string]$LogPath, [string]$Description)

    $logDirectory = Split-Path -Parent $LogPath
    if (-not (Test-Path $logDirectory)) { New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null }
    if (Test-Path $LogPath) { Remove-Item $LogPath -Force }
    $arguments = "/c $Command > `"$LogPath`" 2>&1"
    $process = Start-Process -FilePath "cmd.exe" -ArgumentList $arguments -WorkingDirectory $WorkingDirectory -NoNewWindow -Wait -PassThru

    if ($process.ExitCode -ne 0) {
        Write-Host ""
        Write-Host "$Description 失败，日志的末尾部分：" -ForegroundColor Red
        Get-Content $LogPath -Tail 30 | ForEach-Object { Write-Host "    $_" }
        Stop-WithError "$Description 失败（退出码 $($process.ExitCode)），完整日志见 $LogPath"
    }

    Write-Info "${Description}完成，日志：$LogPath"
}

# ============================================================
# 路径与常量
# ============================================================

$Root = Split-Path -Parent $PSScriptRoot
$DesktopDir = Join-Path $Root "packages\desktop"
$CliBinDir = Join-Path $Root "packages\cli\dist\cli-windows-x64\bin"
$AttachedDir = Join-Path $Root "artifacts\desktop-win-x64\attached"
$ParsersDir = Join-Path $Root "offline-cache\parsers"
$ElectronExe = Join-Path $DesktopDir "node_modules\electron\dist\electron.exe"
$ReleaseDir = Join-Path $Root "artifacts\desktop-win-x64\release"
$LogDir = Join-Path $Root "dist\desktop-logs"

# 入库的编译产物目录和校验清单（构建脚本的输出）。
# 编译产物按平台分目录存放（dist\desktop-<平台>\），本脚本只负责 Windows x64。
$StageDir = Join-Path $DesktopDir "dist\desktop-windows-x64"
$ChecksumFile = Join-Path $DesktopDir "dist\desktop-windows-x64.sha256"
# 打包输出的应用目录（不入库）
$PackedDir = Join-Path $Root "dist\desktop\app"

$Version = (Get-Content (Join-Path $DesktopDir "package.json") -Raw | ConvertFrom-Json).version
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

if (-not (Get-Command bun -ErrorAction SilentlyContinue)) { Stop-WithError "没有找到 Bun，请先安装 Bun" }
Write-Info ("Bun：" + (& bun --version))

# 应用包中的命令行程序来自命令行版的产物，先确认产物可用。
# 程序文件以分卷形式入库，不存在时从分卷合并恢复，再按校验清单核对。
$CliExe = Join-Path $CliBinDir "opencode.exe"
$CliChecksums = Join-Path $CliBinDir "opencode.exe.sha256"
if (-not (Test-Path $CliExe)) {
    $parts = @(Get-ChildItem $CliBinDir -Filter "opencode.exe.part-*" -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($parts.Count -eq 0) {
        Stop-WithError "没有找到命令行版的产物 $CliExe，也没有可以恢复的分卷。请先运行 script\build-win-x64.ps1 构建命令行版"
    }
    Write-Info "程序文件不存在，正在从分卷合并恢复……"
    $srcList = ($parts | ForEach-Object { $_.FullName }) -join "+"
    cmd /c copy /b "$srcList" "$CliExe" | Out-Null
    if (-not (Test-Path $CliExe)) { Stop-WithError "从分卷合并恢复程序文件失败" }
}
$expectedCliHash = ((Get-Content $CliChecksums | Where-Object { $_.TrimEnd() -match "\s+opencode\.exe\s*$" } | Select-Object -First 1) -split "\s+")[0]
$actualCliHash = Get-Sha256 $CliExe
if (-not $expectedCliHash -or $expectedCliHash -ne $actualCliHash) {
    Stop-WithError "命令行版产物的校验值与记录的不一致，请重新构建命令行版"
}
Write-Info "命令行版的产物：校验值一致（$actualCliHash）"

# 部署素材：生成应用目录时需要
$requiredAssets = @(
    "config\opencode.json",
    "README.txt",
    "bin\rg.exe"
)
foreach ($item in $requiredAssets) {
    if (-not (Test-Path (Join-Path $AttachedDir $item))) {
        Stop-WithError "缺少部署素材 $(Join-Path $AttachedDir $item)"
    }
}
if (-not (Test-Path (Join-Path $ParsersDir "_core\tree-sitter.wasm"))) {
    Stop-WithError "缺少语法解析器文件 $ParsersDir。请先运行命令行版的打包脚本以下载"
}
Write-Info "部署素材（配置文件、说明文件、文件搜索工具、语法解析器）：齐全"

# Electron 的程序文件：生成应用目录时需要。没有时自动下载。
$electronDir = Join-Path $DesktopDir "node_modules\electron"
if (-not (Test-Path $ElectronExe)) {
    Write-Info "没有找到 Electron 的程序文件，开始下载……"
    if (-not $env:ELECTRON_MIRROR) { $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/" }
    Write-Info "下载地址：$env:ELECTRON_MIRROR"
    Push-Location $electronDir
    try {
        & node install.js
        if ($LASTEXITCODE -ne 0) { Stop-WithError "Electron 的程序文件下载失败" }
    } finally {
        Pop-Location
    }
}
Write-Info "Electron 的程序文件：已就绪"

# 编译产物：本脚本的输入
if (-not (Test-Path $StageDir)) {
    Stop-WithError "没有找到编译产物 $StageDir。请先运行构建脚本 script\build-desktop-win-x64.ps1"
}
if (-not (Test-Path $ChecksumFile)) {
    Stop-WithError "没有找到编译产物的校验清单 $ChecksumFile。请重新运行构建脚本"
}
Write-Info "编译产物：$StageDir"

# ============================================================
# 步骤 2：准备
# ============================================================

Write-Step "步骤 2：准备"

# 应用包中的命令行程序：从命令行版的产物复制。生成应用目录时由打包工具放进应用包。
# 伴随的版本文件不存在于 CLI 产物目录中（它是桌面版侧生成的），内容就是桌面版的版本号，
# 这里直接写入。
$resourceCli = Join-Path $DesktopDir "resources\opencode-cli.exe"
$resourceCliVersion = Join-Path $DesktopDir "resources\opencode-cli.version"
$needsCopy = -not (Test-Path $resourceCli)
if (-not $needsCopy) { $needsCopy = (Get-Sha256 $resourceCli) -ne $actualCliHash }
if ($needsCopy) {
    Copy-Item $CliExe $resourceCli -Force
    Set-Content -Path $resourceCliVersion -Value $Version -Encoding Ascii
    Write-Info "已把命令行程序复制到应用包的资源目录"
} else {
    Write-Info "应用包资源目录中的命令行程序已是最新"
}
if (-not (Test-Path $resourceCliVersion)) {
    Set-Content -Path $resourceCliVersion -Value $Version -Encoding Ascii
}

# 图标：从 icons\prod 复制到 resources\icons（生成应用目录时由打包工具放进应用包）
Write-Info "复制图标……"
Push-Location $DesktopDir
try {
    & bun ./script/copy-icons.ts prod
    if ($LASTEXITCODE -ne 0) { Stop-WithError "复制图标失败" }
} finally {
    Pop-Location
}
Write-Info "图标已复制"

# ============================================================
# 步骤 3：校验编译产物
# ============================================================

Write-Step "步骤 3：校验编译产物"

# 逐个文件核对编译产物与入库时的校验清单。不一致说明编译产物被改动或损坏。
$manifest = @{}
foreach ($line in (Get-Content $ChecksumFile -Encoding Ascii)) {
    if ($line.Trim() -eq "") { continue }
    $parts = $line -split "  ", 2
    if ($parts.Count -eq 2) { $manifest[$parts[1].Replace("\", "/")] = $parts[0] }
}

$stageFiles = @(Get-ChildItem $StageDir -Recurse -File)
$problems = @()
foreach ($file in $stageFiles) {
    $relative = $file.FullName.Substring($StageDir.Length + 1).Replace("\", "/")
    if (-not $manifest.ContainsKey($relative)) { $problems += "多出文件：$relative"; continue }
    if ((Get-Sha256 $file.FullName) -ne $manifest[$relative]) { $problems += "内容不一致：$relative" }
}
foreach ($relative in $manifest.Keys) {
    if (-not (Test-Path (Join-Path $StageDir ($relative -replace "/", "\")))) { $problems += "缺少文件：$relative" }
}
if ($problems.Count -gt 0) {
    foreach ($item in $problems | Select-Object -First 8) { Write-Info $item }
    Stop-WithError "编译产物与校验清单不一致（共 $($problems.Count) 处）。请重新运行构建脚本"
}
Write-Info ("编译产物：与校验清单一致（" + $stageFiles.Count + " 个文件）")

# ============================================================
# 步骤 4：生成应用目录
# ============================================================

Write-Step "步骤 4：生成应用目录"

# 生成应用目录时会先删除上一次的输出。如果其中的文件正在被使用，例如 LingxiCode
# 正在运行，删除就会失败。这里先尝试删除一次，以便在这种情况下给出明确的提示。
$packOutput = Join-Path $Root "dist\desktop"
if (Test-Path $packOutput) {
    try {
        Remove-Item -Path $packOutput -Recurse -Force -ErrorAction Stop
    } catch {
        Stop-WithError "无法删除上一次的输出目录 $packOutput，其中的文件可能正在被使用。请关闭正在运行的 LingxiCode，以及打开了该文件夹的窗口，然后重新运行"
    }
}

# 上游的打包脚本（script/pack.ts）：调用 electron-builder 把编译产物组装成
# 完整的应用目录，输出到 packages\desktop\dist\win-unpacked，再复制到仓库根的
# dist\desktop\app。配置文件中的文件清单已指向编译产物目录。
$env:OPENCODE_CHANNEL = "prod"
$env:OPENCODE_VERSION = $Version
$env:OPENCODE_TARGET = "windows-x64"
if (-not $env:ELECTRON_MIRROR) { $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/" }

Invoke-Logged -WorkingDirectory $DesktopDir -Command "bun run pack" -LogPath (Join-Path $LogDir "desktop-pack.log") -Description "生成应用目录"

if (-not (Test-Path (Join-Path $PackedDir "LingxiCode.exe"))) {
    Stop-WithError "没有找到生成的应用目录 $PackedDir"
}

# ============================================================
# 步骤 5：检查应用目录的结构
# ============================================================

Write-Step "步骤 5：检查应用目录的结构"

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
# 步骤 6：压缩
# ============================================================

Write-Step "步骤 6：压缩"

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
# 步骤 7：生成部署包的校验清单
# ============================================================

Write-Step "步骤 7：生成校验清单"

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
