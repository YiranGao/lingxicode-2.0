<#
.SYNOPSIS
    Lingxi Code 构建脚本

.DESCRIPTION
    全自动构建流程，依次执行：
    1. 环境检查（Bun、磁盘空间、依赖）
    2. 解析器缓存下载（tree-sitter WASM + SCM）
    3. 类型检查与 CLI 二进制编译
    4. 冒烟测试（验证生成的 exe）

.PARAMETER OutputDir
    输出目录（默认：项目根目录下的 dist-offline/）

.PARAMETER Channel
    发布通道：latest、dev、beta（默认：latest）

.PARAMETER ReuseWebUI
    已有的网页界面编译结果有效时，跳过网页界面的编译，用于连续构建或反复调试构建脚本。
    默认每次都重新编译网页界面；网页界面的内容没有变化时，不会重新压缩。

.PARAMETER SkipCacheParsers
    跳过解析器下载步骤

.PARAMETER SkipBuild
    跳过构建步骤（使用已有的二进制文件）

.PARAMETER Clean
    清除所有构建产物后重新开始

.EXAMPLE
    .\script\build-win-x64.ps1
    .\script\build-win-x64.ps1 -Channel dev -Clean
#>

param(
    [string]$OutputDir = "",
    [string]$Channel = "latest",
    [switch]$SkipCacheParsers,
    [switch]$SkipBuild,
    [switch]$ReuseWebUI,
    [switch]$Clean
)

# ============================================================
# 工具函数
# ============================================================

$script:StepNumber = 0
$script:TotalSteps = 4
$script:BuildStart = $null
$script:StepStart = $null
$script:BuildErrors = @()
$script:BuildWarnings = @()

function Write-Banner {
    param([string]$Text)
    Write-Host ""
    Write-Host ("=" * 60) -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host ("=" * 60) -ForegroundColor Cyan
    Write-Host ""
}

function Write-Step {
    param([string]$Text)
    $script:StepNumber++
    $script:StepStart = Get-Date
    Write-Host ""
    Write-Host "[Step $script:StepNumber/$script:TotalSteps] $Text" -ForegroundColor Yellow
}

function Write-StepDone {
    $elapsed = (Get-Date) - $script:StepStart
    Write-Host "  完成，耗时 $($elapsed.TotalSeconds.ToString('F1'))s" -ForegroundColor DarkGray
}

function Write-Ok {
    param([string]$Text)
    Write-Host "  [OK] $Text" -ForegroundColor Green
}

function Write-Fail {
    param([string]$Text)
    Write-Host "  [FAIL] $Text" -ForegroundColor Red
    $script:BuildErrors += $Text
}

function Write-Warn {
    param([string]$Text)
    Write-Host "  [WARN] $Text" -ForegroundColor DarkYellow
    $script:BuildWarnings += $Text
}

function Write-Info {
    param([string]$Text)
    # 剥离 ANSI 转义序列（vite 等工具输出的彩色文字），避免 PowerShell 5.1 中出现乱码
    $clean = $Text -replace '\x1b\[[0-9;]*[a-zA-Z]', ''
    Write-Host "  $clean" -ForegroundColor DarkGray
}

function Write-FileEntry {
    param([string]$Path, [long]$Size)
    $label = if ($Size -gt 1MB) { "$([math]::Round($Size/1MB,1)) MB" } else { "$([math]::Round($Size/1KB,1)) KB" }
    Write-Host "  [+] $Path ($label)" -ForegroundColor Green
}

