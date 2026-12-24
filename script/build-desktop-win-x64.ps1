<#
.SYNOPSIS
    LingxiCode 桌面版（Windows x64，免安装版）的构建脚本。

.DESCRIPTION
    编译桌面版的应用代码，并生成应用目录。依次执行以下步骤：
    1. 环境检查：Bun、Electron 的程序文件、命令行版的产物及其校验值、部署素材
    2. 编译应用代码（bun run build）
    3. 生成应用目录（bun run pack）

    生成的应用目录位于工程根目录下的 dist\desktop\app，双击其中的 LingxiCode.exe 即可运行。
    这个目录已经包含配置目录、说明文件、文件搜索工具和语法解析器，是完整的部署内容。
    如果还需要压缩并生成校验清单，请接着运行 script\build-desktop-win-x64-release-package.ps1。

    命令行程序直接使用已经构建并验证过的命令行版产物（packages\cli\dist\cli-windows-x64），
    本脚本不会重新构建它。如果还没有构建命令行版，请先运行 script\build-win-x64.ps1。

    如果本机还没有 Electron 的程序文件，脚本会自动下载，默认从国内镜像下载。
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
$ElectronExe = Join-Path $DesktopDir "node_modules\electron\dist\electron.exe"
$CliBinDir = Join-Path $Root "packages\cli\dist\cli-windows-x64\bin"
$AttachedDir = Join-Path $Root "artifacts\desktop-win-x64\attached"
$ParsersDir = Join-Path $Root "offline-cache\parsers"

# 生成应用目录这一步（bun run pack）的输出位置
$PackedDir = Join-Path $Root "dist\desktop\app"
# 日志的存放位置。dist 目录不纳入版本管理。
# 不能放在 dist\desktop 之下，因为生成应用目录时会先删除那个目录。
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

if (-not (Test-Path $ElectronExe)) {
    Write-Info "没有找到 Electron 的程序文件，开始下载……"
    if (-not $env:ELECTRON_MIRROR) { $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/" }
    Write-Info "下载地址：$env:ELECTRON_MIRROR"
    Push-Location (Join-Path $DesktopDir "node_modules\electron")
    try {
        & node install.js
        if ($LASTEXITCODE -ne 0) { Stop-WithError "Electron 的程序文件下载失败" }
    } finally {
        Pop-Location
    }
}
Write-Info "Electron 的程序文件：已就绪"

# 命令行版的产物：必须存在，并且与记录的校验值一致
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

# 部署素材：生成应用目录时会一并放入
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
# 步骤 3：生成应用目录
# ============================================================

Write-Step "步骤 3：生成应用目录"

# 生成时会先删除上一次的输出目录 dist\desktop。如果其中的文件正在被使用，例如 LingxiCode 正在运行，
# 或者有窗口打开了这个文件夹，删除就会失败。这里先尝试删除一次，以便在这种情况下给出明确的提示。
$packOutput = Join-Path $Root "dist\desktop"
if (Test-Path $packOutput) {
    try {
        Remove-Item -Path $packOutput -Recurse -Force -ErrorAction Stop
    } catch {
        Stop-WithError "无法删除上一次的输出目录 $packOutput，其中的文件可能正在被使用。请关闭正在运行的 LingxiCode，以及打开了该文件夹的窗口，然后重新运行"
    }
}

Invoke-Logged -WorkingDirectory $DesktopDir -Command "bun run pack" -LogPath (Join-Path $LogDir "desktop-pack.log") -Description "生成应用目录"

if (-not (Test-Path (Join-Path $PackedDir "LingxiCode.exe"))) {
    Stop-WithError "没有找到生成的应用目录 $PackedDir"
}

$packedFiles = @(Get-ChildItem $PackedDir -Recurse -File)
$packedSize = ($packedFiles | Measure-Object -Property Length -Sum).Sum
Write-Info ("应用目录共 {0} 个文件，{1:N0} MB" -f $packedFiles.Count, ($packedSize / 1MB))

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  构建完成" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Info "应用目录（可直接运行）：$PackedDir"
Write-Info "如需压缩并生成校验清单，请运行 script\build-desktop-win-x64-release-package.ps1"
Write-Host ""

# 正常结束时明确给出退出码。打包脚本调用本脚本之后，据此判断构建是否成功。
exit 0
