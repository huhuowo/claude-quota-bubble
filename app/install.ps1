# 额度气泡 quota-bubble —— 安装
# 1) 复制挂件、mod、音效到 %LOCALAPPDATA%\QuotaBubble（不覆盖你的设置、语录、角色、我的音效）
# 2) 用 Windows 自带的 csc.exe 编译 QuotaBubble.exe（启动器）和 QuotaBubble.Native.dll
# 3) 在 ~/.claude/settings.json 的 env.CLAUDE_CODE_PLUGIN_DIRS 里加入 mod 目录（先备份原文件）
# 4) 可选：开机自启（启动文件夹快捷方式，直接启动 QuotaBubble.exe，不弹黑窗）
# 5) 启动挂件
param([string]$Image = '', [ValidateSet('ask','yes','no','keep')][string]$Autostart = 'ask')
$ErrorActionPreference = 'Stop'
$src  = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $env:LOCALAPPDATA 'QuotaBubble'
$log  = New-Object System.Collections.Generic.List[string]
function Say([string]$m) { Write-Host $m; $log.Add($m) }

Say '== 额度气泡 安装 =='
New-Item -ItemType Directory -Force $dest, (Join-Path $dest 'characters'), (Join-Path $dest 'my-sounds') | Out-Null

# 停掉旧挂件（新版 QuotaBubble.exe，旧版 powershell 跑 bubble.ps1）
Get-Process QuotaBubble -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'QuotaBubble\\bubble\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 600

foreach ($f in 'bubble.ps1','widget.xaml','settings.xaml','theme.xaml','native.cs','launcher.cs','notify.cs','settings-json.ps1','icon.ico','uninstall.ps1','launch-hidden.vbs') { Copy-Item (Join-Path $src "app\$f") (Join-Path $dest $f) -Force }
foreach ($d in 'mod','sounds') {
  $t = Join-Path $dest $d; if (Test-Path $t) { Remove-Item $t -Recurse -Force }
  $from = if ($d -eq 'mod') { Join-Path $src 'mod' } else { Join-Path $src 'app\sounds' }
  Copy-Item $from $t -Recurse -Force
}
# 菜单图标（有就带上）
$ic = Join-Path $src 'app\icons'; if (Test-Path $ic) { New-Item -ItemType Directory -Force (Join-Path $dest 'icons') | Out-Null; Copy-Item (Join-Path $ic '*') (Join-Path $dest 'icons') -Force }
# 语录：没有就放默认的；旧版（没有 [分组]）的先备份再换成新版
$q = Join-Path $dest 'quotes.txt'
if (-not (Test-Path $q)) { Copy-Item (Join-Path $src 'app\quotes.txt') $q }
elseif (-not ((Get-Content $q -Raw -Encoding UTF8) -match '(?m)^\s*\[[a-z_]+\]')) {
  Copy-Item $q (Join-Path $dest ('quotes-old-' + (Get-Date -Format 'yyyyMMddHHmmss') + '.txt')) -Force
  Copy-Item (Join-Path $src 'app\quotes.txt') $q -Force
  Say '旧版语录已备份，换成了分组的新版语录'
}
# 新版本加了新分组（比如 [done]、[poke]）而你的语录里没有，就把这几组补上（不动你改过的其他组）
$qt = Get-Content $q -Raw -Encoding UTF8
$src2 = Get-Content (Join-Path $src 'app\quotes.txt') -Raw -Encoding UTF8
foreach ($gm in [regex]::Matches($src2, '(?m)^\s*\[([a-z_]+)\]')) {
  $g = $gm.Groups[1].Value
  if ($qt -match ('(?m)^\s*\[' + $g + '\]')) { continue }
  $m = [regex]::Match($src2, '(?ms)^\s*\[' + $g + '\].*?(?=^\s*#|^\s*\[|\z)')
  if ($m.Success) { [IO.File]::AppendAllText($q, "`r`n" + $m.Value.Trim() + "`r`n", (New-Object Text.UTF8Encoding($false))); Say "语录补上了 [$g] 一组" }
}
# 自带角色：没有同名角色时才放进去，不覆盖你改过的
$bc = Join-Path $src 'app\characters'
if (Test-Path $bc) { foreach ($c in Get-ChildItem $bc -Directory) { $t = Join-Path $dest "characters\$($c.Name)"; if (-not (Test-Path $t)) { Copy-Item $c.FullName $t -Recurse; Say "放入自带角色：$($c.Name)" } } }
Say "已复制到 $dest"

# 编译启动器与原生辅助
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$exe = Join-Path $dest 'QuotaBubble.exe'
if (Test-Path $csc) {
  $sma = [PSObject].Assembly.Location
  $o1 = & $csc /nologo /target:winexe /optimize+ "/out:$exe" "/win32icon:$(Join-Path $dest 'icon.ico')" "/r:$sma" (Join-Path $dest 'launcher.cs') 2>&1
  if ($LASTEXITCODE -ne 0) { Say "编译 QuotaBubble.exe 失败：$($o1 -join ' ')"; if (Test-Path $exe) { Remove-Item $exe -Force } } else { Say '已编译 QuotaBubble.exe' }
  $o3 = & $csc /nologo /target:exe /optimize+ "/out:$(Join-Path $dest 'QuotaBubbleNotify.exe')" /r:System.Web.Extensions.dll (Join-Path $dest 'notify.cs') 2>&1
  if ($LASTEXITCODE -ne 0) { Say "编译提醒转发失败（权限请求 / 任务完成提醒不可用）：$($o3 -join ' ')" } else { Say '已编译 QuotaBubbleNotify.exe' }
  $o2 = & $csc /nologo /target:library /optimize+ "/out:$(Join-Path $dest 'QuotaBubble.Native.dll')" (Join-Path $dest 'native.cs') 2>&1
  if ($LASTEXITCODE -ne 0) { Say "编译原生辅助失败（启动时会现场编译）：$($o2 -join ' ')"; Remove-Item (Join-Path $dest 'QuotaBubble.Native.dll') -Force -ErrorAction SilentlyContinue }
} else { Say '没找到 csc.exe，改用 wscript 隐藏启动' }

