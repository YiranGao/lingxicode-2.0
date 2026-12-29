<#
.SYNOPSIS
    LingxiCode 桌面版（Windows x64，免安装版）的构建脚本。

.DESCRIPTION
    只负责编译。依次执行以下步骤：
    1. 环境检查：Bun、命令行版的产物及其校验值（程序文件不存在时自动从分卷恢复）
    2. 编译应用代码
    3. 组装入库目录：把编译产物复制到 packages\desktop\dist\desktop-windows-x64\
       （剔除源码映射文件），并生成校验清单

    编译产物目录是打包脚本的输入：
    - 涉及编译的修改（程序代码、界面文字、翻译）：先运行本脚本，再运行打包脚本
      build-desktop-win-x64-release-package.ps1
    - 不涉及编译的修改（使用说明、配置文件等）：直接运行打包脚本

    命令行版的程序文件以分卷形式入库（单个文件超过 100 MB）。程序文件不存在时，
    本脚本会自动从分卷合并恢复，并按校验清单核对。

    如果本机还没有 Electron 的程序文件，编译时会自动下载，默认从国内镜像下载。
    可以用环境变量 ELECTRON_MIRROR 指定其他下载地址。

.EXAMPLE
    .\script\build-desktop-win-x64.ps1
#>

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

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLowerInvariant()
}

# ============================================================
# 路径与常量
# ============================================================

$Root = Split-Path -Parent $PSScriptRoot
$DesktopDir = Join-Path $Root "packages\desktop"
$CliBinDir = Join-Path $Root "packages\cli\dist\cli-windows-x64\bin"

# 入库的编译产物目录和校验清单（打包脚本的输入）。
# 编译产物按平台分目录存放（dist\desktop-<平台>\），本脚本只负责 Windows x64。
$StageDir = Join-Path $DesktopDir "dist\desktop-windows-x64"
$ChecksumFile = Join-Path $DesktopDir "dist\desktop-windows-x64.sha256"
# 编译日志的存放位置。dist 目录不纳入版本管理。
$LogDir = Join-Path $Root "dist\desktop-logs"

$Version = (Get-Content (Join-Path $DesktopDir "package.json") -Raw | ConvertFrom-Json).version

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  LingxiCode 桌面版  v$Version  Windows x64 免安装版：构建" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Info "工程目录：$Root"

# ============================================================
# 步骤 1：环境检查
# ============================================================

Write-Step "步骤 1：环境检查"

if (-not (Get-Command bun -ErrorAction SilentlyContinue)) { Stop-WithError "没有找到 Bun，请先安装 Bun" }
Write-Info ("Bun：" + (& bun --version))

# 命令行版的产物：桌面版打包时需要把它一并放入应用包。
# 程序文件以分卷形式入库（单个文件超过 100 MB），不存在时从分卷合并恢复，再按校验清单核对。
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

# ============================================================
# 步骤 2：编译应用代码
# ============================================================

$env:OPENCODE_CHANNEL = "prod"
$env:OPENCODE_VERSION = $Version
$env:OPENCODE_TARGET = "windows-x64"
if (-not $env:ELECTRON_MIRROR) { $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/" }

Write-Step "步骤 2：编译应用代码"
Invoke-Logged -WorkingDirectory $DesktopDir -Command "bun run build" -LogPath (Join-Path $LogDir "desktop-build.log") -Description "编译"

# ============================================================
# 步骤 3：组装入库目录
# ============================================================

Write-Step "步骤 3：组装入库目录"

# 编译工具的输出位置（packages\desktop\out）
$BuildOut = Join-Path $DesktopDir "out"

if (-not (Test-Path (Join-Path $BuildOut "main\index.js"))) {
    Stop-WithError "没有找到编译输出 $BuildOut。请检查编译步骤的日志"
}

if (Test-Path $StageDir) { Remove-Item $StageDir -Recurse -Force }

# 复制全部编译产物，然后剔除源码映射文件（运行不需要，用于出错时定位源码行）
Copy-Item -Path $BuildOut -Destination $StageDir -Recurse
@(Get-ChildItem $StageDir -Recurse -Filter "*.map") | ForEach-Object { Remove-Item $_.FullName -Force }

# 生成校验清单：每个文件的校验值和相对路径（正斜杠），按路径排序
$files = @(Get-ChildItem $StageDir -Recurse -File | Sort-Object FullName)
$lines = @()
foreach ($file in $files) {
    $relative = $file.FullName.Substring($StageDir.Length + 1).Replace("\", "/")
    $lines += "$(Get-Sha256 $file.FullName)  $relative"
}
$lines | Set-Content -Path $ChecksumFile -Encoding Ascii

$packedSize = ($files | Measure-Object -Property Length -Sum).Sum
Write-Info ("入库目录共 {0} 个文件，{1:N0} MB" -f $files.Count, ($packedSize / 1MB))
Write-Info "校验清单：$ChecksumFile"

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  构建完成" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Info "入库目录：$StageDir"
Write-Info "如需打包，请运行 script\build-desktop-win-x64-release-package.ps1"
Write-Host ""

# 正常结束时明确给出退出码。打包脚本调用本脚本之后，据此判断构建是否成功。
exit 0
