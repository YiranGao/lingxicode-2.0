<#
.SYNOPSIS
    打包 LingxiCode macOS ARM64 离线部署包

.DESCRIPTION
    把在 WSL2 中交叉编译好的 macOS ARM64 主程序、离线解析器、配置文件和启动脚本，
    打包成可以直接在内网 macOS 上部署的 tar.gz 包。依次执行：
    1. 环境检查（磁盘空间、压缩工具）
    2. 解析器缓存检查
    3. 取得主程序（从 WSL2 取回），核对完整性，切分卷并生成校验清单
    4. 组装部署目录
    5. 压缩为 tar.gz
    6. 生成校验清单

    主程序在 WSL2 中由 script/build-macos-arm64.sh 交叉编译产生。

.PARAMETER OutputDir
    组装目录（默认：工程根目录下的 dist-offline-macos-arm64）

.PARAMETER SkipCacheParsers
    跳过解析器下载步骤

.PARAMETER SkipArchive
    跳过压缩步骤

.PARAMETER WslDistro
    存放构建工程的 WSL2 发行版名称（默认：Ubuntu）

.PARAMETER WslProjectDir
    构建工程在 WSL2 中的路径（默认：~/lingxicode-2.0）

.PARAMETER NoFetch
    不从 WSL2 取回主程序，使用工程中已有的主程序；主程序不存在时，从入库的分卷合并恢复

.EXAMPLE
    .\script\build-macos-arm64-release-package.ps1
#>

param(
    [string]$OutputDir = "",
    [switch]$SkipCacheParsers,
    [switch]$SkipArchive,
    [string]$WslDistro = "Ubuntu",
    [string]$WslProjectDir = "~/lingxicode-2.0",
    [switch]$NoFetch
)

# ============================================================
# 工具函数
# ============================================================

$script:StepNumber = 0
$script:TotalSteps = 6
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
    Write-Host "[步骤 $script:StepNumber/$script:TotalSteps] $Text" -ForegroundColor Yellow
}

function Write-StepDone {
    $elapsed = (Get-Date) - $script:StepStart
    Write-Host "  用时 $($elapsed.TotalSeconds.ToString('F1')) 秒" -ForegroundColor DarkGray
}

function Write-Ok {
    param([string]$Text)
    Write-Host "  [完成] $Text" -ForegroundColor Green
}

function Write-Fail {
    param([string]$Text)
    Write-Host "  [失败] $Text" -ForegroundColor Red
    $script:BuildErrors += $Text
}

function Write-Warn {
    param([string]$Text)
    Write-Host "  [注意] $Text" -ForegroundColor DarkYellow
    $script:BuildWarnings += $Text
}

function Write-Info {
    param([string]$Text)
    Write-Host "  $Text" -ForegroundColor DarkGray
}

function Write-FileEntry {
    param([string]$Path, [long]$Size)
    $label = if ($Size -gt 1MB) { "$([math]::Round($Size/1MB,1)) MB" } else { "$([math]::Round($Size/1KB,1)) KB" }
    Write-Host "  [+] $Path ($label)" -ForegroundColor Green
}

function Get-SHA256 {
    param([string]$FilePath)
    $hash = Get-FileHash -Path $FilePath -Algorithm SHA256
    return $hash.Hash.ToLower()
}

# 以 UTF-8 不带 BOM、LF 换行写入文本文件。校验清单要在 Linux 上用 sha256sum -c 核对，
# 带 BOM 或带回车符都会导致核对失败。
function Write-TextFile {
    param([string]$FilePath, [string]$Content)
    $dir = Split-Path $FilePath -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = $Content.Replace("`r`n", "`n")
    [System.IO.File]::WriteAllText($FilePath, $text, [System.Text.UTF8Encoding]::new($false))
}

# 把 Windows 路径转换成 WSL2 中的路径，例如 D:\a\b 对应 /mnt/d/a/b
function ConvertTo-WslPath {
    param([string]$WindowsPath)
    $full = [System.IO.Path]::GetFullPath($WindowsPath)
    $drive = $full.Substring(0, 1).ToLower()
    return "/mnt/" + $drive + ($full.Substring(2) -replace "\\", "/")
}