function Test-Command {
    param([string]$Name)
    return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Get-SHA256 {
    param([string]$FilePath)
    $hash = Get-FileHash -Path $FilePath -Algorithm SHA256
    return $hash.Hash.ToLower()
}

function Write-Utf8File {
    param([string]$FilePath, [string]$Content)
    $dir = Split-Path $FilePath -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($FilePath, $Content, [System.Text.UTF8Encoding]::new($true))
}

function Write-AsciiFile {
    param([string]$FilePath, [string]$Content)
    $dir = Split-Path $FilePath -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($FilePath, $Content, [System.Text.ASCIIEncoding]::new())
}

# ============================================================
# 预检查与环境配置
# ============================================================

# 设置 PowerShell 使用 UTF-8 解码 native command 输出，避免 vite/bun 的 UTF-8 文本被错误解码为乱码
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$ErrorActionPreference = "Stop"
$script:BuildStart = Get-Date

$ProjectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
if (-not $OutputDir) {
    $OutputDir = Join-Path $ProjectRoot "dist-offline"
}
$OfflineCacheDir = Join-Path $ProjectRoot "offline-cache"
$ParsersCacheDir = Join-Path $OfflineCacheDir "parsers"
$BuildDir = Join-Path $ProjectRoot "packages\cli"

Write-Banner "LingxiCode 构建与发布流程"

# --- Step 1: 环境检查 ---
Write-Step "环境检查"

# 1.1 检查 Bun
if (-not (Test-Command "bun")) {
    Write-Fail "Bun 未安装。请运行: irm bun.sh/install.ps1 | iex"
    Write-Host ""
    Write-Host "Exit code: 1" -ForegroundColor Red
    exit 1
}
$bunVersion = & bun --version
$expectedBun = "1.4.4"
Write-Ok "Bun: $bunVersion"
if ($bunVersion -ne $expectedBun) {
    Write-Warn "期望 Bun $expectedBun，当前 $bunVersion。构建结果可能与 CI 不同。"
}

# 1.2 检查磁盘空间（至少需要 2GB）
$drive = (Get-Item $ProjectRoot).Root.FullName
$freeSpace = (Get-PSDrive -Name $drive.Substring(0,1)).Free
$freeGB = [math]::Round($freeSpace / 1GB, 1)
if ($freeGB -lt 2) {
    Write-Fail "磁盘空间不足：剩余 ${freeGB} GB（需要 >= 2 GB）"
} else {
    Write-Ok "磁盘空间：${freeGB} GB（驱动器 $drive）"
}

# 1.3 检查/安装依赖
if (-not (Test-Path (Join-Path $ProjectRoot "node_modules"))) {
    Write-Info "正在安装项目依赖..."
    Push-Location $ProjectRoot
    try {
        # 本机从 npm 官方源下载依赖包会超时，未指定下载源时改用国内镜像；同时跳过用不到的 Electron 程序下载
        if (-not $env:NPM_CONFIG_REGISTRY) { $env:NPM_CONFIG_REGISTRY = "https://registry.npmmirror.com" }
        $env:ELECTRON_SKIP_BINARY_DOWNLOAD = "1"
        bun install --frozen-lockfile | ForEach-Object { Write-Info $_ }
        Pop-Location
    } catch {
        Pop-Location
        Write-Fail "bun install 失败: $_"
    }
} else {
    Write-Ok "依赖：已安装"
}

# 1.4 读取版本号
$PackageJson = Get-Content (Join-Path $BuildDir "package.json") -Encoding UTF8 | ConvertFrom-Json
$Version = $PackageJson.version

Write-Ok "版本: $Version（通道: $Channel）"

Write-Host ""
Write-Host "  配置信息:" -ForegroundColor White
Write-Host "    项目根目录:  $ProjectRoot"
Write-Host "    输出目录:    $OutputDir"
Write-Host "    解析器缓存:  $ParsersCacheDir"
Write-Host "    复用网页界面: $ReuseWebUI"

if ($script:BuildErrors.Count -gt 0) {
    Write-Host ""
    Write-Host "环境检查失败，请修复上述错误后重试。" -ForegroundColor Red
    exit 1
}
Write-StepDone

# --- Step 2: 清理构建产物 ---
Write-Step "清理构建产物"

if ($Clean) {
    $cleanDirs = @(
        (Join-Path $BuildDir "dist")
        (Join-Path $ProjectRoot "packages\app\dist")
        (Join-Path $BuildDir ".cache")
        $OutputDir
    )
    foreach ($d in $cleanDirs) {
        if (Test-Path $d) {
            Remove-Item $d -Recurse -Force
            Write-Info "已删除: $d"
        }
    }
    Write-Ok "清理完成"
} else {
    Write-Info "已跳过（使用 -Clean 可清除缓存）"
}
Write-StepDone

# --- Step 3: 下载解析器缓存 ---
Write-Step "下载解析器缓存（tree-sitter）"

if ($SkipCacheParsers) {
    Write-Info "已跳过（-SkipCacheParsers）"
} else {
    try {
        Push-Location $ProjectRoot
        bun run script/offline-cache-parsers.ts 2>&1 | ForEach-Object { Write-Info $_ }
        Pop-Location
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "部分解析器下载失败，将使用已缓存的文件"
        }
    } catch {
        Pop-Location
        Write-Warn "解析器下载出错（非致命）: $_"
    }
}

