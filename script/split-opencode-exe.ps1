<#
.SYNOPSIS
    手动把 bin 目录下的 opencode.exe 直接切分为分卷

.DESCRIPTION
    适用场景：在不重新构建的情况下，单独生成或重建 opencode.exe 的分卷。
    exe 本体（约 250 MB）超过 git 托管平台 100 MB 单文件限制，不入库；入库的是
    每卷 95 MB 的分卷（.part-001、.part-002、.part-003）。
    处理逻辑与 build-win10-x64-release-package.ps1 构建时自动执行的部分一致：
    1. 清理旧分卷
    2. 将 exe 直接切分为分卷（无压缩步骤，几秒完成）
    3. 输出各卷的 SHA256

    打包脚本在 exe 缺失时，会自动从分卷合并恢复 exe。

.EXAMPLE
    .\script\split-opencode-exe.ps1
#>

param(
    [long]$PartSize = 99614720  # 每卷 95 MB，低于 GitHub 100 MB 单文件限制
)

$ErrorActionPreference = "Stop"

$binDir = Join-Path $PSScriptRoot "..\packages\cli\dist\cli-windows-x64\bin"
$exePath = Join-Path $binDir "opencode.exe"

if (-not (Test-Path $exePath)) {
    Write-Host "[FAIL] opencode.exe 不存在: $exePath" -ForegroundColor Red
    exit 1
}

# 1. 清理旧分卷（重新切分时）
Get-ChildItem $binDir -Filter "opencode.exe.part-*" -ErrorAction SilentlyContinue |
    Remove-Item -Force

# 2. 直接切分 exe（无压缩步骤）
$origName = Split-Path $exePath -Leaf
$total = (Get-Item $exePath).Length
$parts = [math]::Ceiling($total / $PartSize)
$stream = [System.IO.File]::OpenRead($exePath)
try {
    $buf = New-Object byte[] $PartSize
    for ($i = 1; $i -le $parts; $i++) {
        $read = $stream.Read($buf, 0, $PartSize)
        $name = "{0}.part-{1:D3}" -f $origName, $i
        $full = Join-Path $binDir $name
        $out = [System.IO.File]::Create($full)
        try { $out.Write($buf, 0, $read) } finally { $out.Close() }
        $sha = (Get-FileHash -Path $full -Algorithm SHA256).Hash.ToLower()
        Write-Host ("  [卷 {0:D3}] {1} 字节  sha256 {2}" -f $i, $read, $sha) -ForegroundColor Green
    }
} finally { $stream.Close() }

# 3. 入库提示
Write-Host ""
Write-Host "入库命令（在工程根目录执行）：" -ForegroundColor Cyan
Write-Host '  git add -f "packages/cli/dist/cli-windows-x64/bin/opencode.exe.part-001" "packages/cli/dist/cli-windows-x64/bin/opencode.exe.part-002" "packages/cli/dist/cli-windows-x64/bin/opencode.exe.part-003"'
