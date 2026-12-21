param(
    [ValidateSet("N5","N4","N3","N2","N1")]
    [string]$Level = "N3",
    [int]$From = 1,
    [int]$To = 10
)

New-Item -ItemType Directory -Force -Path ".\tools\backups" | Out-Null

for ($p = $From; $p -le $To; $p++) {
    Write-Host "`n========== $Level 模拟卷 $($p.ToString('00')) ==========" -ForegroundColor Cyan

    python .\tools\gen_jlpt_pipeline.py generate --level $Level --paper $p
    if ($LASTEXITCODE -ne 0) { Write-Error "generate 失败 (paper=$p)，已停止。"; exit $LASTEXITCODE }

    python .\tools\gen_jlpt_pipeline.py qa --level $Level --paper $p
    if ($LASTEXITCODE -ne 0) { Write-Error "qa 失败 (paper=$p)，已停止。"; exit $LASTEXITCODE }

    python .\tools\gen_jlpt_pipeline.py merge --level $Level --paper $p
    if ($LASTEXITCODE -ne 0) { Write-Error "merge 失败 (paper=$p)，已停止。"; exit $LASTEXITCODE }

    # 移出备份文件，防止 Flutter 打包进 Web 静态资源
    Get-ChildItem ".\assets\data\jlpt_bank*.bak.json" -ErrorAction SilentlyContinue |
        Move-Item -Destination ".\tools\backups\" -Force
}

python .\tools\gen_jlpt_paper_audio.py --level $Level
if ($LASTEXITCODE -ne 0) { Write-Error "音频合成失败，可稍后单独重跑（支持断点续传）。"; exit $LASTEXITCODE }

Write-Host "`n完成！$Level 第 $From~$To 套已合并并更新 audioUrl。" -ForegroundColor Green