if (Test-Path $ParsersCacheDir) {
    $parserLangs = (Get-ChildItem $ParsersCacheDir -Directory).Count
    $parserFiles = (Get-ChildItem $ParsersCacheDir -Recurse -File).Count
    Write-Ok "解析器缓存: $parserLangs 种语言, $parserFiles 个文件"
} else {
    Write-Warn "无解析器缓存可用"
}
Write-StepDone

function Split-File {
    param([string]$Path, [long]$PartSize = 103809024)  # 每卷 99 MB，低于 GitHub 100 MB 单文件限制
    $origName = Split-Path $Path -Leaf
    $dir = Split-Path $Path -Parent
    $total = (Get-Item $Path).Length
    $parts = [math]::Ceiling($total / $PartSize)
    $results = @()
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $buf = New-Object byte[] $PartSize
        for ($i = 1; $i -le $parts; $i++) {
            $read = $stream.Read($buf, 0, $PartSize)
            $name = "{0}.part-{1:D3}" -f $origName, $i
            $full = Join-Path $dir $name
            $out = [System.IO.File]::Create($full)
            try { $out.Write($buf, 0, $read) } finally { $out.Close() }
            $results += [pscustomobject]@{ Name = $name; Size = $read; Sha256 = (Get-SHA256 $full) }
        }
    } finally { $stream.Close() }
    return $results
}

# --- Step 4: 构建 CLI 二进制 ---
Write-Step "构建 CLI 二进制（Bun.compile）"

$ExePath = Join-Path $BuildDir "dist\cli-windows-x64\bin\opencode.exe"

if ($SkipBuild) {
    Write-Info "已跳过（-SkipBuild）"
    if (-not (Test-Path $ExePath)) {
        Write-Fail "opencode.exe 未找到: $ExePath"
    }
} else {
    # 构建之前先做类型检查（约十几秒），检查命令行程序和终端界面的全部源码。
    # 实际运行的验证发现不了类型错误，所以每次构建都检查一遍；不通过就停止，不执行构建。
    Write-Info "正在做类型检查..."
    Push-Location $BuildDir
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & bun check --no-script -b 2>&1 | ForEach-Object { Write-Info $_ }
    $typecheckExit = $LASTEXITCODE
    $ErrorActionPreference = $prevErrorAction
    Pop-Location
    if ($typecheckExit -ne 0) {
        Write-Fail "类型检查未通过（退出码: $typecheckExit）。请根据上面的提示修复后重新构建"
        Write-Host ""
        Write-Host "类型检查未通过，已停止，没有执行构建。" -ForegroundColor Red
        exit 1
    }

    Push-Location $BuildDir
    $env:OPENCODE_CHANNEL = $Channel
    $env:OPENCODE_VERSION = $Version
    $env:OPENCODE_TARGET = "windows-x64"

    $buildArgs = @("run", "script/build.ts", "--skip-install")
    if ($ReuseWebUI) {
        $buildArgs += "--reuse-web-ui"
    }

    Write-Info "执行: bun $($buildArgs -join ' ')"

    # PowerShell 5.1 会将 native command 的 stderr 输出包装为 ErrorRecord，
    # 当 $ErrorActionPreference = "Stop" 时会触发终止错误。但 Bun/vite 的
    # stderr 通常是警告信息而非真正错误，所以临时放宽错误处理。
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & bun @buildArgs 2>&1 | ForEach-Object { Write-Info $_ }
    $ErrorActionPreference = $prevErrorAction

    Pop-Location

    # 用退出码和文件存在性判断构建是否真正失败，而非依赖 PowerShell 的 stderr 误判
    if ($LASTEXITCODE -ne 0) {
        Write-Fail "构建失败，退出码: $LASTEXITCODE"
    } elseif (-not (Test-Path $ExePath)) {
        Write-Fail "构建失败: opencode.exe 未生成"
    }
}

