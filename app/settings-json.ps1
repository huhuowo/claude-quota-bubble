# 额度气泡 quota-bubble —— 安全地改 ~/.claude/settings.json（安装和卸载共用）
# 原则：只碰自己加的东西；改之前确认文件能完整读写；写临时文件再原子替换；写前确认期间没被别人改过。
function Get-ClaudeSettingsPath {
  $dir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
  return (Join-Path $dir 'settings.json')
}
function Read-ClaudeSettings([string]$path) {
  $r = @{ path = $path; obj = (New-Object psobject); stamp = $null; raw = '' }
  if (Test-Path -LiteralPath $path) {
    $r.stamp = (Get-Item -LiteralPath $path).LastWriteTimeUtc
    $r.raw = [IO.File]::ReadAllText($path)
    if ($r.raw.Trim()) {
      $r.obj = $r.raw | ConvertFrom-Json -ErrorAction Stop      # 有重复键、坏 JSON 时这里就停，什么都不改
      $back = ($r.obj | ConvertTo-Json -Depth 50) | ConvertFrom-Json -ErrorAction Stop   # 确认能完整往返
      if ($null -eq $back) { throw 'settings.json 往返校验失败' }
    }
  }
  return $r
}
function Save-ClaudeSettings($r, [string]$backupDir) {
  $json = $r.obj | ConvertTo-Json -Depth 50
  [void]($json | ConvertFrom-Json -ErrorAction Stop)
  if ($r.stamp -and (Test-Path -LiteralPath $r.path) -and (Get-Item -LiteralPath $r.path).LastWriteTimeUtc -ne $r.stamp) { throw 'settings.json 在这期间被别的程序改过，为安全起见没有写入，请重新运行' }
  New-Item -ItemType Directory -Force (Split-Path $r.path) | Out-Null
  if ($r.raw -and $backupDir) {
    New-Item -ItemType Directory -Force $backupDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $backupDir ('settings-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')), $r.raw, (New-Object Text.UTF8Encoding($false)))
  }
  $tmp = $r.path + '.quota-bubble.tmp'
  [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
  if (Test-Path -LiteralPath $r.path) { [IO.File]::Replace($tmp, $r.path, [NullString]::Value) } else { [IO.File]::Move($tmp, $r.path) }
}
function Test-MyHookLeaf($leaf, [string]$exe) { return ($leaf -and $leaf.type -eq 'command' -and ([string]$leaf.command).IndexOf($exe, [StringComparison]::OrdinalIgnoreCase) -ge 0) }
# 只删命令里带挂件转发器完整路径的那一条；组里还有别人的钩子就保留组；组空了才删组，事件空了才删事件
function Remove-MyHooks($obj, [string]$exe) {
  if (-not ($obj.PSObject.Properties.Name -contains 'hooks') -or $null -eq $obj.hooks) { return $false }
  $changed = $false
  foreach ($ev in @($obj.hooks.PSObject.Properties.Name)) {
    $groups = @($obj.hooks.$ev); $newGroups = @(); $evChanged = $false
    foreach ($g in $groups) {
      if ($g -and ($g.PSObject.Properties.Name -contains 'hooks')) {
        $leaves = @($g.hooks); $keep = @($leaves | Where-Object { -not (Test-MyHookLeaf $_ $exe) })
        if ($keep.Count -ne $leaves.Count) {
          $evChanged = $true
          if ($keep.Count -eq 0) { continue }
          $g.hooks = [object[]]$keep
        }
      }
      $newGroups += , $g
    }
    if ($evChanged) {
      $changed = $true
      if ($newGroups.Count -eq 0) { $obj.hooks.PSObject.Properties.Remove($ev) } else { $obj.hooks.$ev = [object[]]$newGroups }
    }
  }
  if (@($obj.hooks.PSObject.Properties).Count -eq 0) { $obj.PSObject.Properties.Remove('hooks') }
  return $changed
}
function Add-MyHook($obj, [string]$event, [string]$command, [string]$exe) {
  if (-not ($obj.PSObject.Properties.Name -contains 'hooks') -or $null -eq $obj.hooks) { $obj | Add-Member -NotePropertyName hooks -NotePropertyValue (New-Object psobject) -Force }
  $groups = @(); if ($obj.hooks.PSObject.Properties.Name -contains $event) { $groups = @($obj.hooks.$event) }
  foreach ($g in $groups) { foreach ($l in @($g.hooks)) { if ($l -and $l.type -eq 'command' -and [string]$l.command -eq $command) { return $false } } }
  $groups += , [pscustomobject]@{ hooks = [object[]]@([pscustomobject]@{ type = 'command'; command = $command; timeout = 5 }) }
  $obj.hooks | Add-Member -NotePropertyName $event -NotePropertyValue ([object[]]$groups) -Force
  return $true
}
