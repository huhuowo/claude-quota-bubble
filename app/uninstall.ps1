# 额度气泡 quota-bubble —— 停用（-Purge 同时删除数据文件夹，备份会先移到「文档\QuotaBubble-备份」）
param([switch]$Purge)
$ErrorActionPreference = 'Stop'
$dest = Join-Path $env:LOCALAPPDATA 'QuotaBubble'
$modDest = Join-Path $dest 'mod'
$notifyExe = Join-Path $dest 'QuotaBubbleNotify.exe'
Get-Process QuotaBubble -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'QuotaBubble\\bubble\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Write-Host '已关闭气泡'
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) '额度气泡.lnk'
if (Test-Path $lnk) { Remove-Item $lnk -Force; Write-Host '已取消开机自启' }

# settings.json：只拿掉自己加的 mod 目录和提醒钩子，其余原样保留
$helper = Join-Path $dest 'settings-json.ps1'
if (Test-Path $helper) {
  . $helper
  try {
    $cs = Read-ClaudeSettings (Get-ClaudeSettingsPath); $obj = $cs.obj; $changed = $false
    if ($obj.env -and ($obj.env.PSObject.Properties.Name -contains 'CLAUDE_CODE_PLUGIN_DIRS')) {
      $cur = [string]$obj.env.CLAUDE_CODE_PLUGIN_DIRS
      $parts = @($cur -split ';'); $keep = @($parts | Where-Object { $_.Trim() -ine $modDest })
      if ($keep.Count -ne $parts.Count) {
        $changed = $true
        $nonEmpty = @($keep | Where-Object { $_.Trim() })
        if ($nonEmpty.Count -gt 0) { $obj.env.CLAUDE_CODE_PLUGIN_DIRS = ($keep -join ';').Trim(';') } else { $obj.env.PSObject.Properties.Remove('CLAUDE_CODE_PLUGIN_DIRS') }
      }
    }
    if (Remove-MyHooks $obj $notifyExe) { $changed = $true }
    if ($changed) { Save-ClaudeSettings $cs (Join-Path $dest 'backup'); Write-Host '已从 settings.json 移除挂件的 mod 和提醒钩子（其余设置没动）' } else { Write-Host 'settings.json 里没有挂件的设置' }
  } catch { Write-Host "没能修改 settings.json：$($_.Exception.Message)。可以手动删掉里面含 QuotaBubble 的那几项" }
}
if ($Purge) {
  $bk = Join-Path $dest 'backup'
  if (Test-Path $bk) { $to = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'QuotaBubble-备份'; New-Item -ItemType Directory -Force $to | Out-Null; Copy-Item (Join-Path $bk '*') $to -Force; Write-Host "settings.json 的备份已移到 $to" }
  Set-Location $env:TEMP; Remove-Item $dest -Recurse -Force; Write-Host "已删除 $dest"
} else { Write-Host "数据和立绘留在 $dest ，不需要可以手动删除。" }