# 检查文件是不是 macOS ARM64 的可执行程序。macOS 程序无法在 Windows 上运行，所以不能像 Windows 版那样
# 那样做冒烟测试，改为读取文件头。macOS 程序文件的头部含有处理器类型，0x0100000c 表示 ARM64。
function Test-MachoArm64 {
    param([string]$FilePath)
    $stream = [System.IO.File]::OpenRead($FilePath)
    try {
        $header = New-Object byte[] 4096
        $count = $stream.Read($header, 0, 4096)
        if ($count -lt 12) { return $false }
        # 程序文件开头的四个字节标识文件格式与字节顺序
        $isLittleEndian = ($header[0] -eq 0xCF -and $header[1] -eq 0xFA -and $header[2] -eq 0xED -and $header[3] -eq 0xFE)
        $isBigEndian = ($header[0] -eq 0xFE -and $header[1] -eq 0xED -and $header[2] -eq 0xFA -and $header[3] -eq 0xCF)
        $isUniversal = ($header[0] -eq 0xCA -and $header[1] -eq 0xFE -and $header[2] -eq 0xBA -and $header[3] -eq 0xBE)
        if (-not ($isLittleEndian -or $isBigEndian -or $isUniversal)) { return $false }

        # 把从指定位置开始的四个字节按大端顺序拼成一个数
        $readBigEndian = {
            param($at)
            return ([int64]$header[$at] * 16777216) + ([int64]$header[$at + 1] * 65536) + ([int64]$header[$at + 2] * 256) + [int64]$header[$at + 3]
        }
        # 把从指定位置开始的四个字节按小端顺序拼成一个数
        $readLittleEndian = {
            param($at)
            return ([int64]$header[$at + 3] * 16777216) + ([int64]$header[$at + 2] * 65536) + ([int64]$header[$at + 1] * 256) + [int64]$header[$at]
        }
        $arm64 = 16777228
        if ($isUniversal) {
            # 通用二进制文件：依次查看其中包含的每一种架构，有 ARM64 即可
            $entries = & $readBigEndian 4
            for ($i = 0; $i -lt $entries; $i++) {
                $at = 8 + $i * 20
                if ($at + 4 -gt $count) { break }
                if ((& $readBigEndian $at) -eq $arm64) { return $true }
            }
            return $false
        }
        if ($isLittleEndian) { $cpu = & $readLittleEndian 4 } else { $cpu = & $readBigEndian 4 }
        return ($cpu -eq $arm64)
    } finally {
        $stream.Close()
    }
}

# 按指定大小切分文件，返回每一卷的名称、大小和校验值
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

# 从 WSL2 中取回交叉编译好的主程序。WSL2 中还没有主程序，或者 WSL2 不可用时返回 $false。
function Import-BinaryFromWsl {
    $wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
    if (-not $wsl) {
        Write-Warn "没有找到 wsl.exe，无法从 WSL2 取回主程序"
        return $false
    }
    # wsl.exe 会向错误输出写入一条与代理有关的提示，这里放宽错误处理并丢弃它
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $wslHome = (& $wsl.Source -d $WslDistro -- sh -c 'echo $HOME' 2>$null | Select-Object -First 1)
        if (-not $wslHome) {
            Write-Warn "无法连接 WSL2 发行版 $WslDistro"
            return $false
        }
        $project = $WslProjectDir.Replace("~", $wslHome.Trim())
        $relative = "packages/cli/dist/cli-darwin-arm64"
        $source = "$project/$relative/bin/opencode"
        & $wsl.Source -d $WslDistro -- test -f $source 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "WSL2 中还没有主程序。请先在 WSL2 中运行 script/build-macos-arm64.sh"
            return $false
        }
        $targetDir = Join-Path $BuildDir "dist\cli-darwin-arm64"
        New-Item -ItemType Directory -Path (Join-Path $targetDir "bin") -Force | Out-Null
        & $wsl.Source -d $WslDistro -- cp $source (ConvertTo-WslPath (Join-Path $targetDir "bin\opencode")) 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "从 WSL2 复制主程序失败"
            return $false
        }
        # 构建信息中记录了主程序的校验值，取回之后用来核对复制是否完整
        $infoSource = "$project/$relative/build-info.json"
        & $wsl.Source -d $WslDistro -- test -f $infoSource 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            & $wsl.Source -d $WslDistro -- cp $infoSource (ConvertTo-WslPath (Join-Path $targetDir "build-info.json")) 2>$null
        }
        return $true
    } finally {
        $ErrorActionPreference = $previous
    }
}