# 立绘（可选）：建成一个角色
$cfgPath = Join-Path $dest 'config.json'
$cfg = [ordered]@{}
if (Test-Path $cfgPath) { try { $j = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $cfg[$p.Name] = $p.Value } } catch {} }
if ($Image) {
  if (-not (Test-Path -LiteralPath $Image)) { throw "找不到立绘图片：$Image" }
  $cd = Join-Path $dest 'characters\我的立绘'; New-Item -ItemType Directory -Force $cd | Out-Null
  Copy-Item -LiteralPath $Image (Join-Path $cd ('idle' + [IO.Path]::GetExtension($Image).ToLower())) -Force
  $cfg['character'] = '我的立绘'
  Say "立绘：$cd"
}
($cfg | ConvertTo-Json -Depth 5) | Out-File $cfgPath -Encoding utf8

# settings.json：加 mod 目录和两个提醒钩子。只动自己的那几项，读写失败就跳过（挂件本身照常能用）
. (Join-Path $dest 'settings-json.ps1')
$modDest = Join-Path $dest 'mod'
$notifyExe = Join-Path $dest 'QuotaBubbleNotify.exe'
try {
  $cs = Read-ClaudeSettings (Get-ClaudeSettingsPath)
  $obj = $cs.obj; $changed = $false
  if (-not ($obj.PSObject.Properties.Name -contains 'env') -or $null -eq $obj.env) { $obj | Add-Member -NotePropertyName env -NotePropertyValue (New-Object psobject) -Force }
  $cur = if ($obj.env.PSObject.Properties.Name -contains 'CLAUDE_CODE_PLUGIN_DIRS') { [string]$obj.env.CLAUDE_CODE_PLUGIN_DIRS } else { $null }
  $parts = if ($cur) { @($cur -split ';') } else { @() }
  if (@($parts | Where-Object { $_.Trim() -ieq $modDest }).Count -eq 0) {
    $new = if ($cur) { $cur.TrimEnd(';') + ';' + $modDest } else { $modDest }   # 原样保留已有内容，只在末尾追加
    $obj.env | Add-Member -NotePropertyName CLAUDE_CODE_PLUGIN_DIRS -NotePropertyValue $new -Force
    $changed = $true; Say "settings.json：加入 mod 目录"
  }
  if (Test-Path $notifyExe) {
    $want = @{ Notification = ('"' + $notifyExe + '" notify'); Stop = ('"' + $notifyExe + '" stop') }
    # 先清掉自己旧版本留下的条目（命令不完全一样的），再补上当前这条
    foreach ($ev in $want.Keys) {
      $has = $false
      if ($obj.PSObject.Properties.Name -contains 'hooks' -and $obj.hooks -and $obj.hooks.PSObject.Properties.Name -contains $ev) {
        foreach ($g in @($obj.hooks.$ev)) { foreach ($l in @($g.hooks)) { if ($l -and [string]$l.command -eq $want[$ev]) { $has = $true } } }
      }
      if (-not $has) { if (Add-MyHook $obj $ev $want[$ev] $notifyExe) { $changed = $true; Say "settings.json：加入 $ev 提醒钩子（只追加，不动原有钩子）" } }
    }
  }
  if ($changed) { Save-ClaudeSettings $cs (Join-Path $dest 'backup'); Say '（修改前的 settings.json 已备份到 QuotaBubble\backup）' } else { Say 'settings.json 不用改' }
} catch { Say "没有修改 settings.json：$($_.Exception.Message)。挂件仍可使用，但额度自动写入和提醒要等这个问题解决后重新安装" }

# 开机自启
$startup = [Environment]::GetFolderPath('Startup')
$lnk = Join-Path $startup '额度气泡.lnk'
$want = $Autostart
if ($want -eq 'ask') { $ans = Read-Host '开机自动显示气泡吗？(y/N)'; $want = if ($ans -match '^[yY]') { 'yes' } else { 'no' } }
if ($want -eq 'keep') { $want = if (Test-Path $lnk) { 'yes' } else { 'no' } }
if ($want -eq 'yes') {
  $sh = New-Object -ComObject WScript.Shell; $s = $sh.CreateShortcut($lnk)
  if (Test-Path $exe) { $s.TargetPath = $exe; $s.Arguments = '' }
  else { $s.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'; $s.Arguments = '"' + (Join-Path $dest 'launch-hidden.vbs') + '"' }
  $s.WorkingDirectory = $dest; $s.Description = '额度气泡'; $s.IconLocation = (Join-Path $dest 'icon.ico'); $s.Save()
  Say '已设置开机自启'
} elseif (Test-Path $lnk) { Remove-Item $lnk -Force; Say '已取消开机自启' }

# 启动
if (Test-Path $exe) { Start-Process $exe -WorkingDirectory $dest }
else { Start-Process (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList ('"' + (Join-Path $dest 'launch-hidden.vbs') + '"') }
Say '气泡已启动。右键角色 → 设置…，可以换角色、调大小、改声音、选择只在 Claude 窗口里显示。'
$log | Out-File (Join-Path $dest 'install.log') -Encoding utf8