if (Test-Path $ExePath) {
    $exeSize = (Get-Item $ExePath).Length
    Write-FileEntry "opencode.exe" $exeSize

    # 冒烟测试
    Write-Info "正在运行冒烟测试..."
    $prevEA = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $versionOutput = & $ExePath --version 2>&1
    $ErrorActionPreference = $prevEA
    if ($LASTEXITCODE -eq 0) {
        Write-Ok "冒烟测试通过: $($versionOutput | Select-Object -First 1)"
    } else {
        Write-Warn "冒烟测试失败（退出码: $LASTEXITCODE）"
    }

    # 切分 exe 为分卷并生成校验清单（exe 本体不入库，分卷入库；
    # 打包脚本在 exe 缺失时据分卷恢复，并据清单核对 exe 完整性）
    $binDir = Split-Path $ExePath -Parent
    $origName = Split-Path $ExePath -Leaf
    Get-ChildItem $binDir -Filter "opencode.exe.part-*" -ErrorAction SilentlyContinue |
        Remove-Item -Force
    $results = Split-File $ExePath
    $results | ForEach-Object { Write-FileEntry $_.Name $_.Size }
    $exeSha = Get-SHA256 $ExePath
    $checksumLines = @("$exeSha  $origName") + ($results | ForEach-Object { "$($_.Sha256)  $($_.Name)" })
    [System.IO.File]::WriteAllText((Join-Path $binDir "opencode.exe.sha256"), ($checksumLines -join "`r`n"))
    Write-Ok "分卷与校验清单已生成（opencode.exe.sha256）"
}
Write-StepDone

if ($script:BuildErrors.Count -gt 0) {
    Write-Host ""
    Write-Host "构建出错，无法继续打包。" -ForegroundColor Red
    exit 1
}

Write-StepDone

# ============================================================
# 构建摘要
# ============================================================

$buildDuration = (Get-Date) - $script:BuildStart

Write-Banner "构建完成"

if ($script:BuildErrors.Count -gt 0) {
    Write-Host "错误 ($($script:BuildErrors.Count)):" -ForegroundColor Red
    foreach ($e in $script:BuildErrors) { Write-Host "  - $e" -ForegroundColor Red }
    Write-Host ""
}

if ($script:BuildWarnings.Count -gt 0) {
    Write-Host "警告 ($($script:BuildWarnings.Count)):" -ForegroundColor DarkYellow
    foreach ($w in $script:BuildWarnings) { Write-Host "  - $w" -ForegroundColor DarkYellow }
    Write-Host ""
}

Write-Host "  版本:       v$Version ($Channel)" -ForegroundColor White
Write-Host "  耗时:       $($buildDuration.TotalSeconds.ToString('F1'))s" -ForegroundColor White
Write-Host "  输出:       $ExePath" -ForegroundColor White
Write-Host ""

if ($script:BuildErrors.Count -gt 0) {
    exit 1
}
exit 0