# ============================================================
# 路径设置
# ============================================================

$ErrorActionPreference = "Stop"
$script:BuildStart = Get-Date

$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $OutputDir) {
    $OutputDir = Join-Path $ProjectRoot "dist-offline-macos-arm64"
}
$ParsersCacheDir = Join-Path $ProjectRoot "offline-cache\parsers"
$BuildDir = Join-Path $ProjectRoot "packages\cli"
$BinaryDir = Join-Path $BuildDir "dist\cli-darwin-arm64\bin"
$BinaryPath = Join-Path $BinaryDir "opencode"
$BuildInfoPath = Join-Path $BuildDir "dist\cli-darwin-arm64\build-info.json"
$ArtifactDir = Join-Path $ProjectRoot "artifacts\macos-arm64\release"
$ArtifactDirAttached = Join-Path $ProjectRoot "artifacts\macos-arm64\attached"
$TarExe = Join-Path $env:SystemRoot "System32\tar.exe"

Write-Banner "LingxiCode macOS ARM64 部署包打包"

# --- 步骤 1: 环境检查 ---
Write-Step "环境检查"

$drive = (Get-Item $ProjectRoot).Root.FullName
$freeSpace = (Get-PSDrive -Name $drive.Substring(0, 1)).Free
$freeGB = [math]::Round($freeSpace / 1GB, 1)
if ($freeGB -lt 2) {
    Write-Fail "磁盘空间不足: 剩余 ${freeGB} GB（至少需要 2 GB）"
} else {
    Write-Ok "磁盘空间: 剩余 ${freeGB} GB"
}

if (-not (Test-Path $TarExe)) {
    Write-Fail "没有找到 Windows 自带的压缩工具: $TarExe"
} else {
    Write-Ok "压缩工具: $TarExe"
}

$PackageJson = Get-Content (Join-Path $BuildDir "package.json") -Encoding UTF8 | ConvertFrom-Json
$Version = $PackageJson.version
$TarName = "lingxicode-offline-v${Version}-macos-arm64.tar.gz"
$TarPath = Join-Path $ArtifactDir $TarName
Write-Ok "版本: $Version"

Write-Host ""
Write-Host "  配置信息:" -ForegroundColor White
Write-Host "    工程根目录:   $ProjectRoot"
Write-Host "    组装目录:     $OutputDir"
Write-Host "    部署包目录:   $ArtifactDir"
Write-Host "    解析器缓存:   $ParsersCacheDir"
Write-Host "    部署包文件:   $TarPath"
Write-Host "    从 WSL2 取回: $(-not $NoFetch)"

if ($script:BuildErrors.Count -gt 0) {
    Write-Host ""
    Write-Host "环境检查没有通过，请修复上面的问题后重试。" -ForegroundColor Red
    exit 1
}
Write-StepDone

# --- 步骤 2: 解析器缓存 ---
Write-Step "解析器缓存"

if ($SkipCacheParsers) {
    Write-Info "已跳过下载（-SkipCacheParsers）"
} else {
    try {
        Push-Location $ProjectRoot
        bun run script/offline-cache-parsers.ts 2>&1 | ForEach-Object { Write-Info $_ }
        Pop-Location
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "部分解析器下载失败，将使用已有的缓存文件"
        }
    } catch {
        Pop-Location
        Write-Warn "解析器下载出错（不影响打包）"
    }
}

if (Test-Path $ParsersCacheDir) {
    $parserLangs = (Get-ChildItem $ParsersCacheDir -Directory).Count
    $parserFiles = (Get-ChildItem $ParsersCacheDir -Recurse -File).Count
    Write-Ok "解析器缓存: $parserLangs 个目录, $parserFiles 个文件"
} else {
    Write-Fail "没有找到解析器缓存: $ParsersCacheDir"
}
Write-StepDone

# --- 步骤 3: 取得主程序 ---
Write-Step "取得主程序"

if (-not $NoFetch) {
    $fetched = Import-BinaryFromWsl
    if ($fetched) { Write-Ok "已从 WSL2 取回主程序" }
}

