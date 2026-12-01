#!/usr/bin/env pwsh
<#
vibe-time 发布脚本

一条命令完成：版本号递增 → 测试 → 提交 → 打 tag 推送。
tag 推送后 GitHub Actions（build-windows.yml）自动构建 setup.exe
并创建 GitHub Release（附件含 sha256 与安装脚本），本地无需打包。

用法：
    ./release.ps1                # patch 自动 +1（如 2.1.2 → 2.1.3）
    ./release.ps1 2.2.0          # 指定版本
    ./release.ps1 -SkipTest      # 跳过测试

说明：
    - 版本号唯一来源是 nsgo.yaml 的 version 字段（dist/ 里的 .version、
      安装脚本、setup.exe 均由 CI 的 nsgo build 生成）。
    - 本地 go test 是唯一测试门禁（CI 的 workflow 只构建不测试）。
    - 本机 GOROOT 环境变量指向旧版 Go，脚本在测试期自动清空。
    - 测试失败会自动还原 nsgo.yaml，不产生半成品提交。
#>
param(
    [string]$Version = '',
    [switch]$SkipTest
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Run([string]$desc, [scriptblock]$cmd) {
    Write-Host "+ $desc" -ForegroundColor Cyan
    & $cmd
    if ($LASTEXITCODE -ne 0) { throw "$desc 失败（exit $LASTEXITCODE）" }
}

# ---------- 前置检查：工作区干净、与远端一致 ----------
$dirty = git status --porcelain
if ($dirty) { throw "工作区不干净，先提交或清理：`n$dirty" }
Run 'git fetch origin' { git fetch origin }
$branch = (git branch --show-current).Trim()
if (-not $branch) { throw '不在分支上（detached HEAD）' }
$local = (git rev-parse $branch).Trim()
$remote = (git rev-parse "origin/$branch").Trim()
if ($local -ne $remote) { throw "$branch 与 origin/$branch 不一致（先 git pull --rebase / push）" }

# ---------- 版本号 ----------
$yaml = Get-Content nsgo.yaml -Raw
if ($yaml -notmatch '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\s*$') { throw 'nsgo.yaml 中未找到 version 字段' }
$cur = "$($Matches[1]).$($Matches[2]).$($Matches[3])"
if (-not $Version) { $Version = "$($Matches[1]).$($Matches[2]).$([int]$Matches[3] + 1)" }
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "版本号格式不对：$Version（应为 X.Y.Z）" }
$tag = "v$Version"
if (git rev-parse -q --verify "refs/tags/$tag") { throw "tag $tag 已存在" }
Write-Host "版本：$cur → $Version（tag $tag）" -ForegroundColor Green

# ---------- 写入 nsgo.yaml + 测试门禁（失败则还原版本号） ----------
try {
    # 用 .NET API 精确写入（UTF-8 无 BOM、不加尾换行），兼容各 pwsh 版本
    [System.IO.File]::WriteAllText(
        (Join-Path $PSScriptRoot 'nsgo.yaml'),
        ($yaml -replace "(?m)^version:\s*\S+", "version: $Version"),
        [System.Text.UTF8Encoding]::new($false))
    if (-not $SkipTest) {
        Run 'go test ./...' { $env:GOROOT = $null; go test ./... }
    }
} catch {
    git checkout -- nsgo.yaml
    throw
}

# ---------- 提交、打 tag、推送 ----------
Run 'git commit' { git add nsgo.yaml; git commit -m "chore: 版本 $Version" }
Run 'git tag' { git tag $tag }
Run 'git push' { git push origin $branch $tag }

Write-Host ""
Write-Host "完成：tag $tag 已推送，GitHub Actions 正在构建并创建 Release" -ForegroundColor Green
Write-Host "  构建进度：https://github.com/limengwei/VibeTime/actions"
Write-Host "  发布页：  https://github.com/limengwei/VibeTime/releases/tag/$tag"
