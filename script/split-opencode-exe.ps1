<#
.SYNOPSIS
    手动把指定平台产物目录下的 opencode 可执行文件直接切分为分卷，并生成校验清单

.DESCRIPTION
    适用场景：在不重新构建的情况下，单独生成或重建 opencode 可执行文件的分卷。
    可执行文件本体（约 250 MB）超过 git 托管平台 100 MB 单文件限制，不入库；入库的
    是每卷 99 MB 的分卷（.part-001、.part-002、.part-003）与校验清单
    opencode[.exe].sha256（记录可执行文件本体与各卷的 SHA256）。
    处理逻辑与 build-win-x64.ps1 构建时、build-win10-x64-release-package.ps1
    打包时恢复校验的部分一致：打包脚本在可执行文件缺失时会从分卷合并恢复，
    并用本清单核对其完整性。

    支持的产物目录（-Target 参数，对应 packages/cli/dist/ 下的目录名）：
      cli-windows-x64        可执行文件名 opencode.exe
      cli-windows-arm64      opencode.exe
      cli-linux-x64          opencode
      cli-linux-x64-baseline opencode
      cli-linux-arm64        opencode
      cli-darwin-x64         opencode
      cli-darwin-arm64       opencode

.EXAMPLE
    .\script\split-opencode-exe.ps1                                    # 默认 cli-windows-x64
    .\script\split-opencode-exe.ps1 -Target cli-linux-x64              # 切分 Linux x64 产物
    .\script\split-opencode-exe.ps1 -Target cli-darwin-arm64 -PartSize 103809024
#>

param(
    [string]$Target = "cli-windows-x64",   # 产物目录名（packages/cli/dist/<Target>/bin）
    [long]$PartSize = 103809024            # 每卷 99 MB，低于 GitHub 100 MB 单文件限制
)

$ErrorActionPreference = "Stop"

$binDir = Join-Path $PSScriptRoot "..\packages\cli\dist\$Target\bin"
if ($Target -match "windows") { $exeName = "opencode.exe" } else { $exeName = "opencode" }
$exePath = Join-Path $binDir $exeName

if (-not (Test-Path $exePath)) {
    Write-Host "[FAIL] $exeName 不存在: $exePath" -ForegroundColor Red
    Write-Host "       可用的 -Target 取值见脚本头部说明；请先完成该平台的构建。" -ForegroundColor Red
    exit 1
}

# 1. 清理旧分卷（重新切分时）
Get-ChildItem $binDir -Filter "$exeName.part-*" -ErrorAction SilentlyContinue |
    Remove-Item -Force

# 2. 直接切分可执行文件（无压缩步骤）
$origName = Split-Path $exePath -Leaf
$total = (Get-Item $exePath).Length
$parts = [math]::Ceiling($total / $PartSize)
$stream = [System.IO.File]::OpenRead($exePath)
$results = @()
try {
    $buf = New-Object byte[] $PartSize
    for ($i = 1; $i -le $parts; $i++) {
        $read = $stream.Read($buf, 0, $PartSize)
        $name = "{0}.part-{1:D3}" -f $origName, $i
        $full = Join-Path $binDir $name
        $out = [System.IO.File]::Create($full)
        try { $out.Write($buf, 0, $read) } finally { $out.Close() }
        $sha = (Get-FileHash -Path $full -Algorithm SHA256).Hash.ToLower()
        $results += [pscustomobject]@{ Name = $name; Size = $read; Sha256 = $sha }
        Write-Host ("  [卷 {0:D3}] {1} 字节  sha256 {2}" -f $i, $read, $sha) -ForegroundColor Green
    }
} finally { $stream.Close() }

# 3. 生成校验清单（可执行文件本体 + 各卷；无 BOM，供打包脚本恢复后核对）
$exeSha = (Get-FileHash -Path $exePath -Algorithm SHA256).Hash.ToLower()
$manifest = @("$exeSha  $origName") + ($results | ForEach-Object { "$($_.Sha256)  $($_.Name)" })
[System.IO.File]::WriteAllText((Join-Path $binDir "$exeName.sha256"), ($manifest -join "`r`n"))
Write-Host "  [OK] 校验清单已生成: $exeName.sha256" -ForegroundColor Green

# 4. 入库提示
Write-Host ""
Write-Host "入库命令（在工程根目录执行）：" -ForegroundColor Cyan
Write-Host "  git add -f `"packages/cli/dist/$Target/bin/$exeName.part-001`" `"packages/cli/dist/$Target/bin/$exeName.part-002`" `"packages/cli/dist/$Target/bin/$exeName.part-003`" `"packages/cli/dist/$Target/bin/$exeName.sha256`""