if (-not (Test-Path $BinaryPath)) {
    # 主程序不存在时，从入库的分卷合并恢复（git 单文件限 100MB，库里保存的是分卷）
    $parts = Get-ChildItem $BinaryDir -Filter "opencode.part-*" -ErrorAction SilentlyContinue | Sort-Object Name
    if ($parts.Count -gt 0) {
        Write-Info "正在从分卷合并出主程序..."
        $sourceList = ($parts | ForEach-Object { $_.FullName }) -join "+"
        cmd /c copy /b "$sourceList" "$BinaryPath" | Out-Null
    }
    if (-not (Test-Path $BinaryPath)) {
        Write-Fail "没有找到主程序，也没有可以用来恢复的分卷: $BinaryPath"
        exit 1
    }
}

$binarySize = (Get-Item $BinaryPath).Length
$binarySha = Get-SHA256 $BinaryPath
Write-FileEntry "opencode" $binarySize
Write-Info "主程序的校验值: $binarySha"

if (-not (Test-MachoArm64 $BinaryPath)) {
    Write-Fail "主程序不是 macOS ARM64 的可执行程序，请确认构建时的目标平台是 darwin-arm64"
    exit 1
}
Write-Ok "文件头检查通过: macOS ARM64 可执行程序"

# 依据构建信息核对主程序是否完整
if (Test-Path $BuildInfoPath) {
    $buildInfo = Get-Content $BuildInfoPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($buildInfo.binarySha256 -and $buildInfo.binarySha256 -ne $binarySha) {
        Write-Fail "主程序与构建信息中记录的校验值不一致，复制过程中可能出了问题"
        exit 1
    }
    Write-Ok "与构建信息核对通过（提交 $($buildInfo.commit)，基底 $($buildInfo.bunBase)）"
}

# 切分主程序并生成校验清单。主程序本体不入库，入库的是分卷；之后主程序不存在时可以从分卷合并恢复。
Get-ChildItem $BinaryDir -Filter "opencode.part-*" -ErrorAction SilentlyContinue | Remove-Item -Force
$splitParts = Split-File $BinaryPath
foreach ($part in $splitParts) { Write-FileEntry $part.Name $part.Size }
$checksumLines = @("$binarySha  opencode") + ($splitParts | ForEach-Object { "$($_.Sha256)  $($_.Name)" })
Write-TextFile (Join-Path $BinaryDir "opencode.sha256") (($checksumLines -join "`n") + "`n")
Write-Ok "分卷和校验清单已生成（opencode.sha256）"
Write-StepDone

if ($script:BuildErrors.Count -gt 0) {
    Write-Host ""
    Write-Host "主程序检查没有通过，不能继续打包。" -ForegroundColor Red
    exit 1
}

# --- 步骤 4: 组装部署目录 ---
Write-Step "组装部署目录"

if (Test-Path $OutputDir) {
    Remove-Item $OutputDir -Recurse -Force
}
$OutputDirBin = Join-Path $OutputDir "bin"
New-Item -ItemType Directory -Path $OutputDirBin -Force | Out-Null

Copy-Item $BinaryPath (Join-Path $OutputDirBin "opencode") -Force
Write-FileEntry "bin/opencode" (Get-Item (Join-Path $OutputDirBin "opencode")).Length

if (Test-Path $ParsersCacheDir) {
    Copy-Item -Path $ParsersCacheDir -Destination (Join-Path $OutputDir "parsers") -Recurse -Force
    $parserTotalSize = (Get-ChildItem (Join-Path $OutputDir "parsers") -Recurse -File | Measure-Object -Property Length -Sum).Sum
    Write-FileEntry "parsers/" $parserTotalSize
}

if (-not (Test-Path $ArtifactDirAttached)) {
    Write-Fail "没有找到部署素材目录: $ArtifactDirAttached"
    exit 1
}
Copy-Item -Path "$ArtifactDirAttached\*" -Destination $OutputDir -Recurse -Force
Write-Info "已复制部署素材"

$RgPath = Join-Path $OutputDirBin "rg"
if (-not (Test-Path $RgPath)) {
    Write-Fail "没有找到文件搜索工具: $RgPath"
    exit 1
}
Write-FileEntry "bin/rg" (Get-Item $RgPath).Length

# 启动脚本在 Linux 上执行，必须是 LF 换行。素材在 Windows 上检出时可能变成 CRLF，这里统一转换。
$LauncherPath = Join-Path $OutputDir "lingxicode.sh"
if (-not (Test-Path $LauncherPath)) {
    Write-Fail "没有找到启动脚本: $LauncherPath"
    exit 1
}
$launcher = [System.IO.File]::ReadAllText($LauncherPath).Replace("`r`n", "`n").Replace("`r", "")
[System.IO.File]::WriteAllText($LauncherPath, $launcher, [System.Text.UTF8Encoding]::new($false))
if ($launcher.Contains("`r")) {
    Write-Fail "启动脚本中仍然含有回车符"
    exit 1
}
Write-Ok "启动脚本是 LF 换行"

