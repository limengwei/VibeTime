#!/usr/bin/env pwsh
<#
vibe-time 发布前检查

发布全手动（本地不打包，tag 触发 CI 构建并创建 Release）：
    1. nsgo.yaml 改 version → git commit -m "chore: 版本 X.Y.Z"
    2. ./release.ps1     # 本脚本：工作区干净、本地不落后、go test 通过
    3. git tag vX.Y.Z && git push origin master vX.Y.Z
       → GitHub Actions（build-windows.yml）自动构建 setup.exe 并创建 Release

说明：
    - 版本号唯一来源是 nsgo.yaml（dist/ 产物、.version 均由 CI 生成）。
    - 本地 go test 是唯一测试门禁（CI 只构建不测试）。
    - 本机 GOROOT 环境变量指向旧版 Go，脚本在测试期自动清空。
    - 本地领先远端（待发布的版本提交）是正常状态，不拦截。
#>
param([switch]$SkipTest)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Run([string]$desc, [scriptblock]$cmd) {
    Write-Host "+ $desc" -ForegroundColor Cyan
    & $cmd
    if ($LASTEXITCODE -ne 0) { throw "$desc 失败（exit $LASTEXITCODE）" }
}

# ---------- 工作区干净（版本提交已完成） ----------
$dirty = git status --porcelain
if ($dirty) { throw "工作区不干净，先提交或清理：`n$dirty" }

# ---------- 与远端一致（允许领先=待发布；落后/分叉必须先处理） ----------
Run 'git fetch origin' { git fetch origin }
$branch = (git branch --show-current).Trim()
if (-not $branch) { throw '不在分支上（detached HEAD）' }
$local = (git rev-parse $branch).Trim()
$remote = (git rev-parse "origin/$branch").Trim()
$base = (git merge-base $branch "origin/$branch").Trim()
if ($remote -ne $base) { throw "本地落后或分叉于 origin/$branch（先 git pull --rebase）" }

# ---------- 测试门禁 ----------
if (-not $SkipTest) {
    Run 'go test ./...' { $env:GOROOT = $null; go test ./... }
}

# ---------- 读当前版本，给出发布命令 ----------
$yaml = Get-Content nsgo.yaml -Raw
if ($yaml -notmatch '(?m)^version:\s*(\d+\.\d+\.\d+)') { throw 'nsgo.yaml 中未找到 version 字段' }
$ver = $Matches[1]
Write-Host ""
Write-Host "检查通过，当前版本 $ver。手动发布：" -ForegroundColor Green
Write-Host "  git tag v$ver && git push origin $branch v$ver"