$ReadmePath = Join-Path $OutputDir "README.txt"
if (Test-Path $ReadmePath) {
    $readme = [System.IO.File]::ReadAllText($ReadmePath).Replace("`r`n", "`n").Replace("`r", "")
    [System.IO.File]::WriteAllText($ReadmePath, $readme, [System.Text.UTF8Encoding]::new($false))
}
Write-StepDone

# --- 步骤 5: 压缩 ---
Write-Step "压缩为 tar.gz"

$archiveSize = 0
if ($SkipArchive) {
    Write-Info "已跳过压缩（-SkipArchive）"
} else {
    if (-not (Test-Path $ArtifactDir)) {
        New-Item -ItemType Directory -Path $ArtifactDir -Force | Out-Null
    }
    if (Test-Path $TarPath) {
        Remove-Item $TarPath -Force
    }
    # 使用 Windows 自带的压缩工具，并且写明完整路径。
    # 从其他程序里调用本脚本时，系统路径中可能排在前面的是另一种压缩工具，它在这个场景下会出错。
    Push-Location $OutputDir
    try {
        & $TarExe -czf $TarPath .
        $tarExit = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($tarExit -ne 0 -or -not (Test-Path $TarPath)) {
        Write-Fail "压缩失败（压缩工具的退出码是 $tarExit）"
    } else {
        $archiveSize = (Get-Item $TarPath).Length
        Write-FileEntry $TarName $archiveSize
    }
}
Write-StepDone

# --- 步骤 6: 生成校验清单 ---
Write-Step "生成校验清单"

$archiveSha = ""
if ($archiveSize -gt 0) {
    $archiveSha = Get-SHA256 $TarPath
    Write-TextFile (Join-Path $ArtifactDir "SHA256SUMS") ("$archiveSha  $TarName`n")
    Write-Ok "校验清单: $TarName"
    Write-Info "部署包的校验值: $archiveSha"
}
Write-StepDone

# ============================================================
# 汇总
# ============================================================

$buildDuration = (Get-Date) - $script:BuildStart

Write-Banner "打包完成"

if ($script:BuildWarnings.Count -gt 0) {
    Write-Host "需要注意的事项（$($script:BuildWarnings.Count) 项）:" -ForegroundColor DarkYellow
    foreach ($w in $script:BuildWarnings) { Write-Host "  - $w" -ForegroundColor DarkYellow }
    Write-Host ""
}

Write-Host "  版本:       v$Version" -ForegroundColor White
Write-Host "  用时:       $($buildDuration.TotalSeconds.ToString('F1')) 秒" -ForegroundColor White
Write-Host "  组装目录:   $OutputDir" -ForegroundColor White
if ($archiveSize -gt 0) {
    Write-Host "  部署包:     $TarPath ($([math]::Round($archiveSize/1MB,1)) MB)" -ForegroundColor White
}
Write-Host ""

Write-Host "  部署到 macOS（Apple Silicon）:" -ForegroundColor Cyan
Write-Host "  1. 把 $TarName 复制到目标机器"
Write-Host "  2. tar -xzf $TarName"
Write-Host "  3. chmod +x lingxicode.sh bin/opencode bin/rg"
Write-Host "  4. 若首次运行时系统提示无法验证开发者，在部署目录中执行: xattr -dr com.apple.quarantine ."
Write-Host "  5. 按需设置接口密钥: export ENTERPRISE_API_KEY='your-key'，或写入 config/opencode.json"
Write-Host "  6. ./lingxicode.sh"
Write-Host ""

Write-Host "  部署包超过 100 MB，不能直接提交到 git。请用 7-Zip 分卷压缩后，把各卷提交入库，"
Write-Host "  并把各卷的校验值补充到 SHA256SUMS 中。"
Write-Host ""

if ($script:BuildErrors.Count -gt 0) {
    Write-Host "出错的事项:" -ForegroundColor Red
    foreach ($e in $script:BuildErrors) { Write-Host "  - $e" -ForegroundColor Red }
    exit 1
}
exit 0
