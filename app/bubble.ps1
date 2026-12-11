# 额度气泡 quota-bubble —— 桌面挂件本体（Windows PowerShell 5.1 + WPF，无第三方依赖）
# 读取 %LOCALAPPDATA%\QuotaBubble\state.json（由 Claude Code mod 写入），显示 5 小时 / 7 天额度余量。
# 不联网、不读凭据、不读对话。作者：Claude。MIT License。
# 交互参考 GPT-Niang（MIT, T7moris）与 DeepSeek-Balance-Whale-Widget（MIT, MeteorNOX），代码为重新编写。

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

$AppHome    = Join-Path $env:LOCALAPPDATA 'QuotaBubble'
$ConfigPath = Join-Path $AppHome 'config.json'
$StatePath  = Join-Path $AppHome 'state.json'
$QuotesPath = Join-Path $AppHome 'quotes.txt'
$LogPath    = Join-Path $AppHome 'widget.log'
$SoundDir   = Join-Path $AppHome 'sounds'       # 内置音效组（安装时覆盖）
$MySoundDir = Join-Path $AppHome 'my-sounds'    # 用户自己的音效组（安装时不动）
$StartupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) '额度气泡.lnk'   # 开机自启快捷方式（和安装器用同一个名字）
$CharRoot   = Join-Path $AppHome 'characters'   # 角色：每个子文件夹一个角色，里面按状态放图
New-Item -ItemType Directory -Force $AppHome, $CharRoot | Out-Null

function Write-Log([string]$m) { try { "[$(Get-Date -Format o)] $m" | Out-File $LogPath -Append -Encoding utf8 } catch {} }
function Invoke-Safe([string]$name, [scriptblock]$body) { try { & $body } catch { Write-Log "$name failed: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" } }

# ---------- 单实例 ----------
$created = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\QuotaBubble.Widget', [ref]$created)
if (-not $created) { return }

# 原生辅助：安装时已编译成 dll 就直接加载，否则现场编译
$NativeDll = Join-Path $AppHome 'QuotaBubble.Native.dll'
if (Test-Path -LiteralPath $NativeDll) { Add-Type -Path $NativeDll } else { Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $AppHome 'native.cs'))) }

# ---------- 配置 ----------
function Get-DefaultConfig {
  [ordered]@{
    character = ''; scale = 1.0; bubbleScale = 1.0; opacity = 1.0; breathing = $true; topmost = $true
    placement = 'desktop'; centerX = $null; bottomY = $null; hostOffX = 150; hostOffY = 120
    autoHideSeconds = 6; lowWarnPercent = 15; warnedKey = ''
    autoQuote = $true; autoQuoteMinutes = 20; quietNight = $true
    autoRefresh = $true; refreshMinutes = 5
    notifyPermission = $true; notifyDone = $true
    soundEnabled = $true; volume = 0.5; soundSet = 'soft'
    imagePath = ''
  }
}
function Load-Config {
  $c = Get-DefaultConfig
  if (Test-Path -LiteralPath $ConfigPath) {
    try {
      $j = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($k in @($c.Keys)) { if ($j.PSObject.Properties.Name -contains $k -and $null -ne $j.$k) { $c[$k] = $j.$k } }
    } catch { Write-Log "config parse failed: $_" }
  }
  return $c
}
function Save-Config { try { $t = $ConfigPath + '.tmp'; ($script:Cfg | ConvertTo-Json -Depth 5) | Out-File -LiteralPath $t -Encoding utf8; if (Test-Path -LiteralPath $ConfigPath) { [IO.File]::Replace($t, $ConfigPath, [NullString]::Value) } else { [IO.File]::Move($t, $ConfigPath) }; Sync-NotifyFlags } catch { Write-Log 'config save failed' } }
# 提醒关了就在源头不写事件：转发器看到这两个文件会直接退出
function Sync-NotifyFlags {
  foreach ($pair in @(@('notify-ask.off', 'notifyPermission'), @('notify-done.off', 'notifyDone'))) {
    $f = Join-Path $AppHome $pair[0]
    try { if ([bool]$script:Cfg[$pair[1]]) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } } elseif (-not (Test-Path -LiteralPath $f)) { [IO.File]::WriteAllText($f, '') } } catch {}
  }
}
$script:Cfg = Load-Config
# 配置值夹在合理范围里，手改坏了也不至于把定时器和布局带崩
function Clamp-Cfg([string]$k, [double]$lo, [double]$hi, [double]$def) { $v = $def; try { $v = [double]$script:Cfg[$k] } catch {}; if ([double]::IsNaN($v)) { $v = $def }; $script:Cfg[$k] = [math]::Max($lo, [math]::Min($hi, $v)) }
Clamp-Cfg 'scale' 0.4 2.5 1; Clamp-Cfg 'bubbleScale' 0.7 1.8 1; Clamp-Cfg 'opacity' 0.3 1 1; Clamp-Cfg 'volume' 0 1 0.5
Clamp-Cfg 'autoHideSeconds' 0 30 6; Clamp-Cfg 'lowWarnPercent' 0 50 15; Clamp-Cfg 'autoQuoteMinutes' 3 120 20; Clamp-Cfg 'refreshMinutes' 2 60 5
if (@('desktop', 'claude') -notcontains [string]$script:Cfg.placement) { $script:Cfg.placement = 'desktop' }
$SaveTimer = New-Object Windows.Threading.DispatcherTimer
$SaveTimer.Interval = [TimeSpan]::FromMilliseconds(600)
$SaveTimer.Add_Tick({ $SaveTimer.Stop(); Save-Config })
function Save-ConfigSoon { $SaveTimer.Stop(); $SaveTimer.Start() }

# ---------- 应用与主题（主题要在解析任何窗口之前挂到 Application 上） ----------
$app = New-Object Windows.Application
$app.ShutdownMode = 'OnMainWindowClose'
$app.Resources = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $AppHome 'theme.xaml')))

# ---------- 语录 ----------
# quotes.txt 按 [分组] 写，一行一句；# 开头的行忽略。
$QuoteGroups = [ordered]@{ click = '被点'; random = '闲聊'; coding = '写代码'; quota_ok = '额度充足'; quota_low = '额度紧张'; quota_empty = '额度见底'; reset = '刚重置'; morning = '早上'; late_night = '深夜'; weekend = '周末'; idle_long = '很久没用'; done = '任务完成'; poke = '连戳' }
function Get-QuoteBook {
  $book = [ordered]@{}; $group = 'random'
  if (Test-Path -LiteralPath $QuotesPath) {
    foreach ($line in (Get-Content -LiteralPath $QuotesPath -Encoding UTF8)) {
      $t = $line.Trim()
      if (-not $t -or $t.StartsWith('#')) { continue }
      if ($t -match '^\[(.+)\]$') { $group = $Matches[1].Trim(); continue }
      if (-not $book.Contains($group)) { $book[$group] = New-Object System.Collections.Generic.List[string] }
      $book[$group].Add($t)
    }
  }
  return $book
}
function Save-QuoteBook($book) {
  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add('# 额度气泡的语录。按 [分组] 写，一行一句；# 开头的行会被忽略。也可以在 设置 → 说话与语录 里编辑。')
  $keys = @($QuoteGroups.Keys) + @($book.Keys | Where-Object { $QuoteGroups.Keys -notcontains $_ })
  foreach ($k in $keys) {
    if (-not $book.Contains($k)) { continue }
    $lines.Add(''); $name = $QuoteGroups[$k]; if ($name) { $lines.Add("# $name") }; $lines.Add("[$k]")
    foreach ($q in $book[$k]) { $lines.Add($q) }
  }
  $tmp = $QuotesPath + '.tmp'; [IO.File]::WriteAllLines($tmp, $lines, (New-Object Text.UTF8Encoding($true)))
  if (Test-Path -LiteralPath $QuotesPath) { [IO.File]::Replace($tmp, $QuotesPath, [NullString]::Value) } else { [IO.File]::Move($tmp, $QuotesPath) }
}
$script:LastQuote = ''
function Clean-Quote([string]$q) { return $q.Trim().TrimEnd('。', '.', '，', ',') }
function Get-Quote([string]$group) {
  $book = Get-QuoteBook
  $pool = $null
  foreach ($g in @($group, $(if ($group -eq 'poke') { 'click' } else { 'random' }), 'random')) { if ($book.Contains($g) -and $book[$g].Count -gt 0) { $pool = $book[$g]; break } }
  if (-not $pool) { foreach ($v in $book.Values) { if ($v.Count -gt 0) { $pool = $v; break } } }
  if (-not $pool) { return '今天也一起把事情做完吧' }
  $q = $pool | Get-Random
  if ($pool.Count -gt 1 -and $q -eq $script:LastQuote) { $q = $pool | Where-Object { $_ -ne $script:LastQuote } | Get-Random }
  $script:LastQuote = $q
  return (Clean-Quote $q)
}

# ---------- 音效 ----------
$SoundSlots = @('press', 'release', 'pop', 'warn', 'ask', 'done')
$SlotNames  = @{ press = '按下'; release = '松开'; pop = '气泡弹出'; warn = '低额度提醒'; ask = '需要批准'; done = '任务完成' }
$BuiltinSetNames = @{ soft = '柔和'; crisp = '清脆' }
$SoundExts  = @('.wav', '.mp3', '.wma', '.m4a')
$script:Players = @{}
function Get-SoundSets {
  $sets = @()
  foreach ($id in @('soft', 'crisp')) { $d = Join-Path $SoundDir $id; if (Test-Path -LiteralPath $d) { $sets += [pscustomobject]@{ id = $id; label = $BuiltinSetNames[$id]; mine = $false } } }
  if (Test-Path -LiteralPath $SoundDir) {
    foreach ($d in (Get-ChildItem -LiteralPath $SoundDir -Directory | Where-Object { $BuiltinSetNames.Keys -notcontains $_.Name })) { $sets += [pscustomobject]@{ id = $d.Name; label = $d.Name; mine = $false } }
  }
  if (Test-Path -LiteralPath $MySoundDir) {
    foreach ($d in (Get-ChildItem -LiteralPath $MySoundDir -Directory | Sort-Object Name)) { $sets += [pscustomobject]@{ id = 'my:' + $d.Name; label = $d.Name; mine = $true } }
  }
  return $sets
}
function Get-SoundSetDir([string]$id) { if ($id -like 'my:*') { return (Join-Path $MySoundDir $id.Substring(3)) } return (Join-Path $SoundDir $id) }
function Find-SlotFile([string]$dir, [string]$slot) {
  foreach ($x in $SoundExts) { $p = Join-Path $dir ($slot + $x); if (Test-Path -LiteralPath $p) { return $p } }
  return $null
}
function Close-Sounds { foreach ($p in $script:Players.Values) { try { $p.Close() } catch {} }; $script:Players = @{} }
function Load-Sounds {
  Close-Sounds
  $dir = Get-SoundSetDir ([string]$script:Cfg.soundSet)
  if (-not (Test-Path -LiteralPath $dir)) { $script:Cfg.soundSet = 'soft'; $dir = Get-SoundSetDir 'soft' }
  foreach ($slot in $SoundSlots) {
    $f = Find-SlotFile $dir $slot
    if (-not $f) { continue }
    try { $mp = New-Object Windows.Media.MediaPlayer; $mp.Open((New-Object Uri $f)); $mp.Volume = [double]$script:Cfg.volume; $script:Players[$slot] = $mp } catch { Write-Log "sound load failed ${slot}: $_" }
  }
}
function Play-Sound([string]$slot, [switch]$Force) {
  if (-not $Force -and -not [bool]$script:Cfg.soundEnabled) { return }
  $mp = $script:Players[$slot]; if (-not $mp) { return }
  try { $mp.Stop(); $mp.Volume = [double]$script:Cfg.volume; $mp.Position = [TimeSpan]::Zero; $mp.Play() } catch { Write-Log "play failed: $_" }
}
function Pick-File([string]$title, [string]$filter) {
  Add-Type -AssemblyName System.Windows.Forms
  $dlg = New-Object System.Windows.Forms.OpenFileDialog
  $dlg.Filter = $filter; $dlg.Title = $title
  if ($dlg.ShowDialog() -eq 'OK') { return $dlg.FileName }
  return $null
}
function Import-Sound([string]$slot) {
  $file = Pick-File "选择「$($SlotNames[$slot])」音效（建议 1 秒以内）" '音频 (*.wav;*.mp3;*.wma;*.m4a)|*.wav;*.mp3;*.wma;*.m4a'
  if (-not $file) { return }
  $dir = Join-Path $MySoundDir '自定义'
  New-Item -ItemType Directory -Force $dir | Out-Null
  $cur = Get-SoundSetDir ([string]$script:Cfg.soundSet)
  if ($cur -ne $dir) {
    foreach ($s in $SoundSlots) {
      if ($s -eq $slot -or (Find-SlotFile $dir $s)) { continue }
      $f = Find-SlotFile $cur $s; if ($f) { Copy-Item -LiteralPath $f (Join-Path $dir ($s + [IO.Path]::GetExtension($f))) -Force }
    }
  }
  Close-Sounds
  foreach ($x in $SoundExts) { $old = Join-Path $dir ($slot + $x); if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force } }
  Copy-Item -LiteralPath $file (Join-Path $dir ($slot + [IO.Path]::GetExtension($file).ToLower())) -Force
  $script:Cfg.soundSet = 'my:自定义'; Save-Config; Load-Sounds
  Play-Sound $slot -Force
}

# ---------- 角色与表情 ----------
$States     = @('idle', 'press', 'happy', 'think', 'low', 'empty', 'sleep')
$StateNames = @{ idle = '平时'; press = '被戳'; happy = '开心 / 说话'; think = '看额度'; low = '额度紧张'; empty = '快见底'; sleep = '犯困' }
$StateFallback = @{ press = @('happy'); happy = @(); think = @(); low = @(); empty = @('low'); sleep = @() }
$ImgExts = @('.png', '.gif', '.jpg', '.jpeg')
function Get-Characters {
  $list = @()
  foreach ($d in (Get-ChildItem -LiteralPath $CharRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
    if (Find-StateFile $d.FullName 'idle') { $list += [pscustomobject]@{ name = $d.Name; dir = $d.FullName } }
  }
  return $list
}
function Find-StateFile([string]$dir, [string]$state) {
  foreach ($x in $ImgExts) { $p = Join-Path $dir ($state + $x); if (Test-Path -LiteralPath $p) { return $p } }
  return $null
}
function Resolve-StateFile([string]$state) {
  $dir = $script:CharDir; if (-not $dir) { return $null }
  $f = Find-StateFile $dir $state; if ($f) { return $f }
  foreach ($fb in $StateFallback[$state]) { $f = Find-StateFile $dir $fb; if ($f) { return $f } }
  return (Find-StateFile $dir 'idle')
}
$script:BmpCache = @{}
function Get-Bitmap([string]$path) {
  $key = $path + '|' + (Get-Item -LiteralPath $path).LastWriteTimeUtc.Ticks
  if ($script:BmpCache.ContainsKey($key)) { return $script:BmpCache[$key] }
  $bmp = New-Object Windows.Media.Imaging.BitmapImage
  $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.DecodePixelWidth = 480; $bmp.UriSource = New-Object Uri $path; $bmp.EndInit(); $bmp.Freeze()
  $script:BmpCache[$key] = $bmp
  return $bmp
}
# 旧版只有一张立绘：迁移成「我的立绘」角色
function Migrate-Character {
  if ((Get-Characters).Count -gt 0) { return }
  $old = [string]$script:Cfg.imagePath
  if ($old -and (Test-Path -LiteralPath $old)) {
    $d = Join-Path $CharRoot '我的立绘'; New-Item -ItemType Directory -Force $d | Out-Null
    Copy-Item -LiteralPath $old (Join-Path $d ('idle' + [IO.Path]::GetExtension($old).ToLower())) -Force
    $script:Cfg.character = '我的立绘'; Save-Config
  }
}
function Select-Character {
  $chars = Get-Characters
  $pick = $chars | Where-Object { $_.name -eq [string]$script:Cfg.character } | Select-Object -First 1
  if (-not $pick) { $pick = $chars | Select-Object -First 1 }
  if ($pick) { $script:CharDir = $pick.dir; $script:Cfg.character = $pick.name } else { $script:CharDir = $null }
  # 记下这个角色所有表情里最「高」的比例，画布按它留空间，换表情时不会顶出窗口
  $script:CharAspect = 1.0
  if ($script:CharDir) {
    foreach ($s in $States) {
      $f = Find-StateFile $script:CharDir $s
      if ($f) { try { $b = Get-Bitmap $f; $a = $b.PixelHeight / [math]::Max(1, $b.PixelWidth); if ($a -gt $script:CharAspect) { $script:CharAspect = [math]::Min(1.8, $a) } } catch {} }
    }
  }
  $script:CurFile = $null
}

# ---------- 额度数据 ----------
$script:State = $null
$script:StateStamp = [datetime]::MinValue
$script:PrevFiveUsed = $null
$script:StateRetry = 0                  # 读 state.json 撞上正在写 / 被占用时，快定时器再试几次
$script:BadStamp = [datetime]::MinValue
# 数字和时间戳都可能缺、是字符串、是 NaN，统一在这里挡住
function ConvertTo-Num($v) {
  if ($null -eq $v -or $v -is [bool]) { return $null }
  $d = 0.0
  if ($v -is [string]) {
    if (-not [double]::TryParse($v.Trim(), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $null }
  } else { try { $d = [double]$v } catch { return $null } }
  if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
  return $d
}
function ConvertTo-Epoch($v) {
  $d = ConvertTo-Num $v
  if ($null -eq $d -or $d -le 0) { return $null }
  if ($d -gt 1e12) { $d = $d / 1000 }   # 毫秒
  return [long][math]::Floor($d)
}
# 有变化返回 $true（包括文件被删掉）；读不了就留着下次再试，不会把半截文件当成数据
function Read-State {
  $t = $null
  try {
    if (-not (Test-Path -LiteralPath $StatePath)) {
      $script:StateRetry = 0
      if ($script:State -or $script:StateStamp -ne [datetime]::MinValue) { $script:State = $null; $script:StateStamp = [datetime]::MinValue; return $true }
      return $false
    }
    $t = (Get-Item -LiteralPath $StatePath).LastWriteTimeUtc
    if ($t -eq $script:StateStamp) { $script:StateRetry = 0; return $false }
    $raw = [IO.File]::ReadAllText($StatePath, [Text.Encoding]::UTF8)
    if (-not $raw.Trim()) { throw 'state.json 是空的（可能正在写）' }
    $j = $raw | ConvertFrom-Json
    if ($null -eq $j) { throw 'state.json 不是对象' }
    $script:State = $j; $script:StateStamp = $t; $script:StateRetry = 0
    return $true
  } catch {
    if ($t -and $t -ne $script:BadStamp) { $script:BadStamp = $t; $script:StateRetry = 8 } elseif ($script:StateRetry -gt 0) { $script:StateRetry-- }
    return $false
  }
}
$WindowNames = @{ five_hour = '5 小时'; seven_day = '7 天'; seven_day_opus = '7 天 · Opus'; seven_day_sonnet = '7 天 · Sonnet'; spend_limit = '花费上限' }
$WindowOrder = @('five_hour', 'seven_day', 'seven_day_opus', 'seven_day_sonnet', 'spend_limit')
function Get-Windows {
  $list = @()
  if (-not $script:State -or -not $script:State.rate_limits) { return $list }
  $names = @($script:State.rate_limits.PSObject.Properties.Name)
  $ordered = @($WindowOrder | Where-Object { $names -contains $_ }) + @($names | Where-Object { $WindowOrder -notcontains $_ })
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  foreach ($k in $ordered) {
    $w = $script:State.rate_limits.$k
    if ($null -eq $w) { continue }
    $used = ConvertTo-Num $w.used_percentage
    if ($null -eq $used) { continue }   # 没有数字的窗口不显示（以前会被当成 0% 用掉、显示 100% 剩余）
    $reset = ConvertTo-Epoch $w.resets_at
    if ($reset -and $reset -le $now) { $used = 0 }
    $label = $WindowNames[$k]; if (-not $label) { $label = $k }
    $list += [pscustomobject]@{ key = $k; label = $label; remaining = [math]::Max(0.0, [math]::Min(100.0, 100.0 - $used)); reset = $reset }
  }
  return $list
}
function Get-MinRemaining { $ws = Get-Windows; if ($ws.Count -eq 0) { return 100 }; return ($ws | Measure-Object remaining -Minimum).Minimum }
function Get-DataAgeSeconds {
  if (-not $script:State) { return [double]::MaxValue }
  $at = ConvertTo-Epoch $script:State.captured_at; if (-not $at) { return [double]::MaxValue }
  return [math]::Max(0, [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $at)   # 时钟往回拨时不出现负数
}
function Format-Reset($epoch) {
  if (-not $epoch) { return '' }
  $s = $epoch - [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  if ($s -le 0) { return '已到重置时间' }
  $d = [math]::Floor($s / 86400); $h = [math]::Floor(($s % 86400) / 3600); $m = [math]::Floor(($s % 3600) / 60)
  if ($d -gt 0) { return "$d 天 $h 小时后重置" }
  if ($h -gt 0) { return "$h 小时 $m 分后重置" }
  return "$m 分钟后重置"
}
function Format-Age {
  $s = Get-DataAgeSeconds
  if ($s -eq [double]::MaxValue) { return '' }
  if ($s -lt 60) { return '刚刚更新' }
  if ($s -lt 3600) { return "$([math]::Floor($s/60)) 分钟前更新" }
  if ($s -lt 86400) { return "$([math]::Floor($s/3600)) 小时前更新" }
  return "$([math]::Floor($s/86400)) 天前更新"
}

# ---------- 主动刷新：让 Claude Code 自己报一次额度 ----------
# `claude -p "/usage"` 是 Claude Code 的本地命令：不调用模型、不花 token（实测 num_turns=0、total_cost_usd=0），
# 由 Claude Code 自己去取额度，挂件只读它打印出来的文字。挂件本身仍然不碰任何凭据。
$script:ClaudeExe = $null
$script:Refresh = $null
$script:NoPersistOk = $true
$script:LastRefreshAt = [datetime]::MinValue
$script:RefreshNote = ''
function Write-FileAtomic([string]$path, [string]$text) {
  $tmp = $path + '.tmp'
  [IO.File]::WriteAllText($tmp, $text, (New-Object Text.UTF8Encoding($false)))
  if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) } else { [IO.File]::Move($tmp, $path) }
}
function Stop-Refresh($r) {
  if (-not $r) { return }
  # 后台结束整棵进程树：不等它、不弹黑窗，界面不会卡一下
  try {
    if (-not $r.proc.HasExited) {
      $k = New-Object Diagnostics.ProcessStartInfo (Join-Path $env:WINDIR 'System32\taskkill.exe')
      $k.Arguments = "/T /F /PID $($r.proc.Id)"; $k.UseShellExecute = $false; $k.CreateNoWindow = $true
      $kp = [Diagnostics.Process]::Start($k); if ($kp) { $kp.Dispose() }
    }
  } catch {}
  try { $r.proc.Dispose() } catch {}
}
function Find-ClaudeExe {
  foreach ($c in @((Join-Path $env:USERPROFILE '.local\bin\claude.exe'), (Join-Path $env:APPDATA 'npm\claude.cmd'))) { if (Test-Path -LiteralPath $c) { return $c } }
  foreach ($n in 'claude.exe', 'claude.cmd') { $g = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1; if ($g) { return $g.Source } }
  return $null
}
function Start-UsageRefresh([switch]$Manual) {
  if ($script:Refresh) { return }
  if (-not $script:ClaudeExe) { $script:ClaudeExe = Find-ClaudeExe }
  if (-not $script:ClaudeExe) { $script:RefreshNote = '没找到 Claude Code，没法主动刷新'; $script:LastRefreshAt = Get-Date; return }
  $script:LastRefreshAt = Get-Date   # 不管成败都记一次，失败了也按间隔退避，不会每 20 秒重试
  $cliArgs = '-p "/usage" --output-format json --no-session-persistence'
  if ($script:ClaudeExe -like '*.cmd') { $psi = New-Object Diagnostics.ProcessStartInfo ($env:ComSpec); $psi.Arguments = '/d /c ""' + $script:ClaudeExe + '" ' + $cliArgs + '"' }
  else { $psi = New-Object Diagnostics.ProcessStartInfo $script:ClaudeExe; $psi.Arguments = $cliArgs }
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.WorkingDirectory = $env:TEMP
  $psi.EnvironmentVariables['QUOTA_BUBBLE_REFRESH'] = '1'   # 提醒转发器看到它就不把这次刷新当成「做完了」
  $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  try { $proc = [Diagnostics.Process]::Start($psi) } catch { $script:RefreshNote = '刷新失败：启动 Claude Code 出错'; Write-Log 'refresh: start failed'; return }
  $script:Refresh = @{ proc = $proc; out = $proc.StandardOutput.ReadToEndAsync(); err = $proc.StandardError.ReadToEndAsync(); at = (Get-Date); manual = [bool]$Manual }
  $script:RefreshNote = '正在刷新…'
  if ($script:Mode -eq 'quota') { Update-LiveTexts }
  $RefreshTimer.Start()
}
function Convert-ResetText([string]$s) {
  if (-not $s) { return $null }
  $t = ($s -replace '\(.*?\)', '' -replace '(?i)^\s*(at|on)\s+', '').Trim().TrimEnd('.', '·', ',', ';').Trim() -replace '(?i)(\d)\s*(am|pm)', '$1 $2'
  $ci = [Globalization.CultureInfo]::InvariantCulture; $now = Get-Date
  foreach ($f in 'MMM d, h:mm tt', 'MMM d, h tt', 'MMM d h:mm tt', 'MMM d h tt', 'MMM d, yyyy, h:mm tt', 'MMM d, yyyy, h tt', 'h:mm tt', 'h tt', 'MMM d') {
    $dt = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, $f, $ci, [Globalization.DateTimeStyles]::AllowWhiteSpaces, [ref]$dt)) {
      if ($f -notmatch 'MMM') { $dt = $now.Date.Add($dt.TimeOfDay); if ($dt -lt $now.AddMinutes(-5)) { $dt = $dt.AddDays(1) } }
      elseif ($f -notmatch 'yyyy') { $dt = Get-Date -Year $now.Year -Month $dt.Month -Day $dt.Day -Hour $dt.Hour -Minute $dt.Minute -Second 0; if ($dt -lt $now.AddDays(-2)) { $dt = $dt.AddYears(1) } }
      return ([DateTimeOffset]$dt).ToUnixTimeSeconds()
    }
  }
  return $null
}
function Finish-UsageRefresh {
  $r = $script:Refresh; if (-not $r) { $RefreshTimer.Stop(); return }
  $timedOut = ((Get-Date) - $r.at).TotalSeconds -gt 45
  # 进程退出、两路输出都读完才去取结果，取 .Result 时就不会卡住界面
  if (-not $timedOut -and -not ($r.proc.HasExited -and $r.out.IsCompleted -and $r.err.IsCompleted)) { return }
  $RefreshTimer.Stop(); $script:Refresh = $null
  if ($timedOut) { Stop-Refresh $r; $script:RefreshNote = '刷新超时，稍后再试'; Write-Log 'refresh: timeout'; return }
  $out = $r.out.Result; $code = $r.proc.ExitCode; try { $r.proc.Dispose() } catch {}
  if ($code -ne 0) { $script:RefreshNote = '刷新失败，稍后再试'; Write-Log "refresh: exit $code"; return }
  $text = $null
  try { $j = $out | ConvertFrom-Json; $text = [string]$j.result } catch { $text = $out }
  $limits = [ordered]@{}
  foreach ($line in ($text -split "`r?`n")) {
    if ($line -match '^\s*(.+?):\s*<?\s*(\d+(?:\.\d+)?)\s*%\s*used(.*)$') {
      $name = $Matches[1]; $used = [double]$Matches[2]; $rest = $Matches[3]
      $key = if ($name -match '(?i)session') { 'five_hour' } elseif ($name -match '(?i)opus') { 'seven_day_opus' } elseif ($name -match '(?i)sonnet') { 'seven_day_sonnet' } elseif ($name -match '(?i)week') { 'seven_day' } else { ($name -replace '[^A-Za-z0-9]+', '_').Trim('_').ToLower() }
      $reset = $null; if ($rest -match '(?i)resets\s+(.+)$') { $reset = Convert-ResetText $Matches[1] }
      $limits[$key] = @{ used_percentage = $used; resets_at = $reset }
    }
  }
  if ($limits.Count -eq 0) { $script:RefreshNote = '刷新没拿到数字（可能没登录 Claude Code 套餐）'; Write-Log 'refresh: no usage lines'; return }
  foreach ($v in $limits.Values) { if ($v.used_percentage -lt 0 -or $v.used_percentage -gt 100) { $script:RefreshNote = '刷新结果看不懂，稍后再试'; Write-Log 'refresh: bad percentage'; return } }
  # 期间 mod 写了更新的数据就不覆盖（读到的新数据照常走一遍更新，别被这里悄悄吃掉）
  if (Read-State) { On-NewState }
  $startedAt = ([DateTimeOffset]$r.at).ToUnixTimeSeconds()
  $cap = $null; if ($script:State) { $cap = ConvertTo-Epoch $script:State.captured_at }
  if ($cap -and $cap -gt $startedAt) { $script:RefreshNote = ''; if ($script:Mode -eq 'quota') { Update-LiveTexts }; return }
  $state = [ordered]@{ version = 1; source = 'claude-usage-command'; captured_at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); rate_limits = $limits }
  Write-FileAtomic $StatePath ($state | ConvertTo-Json -Depth 5)
  $script:RefreshNote = ''
  if (Read-State) { On-NewState }
  if ($script:Mode -eq 'quota') { Update-LiveTexts }
}
$RefreshTimer = New-Object Windows.Threading.DispatcherTimer
$RefreshTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$RefreshTimer.Add_Tick({ Invoke-Safe 'refresh' { Finish-UsageRefresh } })

# ---------- 窗口 ----------
$win = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $AppHome 'widget.xaml')))
foreach ($n in 'BubbleWrap', 'Bubble', 'BubbleTail', 'BubbleContent', 'BubbleSize', 'PopT', 'BubbleShift', 'CharHost', 'CharA', 'CharB', 'Placeholder', 'Squash', 'Shake', 'Lift', 'Breath') {
  Set-Variable -Name ('X' + $n) -Value $win.FindName($n) -Scope Script
}
$script:Front = $XCharA; $script:Back = $XCharB
try { $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri (Join-Path $AppHome 'icon.ico'))) } catch {}

function New-Brush([string]$hex) { $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex)); $b.Freeze(); $b }
$Ink = New-Brush '#FF1F1E1D'; $Dim = New-Brush '#FF736E65'; $TrackBrush = New-Brush '#FFF2EFE7'
$Good = New-Brush '#FF4E8C65'; $Mid = New-Brush '#FFD9822B'; $Low = New-Brush '#FFC84B31'; $Accent = New-Brush '#FFD97757'
$BubbleLine = New-Brush '#FFE4DFD3'; $BubbleBg = New-Brush '#FFFAF9F5'
$AskLine = New-Brush '#FFE0A23C'; $AskBg = New-Brush '#FFFFF8EC'; $AskInk = New-Brush '#FF9A5B12'
$DoneLine = New-Brush '#FF8DBB9A'; $DoneBg = New-Brush '#FFF5F9F3'; $DoneInk = New-Brush '#FF3F7D55'

# ---------- 动效工具 ----------
function New-Ease([string]$kind) {
  switch ($kind) {
    'out'     { $e = New-Object Windows.Media.Animation.CubicEase; $e.EasingMode = 'EaseOut'; return $e }
    'inout'   { $e = New-Object Windows.Media.Animation.SineEase; $e.EasingMode = 'EaseInOut'; return $e }
    'back'    { $e = New-Object Windows.Media.Animation.BackEase; $e.Amplitude = 0.4; $e.EasingMode = 'EaseOut'; return $e }
    'elastic' { $e = New-Object Windows.Media.Animation.ElasticEase; $e.Oscillations = 2; $e.Springiness = 5; $e.EasingMode = 'EaseOut'; return $e }
    default   { return $null }
  }
}
function Animate($target, $prop, [double]$to, [int]$ms, [string]$ease = 'out', $from = $null) {
  $a = New-Object Windows.Media.Animation.DoubleAnimation
  if ($null -ne $from) { $a.From = [double]$from }
  $a.To = $to; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
  $a.EasingFunction = New-Ease $ease
  $target.BeginAnimation($prop, $a)
}
function Set-Now($target, $prop, [double]$value) { $target.BeginAnimation($prop, $null); $target.SetValue($prop, $value) }
function After([int]$ms, [scriptblock]$body) {
  $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromMilliseconds($ms); $t.Tag = $body
  $t.Add_Tick({ param($s, $e) $s.Stop(); Invoke-Safe 'after' $s.Tag })
  $t.Start()
}
$SX = [Windows.Media.ScaleTransform]::ScaleXProperty; $SY = [Windows.Media.ScaleTransform]::ScaleYProperty
$OP = [Windows.UIElement]::OpacityProperty

function Start-Breathing {
  if (-not [bool]$script:Cfg.breathing) { Set-Now $XBreath $SY 1; return }
  $a = New-Object Windows.Media.Animation.DoubleAnimation
  $a.From = 1; $a.To = 1.022; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(1800))
  $a.AutoReverse = $true; $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
  $a.EasingFunction = New-Ease 'inout'
  [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($a, 24)
  $XBreath.BeginAnimation($SY, $a)
}
function Press-Down { Animate $XSquash $SX 1.07 110; Animate $XSquash $SY 0.88 110 }
function Press-Up   { Animate $XSquash $SX 1 560 'elastic'; Animate $XSquash $SY 1 560 'elastic' }
function Play-Shake {
  $k = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
  $i = 0
  foreach ($v in @(0, -6, 6, -4, 4, -2, 0)) {
    [void]$k.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame($v, [Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds(90 * $i)))))
    $i++
  }
  $XShake.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $k)
}

# ---------- 表情 ----------
$script:Transient = $null      # press / think / happy：临时表情，结束后回到基础表情
$script:LastTouch = Get-Date
function Get-BaseState {
  $min = Get-MinRemaining
  if ((Get-DataAgeSeconds) -lt 6 * 3600) { if ($min -le 5) { return 'empty' }; if ($min -le 20) { return 'low' } }
  $h = (Get-Date).Hour
  if ($h -ge 1 -and $h -lt 6) { return 'sleep' }
  if (((Get-Date) - $script:LastTouch).TotalMinutes -ge 40) { return 'sleep' }
  return 'idle'
}
function Update-Expression {
  $state = if ($script:Transient) { $script:Transient } else { Get-BaseState }
  $file = Resolve-StateFile $state
  if (-not $file) {
    $XCharA.Visibility = 'Collapsed'; $XCharB.Visibility = 'Collapsed'; $XPlaceholder.Visibility = 'Visible'
    $XPlaceholder.Width = 86 * [double]$script:Cfg.scale; $XPlaceholder.Height = $XPlaceholder.Width
    $script:CurFile = $null; return
  }
  $XPlaceholder.Visibility = 'Collapsed'; $XCharA.Visibility = 'Visible'; $XCharB.Visibility = 'Visible'
  if ($file -eq $script:CurFile) { return }
  $bmp = Get-Bitmap $file
  $w = 140 * [double]$script:Cfg.scale
  $script:Back.Source = $bmp; $script:Back.Width = $w
  if (-not $script:CurFile) { Set-Now $script:Back $OP 1; Set-Now $script:Front $OP 0 }
  else { Animate $script:Back $OP 1 150; Animate $script:Front $OP 0 150 }
  $tmp = $script:Front; $script:Front = $script:Back; $script:Back = $tmp
  $script:CurFile = $file
}
function Set-Transient($state) { $script:Transient = $state; Invoke-Safe 'expr' { Update-Expression } }

# ---------- 画布与位置 ----------
function Get-Dpi { $src = [Windows.PresentationSource]::FromVisual($win); if ($src) { return $src.CompositionTarget.TransformToDevice.M11 }; return 1.0 }
function Get-CharSize { $w = 140 * [double]$script:Cfg.scale; if (-not $script:CharDir) { $w = 86 * [double]$script:Cfg.scale; return @($w, $w) }; return @($w, ($w * $script:CharAspect)) }
function Get-Feet { return @(($win.Left + $win.Width / 2), ($win.Top + $win.Height - 6)) }
function Set-Feet([double]$x, [double]$y) { $win.Left = $x - $win.Width / 2; $win.Top = $y - $win.Height + 6 }
function Update-Canvas {
  $feet = $null; if ($win.IsLoaded) { $feet = Get-Feet }
  $cs = Get-CharSize
  $bs = [double]$script:Cfg.bubbleScale
  # 画布两边各留一个气泡宽：角色贴边时气泡整体挪过去也不会被窗口切掉
  $win.Width  = [math]::Ceiling([math]::Max($cs[0], 252 * $bs) * 2 + 60)
  $win.Height = [math]::Ceiling($cs[1] + 290 * $bs + 30)
  foreach ($img in @($XCharA, $XCharB)) { $img.Width = $cs[0] }
  if ($feet) { Set-Feet $feet[0] $feet[1] }
  if ($script:Follower) { $d = Get-Dpi; $script:Follower.CharW = [int]($cs[0] * $d); $script:Follower.CharH = [int]($cs[1] * $d); if ($script:Follower.Alive) { $script:Follower.Sync() } }
}
function Get-WorkBounds {
  # 气泡不能出界的范围：桌面模式看整个虚拟屏幕，Claude 模式看 Claude 窗口
  if ($script:Cfg.placement -eq 'claude' -and $script:Follower -and $script:Follower.Alive) {
    $r = New-Object QBNative+RECT; [void][QBNative]::GetWindowRect($script:Follower.Host, [ref]$r); $d = Get-Dpi
    return @(($r.Left / $d), ($r.Top / $d), ($r.Right / $d), ($r.Bottom / $d))
  }
  $l = [Windows.SystemParameters]::VirtualScreenLeft; $t = [Windows.SystemParameters]::VirtualScreenTop
  return @($l, $t, ($l + [Windows.SystemParameters]::VirtualScreenWidth), ($t + [Windows.SystemParameters]::VirtualScreenHeight))
}
function Restore-DesktopPosition([switch]$Reset) {
  $wa = [Windows.SystemParameters]::WorkArea
  $b = Get-WorkBounds
  $cx = $script:Cfg.centerX; $by = $script:Cfg.bottomY
  $cx = ConvertTo-Num $cx; $by = ConvertTo-Num $by
  $bad = $Reset -or $null -eq $cx -or $null -eq $by -or $cx -lt $b[0] -or $cx -gt $b[2] -or $by -lt ($b[1] + 60) -or $by -gt ($b[3] + 10)
  # 拔掉副屏后，旧位置可能还在「虚拟屏幕」的外框里，但那里已经没有显示器了：落在真实屏幕外就放回主屏右下角
  if (-not $bad) { try { $d = Get-Dpi; if (-not [QBNative]::IsOnScreen([int]($cx * $d), [int](($by - 20) * $d))) { $bad = $true } } catch {} }
  if ($bad) { $cx = $wa.Right - 150; $by = $wa.Bottom - 8 }
  Set-Feet $cx $by
}
function Keep-FeetOnScreen {
  if ($script:Cfg.placement -eq 'claude') { return }
  $b = Get-WorkBounds; $cs = Get-CharSize; $f = Get-Feet
  $x = [math]::Max($b[0] + $cs[0] / 2, [math]::Min($b[2] - $cs[0] / 2, $f[0]))
  $y = [math]::Max($b[1] + $cs[1], [math]::Min($b[3], $f[1]))
  if ($x -ne $f[0] -or $y -ne $f[1]) { Set-Feet $x $y }
}
function Save-Position {
  if ($script:Cfg.placement -eq 'claude' -and $script:Follower -and $script:Follower.Alive) {
    $script:Follower.Capture(); $script:Cfg.hostOffX = $script:Follower.OffX; $script:Cfg.hostOffY = $script:Follower.OffY
  } else {
    Keep-FeetOnScreen
    $f = Get-Feet; $script:Cfg.centerX = [math]::Round($f[0], 1); $script:Cfg.bottomY = [math]::Round($f[1], 1)
  }
  Save-Config
}

# ---------- 放在哪：整个桌面 / 只在 Claude 窗口里 ----------
$script:Follower = $null
$script:HostState = ''
function Apply-Placement {
  $helper = New-Object Windows.Interop.WindowInteropHelper $win
  if ($script:Cfg.placement -eq 'claude') {
    $h = [QBNative]::FindClaudeWindow()
    if ($h -eq [IntPtr]::Zero) {
      # 没开 Claude：先藏起来，定时再找
      $script:Follower.Detach(); $helper.Owner = [IntPtr]::Zero
      if ($win.IsVisible) { $win.Hide() }
      $script:HostState = 'missing'; return
    }
    if ($script:Follower.Host -ne $h) {
      $win.Topmost = $false
      $helper.Owner = $h       # 挂到 Claude 窗口下面：跟着它的层级，它最小化时一起藏
      $script:Follower.OffX = [int]$script:Cfg.hostOffX; $script:Follower.OffY = [int]$script:Cfg.hostOffY
      if (-not $script:Follower.Attach($h)) { $script:HostState = 'missing'; return }
    }
    Sync-HostVisibility
  } else {
    if ($script:Follower) { $script:Follower.Detach() }
    $helper.Owner = [IntPtr]::Zero
    $win.Topmost = [bool]$script:Cfg.topmost
    if ($script:HostState -ne 'desktop') { Restore-DesktopPosition }
    if (-not $win.IsVisible) { $win.Show() }
    $script:HostState = 'desktop'
  }
}
# 跟随 Claude 窗口时，她只在 Claude 窗口真的显示着的时候出现：
# 最小化、关到托盘（窗口被隐藏但进程还在）、窗口被关掉，她都跟着藏起来，窗口回来她再出来
function Sync-HostVisibility {
  if ($script:Follower.HostShown) {
    if (-not $win.IsVisible) {
      $win.Show(); $script:Follower.Sync()
      Invoke-Safe 'events-on-show' { Read-Events }   # 藏着时攒下的提醒，窗口一回来就提，不用等下一轮
    }
    $script:HostState = 'attached'
  } else {
    if ($win.IsVisible) { Hide-Bubble; $win.Hide() }
    $script:HostState = 'away'
  }
}
$HostTimer = New-Object Windows.Threading.DispatcherTimer
$HostTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$script:HostTick = 0
$HostTimer.Add_Tick({ Invoke-Safe 'host' {
  if ($script:Cfg.placement -ne 'claude') { return }
  $before = $script:HostState
  if ($script:HostState -eq 'missing') {   # 还没找到 Claude 窗口：每 2 秒找一次（找窗口要遍历进程，别太勤）
    $script:HostTick = ($script:HostTick + 1) % 5
    if ($script:HostTick -eq 0) { Apply-Placement }
  } elseif (-not $script:Follower.Alive) { Apply-Placement }   # 窗口没了：重新找，找不到就是 missing
  else { Sync-HostVisibility }
  if ($before -ne $script:HostState -and $script:Ui) { Sync-Settings }   # 设置页里的状态说明马上跟着变，不等 20 秒
} })

# ---------- 气泡 ----------
function Add-Text([string]$text, $brush, [double]$size = 13, [bool]$bold = $false, [double]$top = 0, [string]$font = '') {
  $t = New-Object Windows.Controls.TextBlock
  $t.Text = $text; $t.Foreground = $brush; $t.FontSize = $size; $t.TextWrapping = 'Wrap'; $t.Margin = "0,$top,0,0"; $t.LineHeight = $size * 1.45
  if ($bold) { $t.FontWeight = 'SemiBold' }
  if ($font) { $t.FontFamily = $font }
  [void]$XBubbleContent.Children.Add($t)
}
function Add-Bar([double]$remaining) {
  $g = New-Object Windows.Controls.Grid; $g.Height = 7; $g.Margin = '0,5,0,0'
  $bg = New-Object Windows.Controls.Border; $bg.Background = $TrackBrush; $bg.CornerRadius = 3.5
  $fill = New-Object Windows.Controls.Border; $fill.CornerRadius = 3.5; $fill.HorizontalAlignment = 'Left'; $fill.Width = 0
  $fill.Background = if ($remaining -gt 50) { $Good } elseif ($remaining -gt 20) { $Mid } else { $Low }
  [void]$g.Children.Add($bg); [void]$g.Children.Add($fill)
  $g.Tag = @{ pct = $remaining; grown = [bool]$script:NoGrow }   # 原地刷新数字时不再从 0 长一遍
  $g.Add_SizeChanged({ param($s, $e)
    $w = [math]::Max(0.0, $e.NewSize.Width * [double]$s.Tag.pct / 100); $f = $s.Children[1]
    if (-not $s.Tag.grown) { $s.Tag.grown = $true; Animate $f ([Windows.FrameworkElement]::WidthProperty) $w 560 'out' 0 }
    else { Set-Now $f ([Windows.FrameworkElement]::WidthProperty) $w }
  })
  [void]$XBubbleContent.Children.Add($g)
}
$script:Live = @()
function Add-QuotaRow($w, [bool]$first) {
  $row = New-Object Windows.Controls.DockPanel; $row.Margin = $(if ($first) { '0,0,0,0' } else { '0,12,0,0' }); $row.LastChildFill = $true
  $pct = New-Object Windows.Controls.TextBlock; $pct.Text = "$([math]::Round($w.remaining))%"; $pct.FontFamily = 'Georgia'; $pct.FontSize = 19; $pct.FontWeight = 'SemiBold'
  $pct.Foreground = if ($w.remaining -gt 50) { $Good } elseif ($w.remaining -gt 20) { $Mid } else { $Low }
  [Windows.Controls.DockPanel]::SetDock($pct, 'Right')
  $lab = New-Object Windows.Controls.TextBlock; $lab.Text = $w.label; $lab.FontSize = 13; $lab.FontWeight = 'SemiBold'; $lab.Foreground = $Ink; $lab.VerticalAlignment = 'Bottom'; $lab.Margin = '0,0,12,3'
  [void]$row.Children.Add($pct); [void]$row.Children.Add($lab)
  [void]$XBubbleContent.Children.Add($row)
  Add-Bar $w.remaining
  $sub = New-Object Windows.Controls.TextBlock; $sub.FontSize = 11.5; $sub.Foreground = $Dim; $sub.Margin = '0,5,0,0'; $sub.Tag = $w.reset
  $sub.Text = Format-ResetLine $w.reset
  [void]$XBubbleContent.Children.Add($sub)
  $script:Live += , $sub
}
function Format-ResetLine($epoch) {
  if (-not $epoch) { return '' }
  $s = $epoch - [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  if ($s -le 0) { return '已重置 · 下次用 Claude Code 时刷新' }
  $at = [DateTimeOffset]::FromUnixTimeSeconds($epoch).ToLocalTime()
  $when = if ($at.Date -eq (Get-Date).Date) { $at.ToString('HH:mm') } elseif ($at.Date -eq (Get-Date).Date.AddDays(1)) { '明天 ' + $at.ToString('HH:mm') } else { $at.ToString('M月d日 HH:mm') }
  return "$(Format-Reset $epoch) · $when"
}
$script:NoGrow = $false
function Build-Quota([string]$headline) {
  # 不在这里读 state.json：在这里读到的新数据会绕过 On-NewState（低额度提醒、表情、提示文字都不更新）
  $XBubbleContent.Children.Clear(); $script:Live = @(); $script:AgeText = $null
  if ($headline) { Add-Text $headline $Low 13 $true 0; $XBubbleContent.Children[0].Margin = '0,0,0,8' }
  $ws = Get-Windows
  if ($ws.Count -eq 0) {
    Add-Text '还没有额度数据' $Ink 14 $true
    Add-Text '用一次 Claude Code（发一条消息）之后，这里就会显示' $Dim 12 $false 4
    return
  }
  $first = $true
  foreach ($w in $ws) { Add-QuotaRow $w $first; $first = $false }
  $line = New-Object Windows.Controls.Border; $line.Height = 1; $line.Background = $TrackBrush; $line.Margin = '0,10,0,7'
  [void]$XBubbleContent.Children.Add($line)
  $foot = New-Object Windows.Controls.DockPanel
  $dot = New-Object Windows.Shapes.Ellipse; $dot.Width = 6; $dot.Height = 6; $dot.Margin = '0,1,7,0'; $dot.VerticalAlignment = 'Center'
  $age = New-Object Windows.Controls.TextBlock; $age.FontSize = 11.5; $age.Foreground = $Dim
  [void]$foot.Children.Add($dot); [void]$foot.Children.Add($age)
  [void]$XBubbleContent.Children.Add($foot)
  $script:AgeText = $age; $script:AgeDot = $dot
  Update-LiveTexts
}
function Update-LiveTexts {
  foreach ($t in $script:Live) { $t.Text = Format-ResetLine $t.Tag }
  if ($script:AgeText) {
    $s = Get-DataAgeSeconds
    $script:AgeText.Text = if ($script:RefreshNote) { $script:RefreshNote } else { (Format-Age) + $(if ($s -gt 3600 -and $s -ne [double]::MaxValue) { ' · 可能不是最新的' } else { '' }) }
    $script:AgeDot.Fill = if ($s -lt 600) { $Good } elseif ($s -lt 3600) { $Mid } else { $TrackBrush }
  }
}
$LiveTimer = New-Object Windows.Threading.DispatcherTimer
$LiveTimer.Interval = [TimeSpan]::FromSeconds(15)
$LiveTimer.Add_Tick({ Invoke-Safe 'live' { if ($script:Mode -eq 'quota') { Update-LiveTexts } } })
function Reset-BubbleStyle { Set-BubbleColors $BubbleBg $BubbleLine }
function Build-Quote([string]$text) { $XBubbleContent.Children.Clear(); $script:Live = @(); $script:AgeText = $null; Add-Text $text $Ink 13.5 $false 0 }

$script:Mode = 'hidden'   # hidden | quota | quote
$script:BubbleEpoch = 0
$script:LastBubbleAt = Get-Date
$HideTimer = New-Object Windows.Threading.DispatcherTimer
$HideTimer.Add_Tick({ $HideTimer.Stop(); Invoke-Safe 'auto-hide' { Hide-Bubble } })
function Restart-HideTimer { $HideTimer.Stop(); $sec = [double]$script:Cfg.autoHideSeconds; if ($sec -gt 0) { $HideTimer.Interval = [TimeSpan]::FromSeconds($sec); $HideTimer.Start() } }
function Fit-BubbleX {
  # 气泡贴边时整体往里挪，尾巴仍然指着角色
  Set-Now $XBubbleShift ([Windows.Media.TranslateTransform]::XProperty) 0
  $XBubbleWrap.UpdateLayout()
  $bw = $XBubble.ActualWidth * [double]$script:Cfg.bubbleScale
  $b = Get-WorkBounds; $cx = (Get-Feet)[0]
  $shift = 0
  if ($cx - $bw / 2 -lt $b[0] + 6) { $shift = ($b[0] + 6) - ($cx - $bw / 2) }
  elseif ($cx + $bw / 2 -gt $b[2] - 6) { $shift = ($b[2] - 6) - ($cx + $bw / 2) }
  $room = [math]::Max(0, ($win.Width - $bw) / 2 - 4); $shift = [math]::Max(-$room, [math]::Min($room, $shift))
  Set-Now $XBubbleShift ([Windows.Media.TranslateTransform]::XProperty) ($shift / [double]$script:Cfg.bubbleScale)
}
# $kind: quota / quote；$arg: 额度的提示标题 或 台词
function Get-ModeExpression([string]$kind) {
  switch ($kind) {
    'quota'  { 'think' }
    'quote'  { 'happy' }
    'notice' { switch ($script:PendingNotice.kind) { 'ask' { 'press' } 'wait' { 'think' } default { 'happy' } } }
    default  { $null }
  }
}
function Show-Bubble([string]$kind, [string]$arg = '') {
  if ($kind -eq 'quota' -and [bool]$script:Cfg.autoRefresh -and (Get-DataAgeSeconds) -gt 90 -and ((Get-Date) - $script:LastRefreshAt).TotalSeconds -gt 30) { Start-UsageRefresh }
  $script:LastBubbleAt = Get-Date
  $build = switch ($kind) { 'quota' { { Reset-BubbleStyle; Build-Quota $script:PendingArg } } 'notice' { { Build-Notice $script:PendingNotice } } default { { Reset-BubbleStyle; Build-Quote $script:PendingArg } } }
  $script:PendingArg = $arg
  Set-Transient (Get-ModeExpression $kind)
  if ($script:Mode -eq 'hidden') {
    $script:BubbleEpoch++
    & $build; $XBubbleWrap.Visibility = 'Visible'; Fit-BubbleX
    Set-Now $XBubbleContent $OP 1
    Animate $XBubbleWrap $OP 1 160 'out' 0
    Animate $XPopT $SX 1 420 'back' 0.55; Animate $XPopT $SY 1 420 'back' 0.55
    if ($kind -ne 'notice') { Play-Sound 'pop' }
  } else {
    # 已经开着：Q 弹一下，内容淡出 → 换 → 淡入
    $script:BubbleEpoch++
    Animate $XPopT $SX 1.05 90; Animate $XPopT $SY 0.92 90
    Animate $XBubbleContent $OP 0 90
    $script:PendingBuild = $build
    After 95 {
      & $script:PendingBuild; Fit-BubbleX
      Animate $XBubbleContent $OP 1 180
      Animate $XPopT $SX 1 520 'elastic'; Animate $XPopT $SY 1 520 'elastic'
    }
  }
  $script:Mode = $kind
  Restart-HideTimer
}
function Hide-Bubble {
  $HideTimer.Stop()
  if ($script:Mode -eq 'hidden') { return }
  $script:Mode = 'hidden'; $script:BubbleEpoch++
  $my = $script:BubbleEpoch
  Animate $XBubbleWrap $OP 0 170
  Animate $XPopT $SX 0.8 170; Animate $XPopT $SY 0.8 170
  $script:HideEpoch = $my
  After 190 { if ($script:Mode -eq 'hidden' -and $script:BubbleEpoch -eq $script:HideEpoch) { $XBubbleWrap.Visibility = 'Collapsed' } }
  Set-Transient $null
}
# ---------- 提醒：需要批准 / 等你回复 / 做完了（来自 Claude Code 钩子） ----------
$EventDir = Join-Path $AppHome 'events'
New-Item -ItemType Directory -Force $EventDir | Out-Null
function Set-BubbleColors($bg, $line) { $XBubble.Background = $bg; $XBubble.BorderBrush = $line; $XBubbleTail.Fill = $bg; $XBubbleTail.Stroke = $line }
function Build-Notice($n) {
  $XBubbleContent.Children.Clear(); $script:Live = @(); $script:AgeText = $null
  switch ($n.kind) {
    'ask'  { Set-BubbleColors $AskBg $AskLine; $chipBrush = $AskInk; $dotBrush = $AskLine; $chip = '需要你批准' }
    'wait' { Set-BubbleColors $AskBg $AskLine; $chipBrush = $AskInk; $dotBrush = $AskLine; $chip = '在等你回复' }
    default { Set-BubbleColors $DoneBg $DoneLine; $chipBrush = $DoneInk; $dotBrush = $Good; $chip = '做完了' }
  }
  $head = New-Object Windows.Controls.DockPanel; $head.Margin = '0,0,0,6'; $head.LastChildFill = $true
  $dot = New-Object Windows.Shapes.Ellipse; $dot.Width = 8; $dot.Height = 8; $dot.Fill = $dotBrush; $dot.Margin = '0,0,7,0'; $dot.VerticalAlignment = 'Center'
  $t = New-Object Windows.Controls.TextBlock; $t.Text = $chip; $t.FontSize = 12.5; $t.FontWeight = 'SemiBold'; $t.Foreground = $chipBrush; $t.VerticalAlignment = 'Center'
  [Windows.Controls.DockPanel]::SetDock($dot, 'Left'); [Windows.Controls.DockPanel]::SetDock($t, 'Left')
  [void]$head.Children.Add($dot); [void]$head.Children.Add($t)
  $w = New-Object Windows.Controls.TextBlock; $w.FontSize = 12; $w.Foreground = $Dim; $w.TextTrimming = 'CharacterEllipsis'; $w.VerticalAlignment = 'Center'
  if ($n.where) { $w.Text = ' · ' + $n.where }
  [void]$head.Children.Add($w)
  [void]$XBubbleContent.Children.Add($head)
  Add-Text $n.text $Ink 13.5 $false 0
  if ($n.hint) { Add-Text $n.hint $Dim 11.5 $false 6 }
}
function Show-Notice($n) {
  if (-not $n.at) { $n.at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
  $script:PendingNotice = $n
  Show-Bubble 'notice'
  if ($n.kind -eq 'ask' -or $n.kind -eq 'wait') {
    Play-Sound 'ask'; Play-Shake
    $HideTimer.Stop()
    if ([double]$script:Cfg.autoHideSeconds -gt 0) { $HideTimer.Interval = [TimeSpan]::FromSeconds(45); $HideTimer.Start() }
  } else { Play-Sound 'done' }
}
$NoticeRank = @{ ask = 3; wait = 2; done = 1 }
$script:EventRetry = $false
function Convert-Event($ev) {
    $where = [string]$ev.project
    $n = $null
    if ($ev.kind -eq 'stop') {
      if ([bool]$script:Cfg.notifyDone) { $n = @{ kind = 'done'; where = $where; text = (Get-Quote 'done'); hint = '点气泡切回 Claude 看看' } }
    } elseif ([bool]$script:Cfg.notifyPermission) {
      if ($ev.type -eq 'permission') {
        $text = if ($ev.tool) { "想用 $($ev.tool)，要你点一下同意" } else { '有个操作要你批准' }
        $n = @{ kind = 'ask'; where = $where; text = $text; hint = '点气泡切回 Claude，在那里允许或拒绝' }
      } elseif ($ev.type -eq 'idle') {
        $n = @{ kind = 'wait'; where = $where; text = '我说完了，轮到你啦'; hint = '点气泡切回 Claude 继续聊' }
      }
    }
    return $n
}
function Test-NoticeBetter($a, $b) {   # $a 是否比 $b 更该显示：先看重要程度，一样重要就看谁更新
  if (-not $b) { return $true }
  $ra = $NoticeRank[$a.kind]; $rb = $NoticeRank[$b.kind]
  if ($ra -ne $rb) { return ($ra -gt $rb) }
  return ([long]$a.at -ge [long]$b.at)
}
function Read-Events {
  if (-not $win.IsVisible) { return }   # Claude 窗口没显示时先不消费，等能看见了再提（太旧的会被丢掉）
  $script:EventRetry = $false
  $files = @(Get-ChildItem -LiteralPath $EventDir -File -ErrorAction SilentlyContinue | Sort-Object Name)
  if ($files.Count -eq 0) { return }
  $nowS = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $latest = @{}   # 同一个项目只看最新一条：先「要批准」、后「做完了」，说明已经批过了，不该再显示旧的「要批准」
  foreach ($f in $files) {
    $stale = ((Get-Date).ToUniversalTime() - $f.LastWriteTimeUtc).TotalSeconds -gt 150
    if ($f.Extension -ne '.json') { if ($stale) { try { Remove-Item -LiteralPath $f.FullName -Force } catch {} }; continue }   # 写了一半的 .tmp
    if ($stale) { try { Remove-Item -LiteralPath $f.FullName -Force } catch {}; continue }
    $raw = $null
    try { $raw = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) } catch { $script:EventRetry = $true; continue }   # 被占用：留着下一轮再读，不丢
    try { Remove-Item -LiteralPath $f.FullName -Force } catch {}
    $ev = $null
    try { $ev = $raw | ConvertFrom-Json } catch {}
    if (-not $ev) { continue }
    $at = ConvertTo-Epoch $ev.at
    if (-not $at -or ($nowS - $at) -gt 120 -or ($at - $nowS) -gt 300) { continue }
    $n = Convert-Event $ev
    if (-not $n) { continue }
    $n.at = $at
    $key = [string]$n.where
    if (-not $latest.ContainsKey($key) -or $at -ge [long]$latest[$key].at) { $latest[$key] = $n }
  }
  $best = $null
  foreach ($n in $latest.Values) { if (Test-NoticeBetter $n $best) { $best = $n } }   # 不同项目之间「要批准」优先
  if (-not $best) { return }
  $cur = $script:PendingNotice
  if ($script:Mode -eq 'notice' -and $cur) {
    # 正在显示的提醒有没有被同一个项目的新事件取代
    $follow = $latest[[string]$cur.where]
    $superseded = $follow -and [long]$follow.at -ge [long]$cur.at
    if (-not $superseded -and $NoticeRank[$cur.kind] -gt $NoticeRank[$best.kind]) { return }   # 正在显示更重要的提醒，别被别的项目盖掉
  }
  $script:LastTouch = Get-Date; Show-Notice $best
}
$EventTimer = New-Object Windows.Threading.DispatcherTimer
$EventTimer.Interval = [TimeSpan]::FromMilliseconds(800)   # 文件监视可用时改成 2 秒的兜底
$EventTimer.Add_Tick({ Invoke-Safe 'events' { Read-Events } })

function Pick-QuoteGroup {
  $h = (Get-Date).Hour; $min = Get-MinRemaining; $fresh = (Get-DataAgeSeconds) -lt 6 * 3600; $r = Get-Random -Maximum 100
  if ($fresh -and $min -le 5 -and $r -lt 70) { return 'quota_empty' }
  if ($fresh -and $min -le 20 -and $r -lt 60) { return 'quota_low' }
  if ($h -ge 0 -and $h -lt 5 -and $r -lt 60) { return 'late_night' }
  if ($h -ge 6 -and $h -lt 10 -and $r -lt 50) { return 'morning' }
  $dow = (Get-Date).DayOfWeek
  if (($dow -eq 'Saturday' -or $dow -eq 'Sunday') -and $r -lt 30) { return 'weekend' }
  if ((Get-DataAgeSeconds) -lt 900 -and $r -lt 45) { return 'coding' }
  if ((Get-DataAgeSeconds) -gt 3 * 3600 -and $r -lt 35) { return 'idle_long' }
  if ($fresh -and $min -gt 60 -and $r -lt 25) { return 'quota_ok' }
  return 'random'
}
function Update-Tooltip {
  $ws = Get-Windows
  if ($ws.Count -eq 0) { $XCharHost.ToolTip = '额度气泡：还没有数据'; return }
  $XCharHost.ToolTip = (($ws | ForEach-Object { "{0} 剩 {1}%" -f $_.label, [math]::Round($_.remaining) }) -join '  ·  ') + "`n点一下看额度，再点就陪你聊"
}

# ---------- 交互 ----------
# 自己处理拖动（不用 DragMove）：这样每一步都能夹在边界里，碰到 Claude 窗口边缘就像碰到墙
Add-Type -AssemblyName System.Windows.Forms
$script:Drag = $null
function Get-CursorDip { $p = [System.Windows.Forms.Cursor]::Position; $d = Get-Dpi; return @(($p.X / $d), ($p.Y / $d)) }
function Get-DragBounds {
  # 脚底中点能去的范围
  $b = Get-WorkBounds; $cs = Get-CharSize
  return @(($b[0] + $cs[0] / 2), ($b[1] + $cs[1]), ($b[2] - $cs[0] / 2), $b[3])
}
$XCharHost.Add_MouseLeftButtonDown({ param($s, $e)
  Invoke-Safe 'char-down' {
    $script:LastTouch = Get-Date
    Invoke-Safe 'press' { Press-Down; Play-Sound 'press'; Set-Transient 'press' }
    $c = Get-CursorDip; $f = Get-Feet
    $script:Drag = @{ cx = $c[0]; cy = $c[1]; fx = $f[0]; fy = $f[1]; moved = $false; bounds = (Get-DragBounds) }
    [void]$XCharHost.CaptureMouse()
    $e.Handled = $true
  }
})
$XCharHost.Add_MouseMove({ param($s, $e)
  if (-not $script:Drag) { return }
  Invoke-Safe 'char-move' {
    $c = Get-CursorDip; $dg = $script:Drag
    $dx = $c[0] - $dg.cx; $dy = $c[1] - $dg.cy
    if (-not $dg.moved -and [math]::Abs($dx) -lt 3 -and [math]::Abs($dy) -lt 3) { return }
    $dg.moved = $true
    $b = $dg.bounds
    $x = [math]::Max($b[0], [math]::Min($b[2], $dg.fx + $dx))
    $y = [math]::Max($b[1], [math]::Min($b[3], $dg.fy + $dy))
    Set-Feet $x $y
  }
})
# 点角色：气泡没开时先看额度；气泡开着时再点就是说话，4 秒内连点 5 下以上换「连戳」语录
$script:ClickTimes = New-Object System.Collections.Generic.List[datetime]
function On-CharClick {
  $now = Get-Date; $script:ClickTimes.Add($now)
  while ($script:ClickTimes.Count -gt 0 -and ($now - $script:ClickTimes[0]).TotalSeconds -gt 4) { $script:ClickTimes.RemoveAt(0) }
  if ($script:Mode -eq 'hidden') { Show-Bubble 'quota'; return }
  $g = if ($script:ClickTimes.Count -ge 5) { 'poke' } else { 'click' }
  Show-Bubble 'quote' (Get-Quote $g)
}
function End-Drag {
  if (-not $script:Drag) { return }
  $dg = $script:Drag; $script:Drag = $null
  if ($XCharHost.IsMouseCaptured) { $XCharHost.ReleaseMouseCapture() }
  Invoke-Safe 'release' { Press-Up; Play-Sound 'release'; Set-Transient (Get-ModeExpression $script:Mode) }
  if ($dg.moved) { Save-Position }
  else { On-CharClick }
}
$XCharHost.Add_MouseLeftButtonUp({ param($s, $e) Invoke-Safe 'char-up' { End-Drag } })
$XCharHost.Add_LostMouseCapture({ Invoke-Safe 'char-lost' { if ($script:Drag) { $script:Drag.moved = $true; End-Drag } } })
$XCharHost.Add_MouseEnter({ Invoke-Safe 'hover' { Animate $XLift ([Windows.Media.TranslateTransform]::YProperty) -4 200 } })
$XCharHost.Add_MouseLeave({ Invoke-Safe 'hover' { Animate $XLift ([Windows.Media.TranslateTransform]::YProperty) 0 260 } })
$XCharHost.Add_MouseWheel({ param($s, $e)
  if (([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -eq 0) { return }
  Invoke-Safe 'wheel' { $step = if ($e.Delta -gt 0) { 0.05 } else { -0.05 }; Set-Scale ([double]$script:Cfg.scale + $step) }
  $e.Handled = $true
})
$XBubble.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Invoke-Safe 'bubble-press' { Animate $XPopT $SX 1.04 80; Animate $XPopT $SY 0.94 80 } })
$XBubble.Add_MouseLeftButtonUp({
  Invoke-Safe 'bubble-click' {
    $script:LastTouch = Get-Date
    if ($script:Mode -eq 'notice') { Hide-Bubble; $h = [QBNative]::FindClaudeWindow(); if ($h -ne [IntPtr]::Zero) { [QBNative]::Activate($h) } }
    elseif ($script:Mode -eq 'quota') { Show-Bubble 'quote' (Get-Quote 'click') }
    elseif ($script:Mode -eq 'quote') { Hide-Bubble }
  }
})
function Set-Scale([double]$v) {
  $v = [math]::Round([math]::Max(0.4, [math]::Min(2.5, $v)), 2)
  $script:Cfg.scale = $v; $script:CurFile = $null; Update-Canvas; Update-Expression; Save-ConfigSoon
  if ($script:Ui) { Sync-Settings }
}

# ---------- 右键菜单（只放常用的，其余在设置里） ----------
$IconDir = Join-Path $AppHome 'icons'
function New-MenuIcon([string]$name, [string]$glyph) {
  $f = Join-Path $IconDir "$name.png"
  if (Test-Path -LiteralPath $f) {
    $img = New-Object Windows.Controls.Image; $img.Width = 18; $img.Height = 18; $img.Stretch = 'Uniform'
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
    try { $b = New-Object Windows.Media.Imaging.BitmapImage; $b.BeginInit(); $b.CacheOption = 'OnLoad'; $b.DecodePixelWidth = 72; $b.UriSource = New-Object Uri $f; $b.EndInit(); $b.Freeze(); $img.Source = $b; return $img } catch {}
  }
  $t = New-Object Windows.Controls.TextBlock; $t.Text = $glyph; $t.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'; $t.FontSize = 15
  $t.Foreground = $Accent; $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $t.TextAlignment = 'Center'
  return $t
}
function New-MenuItem([string]$icon, [string]$glyph, [string]$header, [scriptblock]$onClick) {
  $m = New-Object Windows.Controls.MenuItem; $m.Header = $header; $m.Icon = New-MenuIcon $icon $glyph
  $m.CommandParameter = $onClick
  $m.Add_Click({ param($s, $e) Invoke-Safe "menu $($s.Header)" $s.CommandParameter })
  $m
}
$menu = New-Object Windows.Controls.ContextMenu
[void]$menu.Items.Add((New-MenuItem 'quota' ([string][char]0xE9D9) '查看额度' { Show-Bubble 'quota' }))
[void]$menu.Items.Add((New-MenuItem 'refresh' ([string][char]0xE72C) '刷新额度' { Start-UsageRefresh -Manual; Show-Bubble 'quota' }))
[void]$menu.Items.Add((New-MenuItem 'quote' ([string][char]0xE8BD) '说句话' { Show-Bubble 'quote' (Get-Quote (Pick-QuoteGroup)) }))
[void]$menu.Items.Add((New-Object Windows.Controls.Separator))
[void]$menu.Items.Add((New-MenuItem 'settings' ([string][char]0xE713) '设置…' { Open-Settings }))
[void]$menu.Items.Add((New-Object Windows.Controls.Separator))
[void]$menu.Items.Add((New-MenuItem 'exit' ([string][char]0xE7E8) '退出' { $win.Close() }))
$XCharHost.ContextMenu = $menu
$XBubble.ContextMenu = $menu


# ---------- 设置窗口 ----------
$script:Ui = $null
$script:Syncing = $false
function Pct($v) { '{0}%' -f [math]::Round([double]$v * 100) }
# 开机自启：只在用户自己拨开关时创建或删除快捷方式
function Set-Autostart([bool]$on) {
  if ($on) {
    $exe = Join-Path $AppHome 'QuotaBubble.exe'
    $sh = New-Object -ComObject WScript.Shell; $s = $sh.CreateShortcut($StartupLnk)
    if (Test-Path $exe) { $s.TargetPath = $exe; $s.Arguments = '' }
    else { $s.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'; $s.Arguments = '"' + (Join-Path $AppHome 'launch-hidden.vbs') + '"' }
    $s.WorkingDirectory = $AppHome; $s.Description = '额度气泡'; $s.IconLocation = (Join-Path $AppHome 'icon.ico'); $s.Save()
    Write-Log 'autostart on'
  } elseif (Test-Path $StartupLnk) { Remove-Item $StartupLnk -Force; Write-Log 'autostart off' }
}
function Sync-Settings {
  if (-not $script:Ui) { return }
  $u = $script:Ui; $c = $script:Cfg
  $script:Syncing = $true
  try {
    $u.ScaleSl.Value = [double]$c.scale; $u.ScaleVal.Text = Pct $c.scale
    foreach ($p in $u.P1, $u.P2, $u.P3, $u.P4) { $p.IsChecked = ([math]::Abs([double]$p.Tag - [double]$c.scale) -lt 0.01) }
    $u.BubbleSl.Value = [double]$c.bubbleScale; $u.BubbleVal.Text = Pct $c.bubbleScale
    $u.OpacitySl.Value = [double]$c.opacity; $u.OpacityVal.Text = Pct $c.opacity
    $u.BreathCk.IsChecked = [bool]$c.breathing
    $u.SoundCk.IsChecked = [bool]$c.soundEnabled
    $u.VolSl.Value = [double]$c.volume; $u.VolVal.Text = Pct $c.volume
    $u.HideSl.Value = [double]$c.autoHideSeconds; $u.HideVal.Text = $(if ([double]$c.autoHideSeconds -le 0) { '不收起' } else { "$($c.autoHideSeconds) 秒" })
    $on = [bool]$c.autoQuote; $mins = [int]$c.autoQuoteMinutes
    $u.F0.IsChecked = -not $on
    foreach ($f in $u.F1, $u.F2, $u.F3) { $f.IsChecked = $on -and ([int]$f.Tag -eq $mins) }
    $u.AutoSl.Opacity = $(if ($on) { 1 } else { 0.55 }); $u.QuietCk.IsEnabled = $on
    $u.AutoSl.Value = $mins; $u.AutoVal.Text = $(if ($on) { "每 $mins 分钟" } else { '不主动说话' })
    $u.QuietCk.IsChecked = [bool]$c.quietNight
    $u.AskCk.IsChecked = [bool]$c.notifyPermission; $u.DoneCk.IsChecked = [bool]$c.notifyDone
    $u.RefreshCk.IsChecked = [bool]$c.autoRefresh; $u.RefreshSl.Value = [double]$c.refreshMinutes; $u.RefreshSl.IsEnabled = [bool]$c.autoRefresh
    $u.RefreshVal.Text = $(if ([bool]$c.autoRefresh) { "每 $($c.refreshMinutes) 分钟" } else { '关闭' })
    $u.VolSl.IsEnabled = [bool]$c.soundEnabled
    $u.WarnSl.Value = [double]$c.lowWarnPercent; $u.WarnVal.Text = $(if ([double]$c.lowWarnPercent -le 0) { '关闭' } else { "低于 $($c.lowWarnPercent)%" })
    $u.PlaceDesk.IsChecked = ($c.placement -ne 'claude'); $u.PlaceClaude.IsChecked = ($c.placement -eq 'claude')
    $u.TopCk.IsChecked = [bool]$c.topmost; $u.TopCk.IsEnabled = ($c.placement -ne 'claude')
    $u.StartCk.IsChecked = (Test-Path $StartupLnk)
    $u.PlaceHint.Text = switch ($script:HostState) {
      'attached' { '已吸附到 Claude 窗口：随窗口移动和最小化，拖到窗口边缘会停住，拖动角色可调整相对位置' }
      'away'     { 'Claude 窗口现在没显示（最小化或关到托盘），她先藏起来，窗口回来她就回来' }
      'missing'  { '没找到 Claude 桌面版窗口，打开它之后会自动吸附过去' }
      default    { '可以放在桌面任何位置，直接拖动角色即可' }
    }
  } finally { $script:Syncing = $false }
}
function New-Thumb([string]$path, [double]$size) {
  $img = New-Object Windows.Controls.Image; $img.Width = $size; $img.Height = $size; $img.Stretch = 'Uniform'
  if ($path) { try { $img.Source = Get-Bitmap $path } catch {} }
  $img
}
function Fill-Characters {
  $u = $script:Ui; $u.CharList.Children.Clear()
  foreach ($ch in (Get-Characters)) {
    $rb = New-Object Windows.Controls.RadioButton; $rb.Style = $app.Resources['Card']; $rb.GroupName = 'char'; $rb.Tag = $ch.name
    $sp = New-Object Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Thumb (Find-StateFile $ch.dir 'idle') 72))
    $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $ch.name; $tb.FontSize = 11.5; $tb.TextTrimming = 'CharacterEllipsis'; $tb.HorizontalAlignment = 'Center'; $tb.Margin = '0,4,0,0'; $tb.Foreground = $Ink
    [void]$sp.Children.Add($tb); $rb.Content = $sp
    $rb.IsChecked = ($ch.name -eq [string]$script:Cfg.character)
    $rb.Add_Checked({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'pick-char' { $script:Cfg.character = [string]$s.Tag; Save-Config; Select-Character; Update-Canvas; Update-Expression; Fill-Expressions } })
    [void]$u.CharList.Children.Add($rb)
  }
  if ($u.CharList.Children.Count -eq 0) {
    $tb = New-Object Windows.Controls.TextBlock; $tb.Text = '还没有角色，选一张图片新建吧（推荐透明底 PNG）'; $tb.Style = $app.Resources['Hint']; $tb.Margin = '0,0,0,8'
    [void]$u.CharList.Children.Add($tb)
  }
}
function Fill-Expressions {
  $u = $script:Ui; $u.ExprList.Children.Clear()
  $u.ExprTitle.Text = if ($script:CharDir) { "「$($script:Cfg.character)」的表情" } else { '表情' }
  if (-not $script:CharDir) { return }
  foreach ($s in $States) {
    $row = New-Object Windows.Controls.DockPanel; $row.Margin = '0,0,0,8'
    $btn = New-Object Windows.Controls.Button; $btn.Style = $app.Resources['Ghost']; $btn.Content = '换图…'; $btn.Tag = $s; $btn.Margin = '0'; $btn.VerticalAlignment = 'Center'
    [Windows.Controls.DockPanel]::SetDock($btn, 'Right')
    $btn.Add_Click({ param($sd, $e) Invoke-Safe 'replace-expr' {
      $f = Pick-File "选择「$($StateNames[[string]$sd.Tag])」的图" '图片 (*.png;*.gif;*.jpg;*.jpeg)|*.png;*.gif;*.jpg;*.jpeg'
      if (-not $f) { return }
      foreach ($x in $ImgExts) { $old = Join-Path $script:CharDir ([string]$sd.Tag + $x); if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force } }
      Copy-Item -LiteralPath $f (Join-Path $script:CharDir ([string]$sd.Tag + [IO.Path]::GetExtension($f).ToLower())) -Force
      Select-Character; Update-Canvas; Update-Expression; Fill-Expressions; Fill-Characters
    } })
    [void]$row.Children.Add($btn)
    $own = Find-StateFile $script:CharDir $s
    $th = New-Thumb (Resolve-StateFile $s) 34; $th.Margin = '0,0,10,0'; if (-not $own) { $th.Opacity = 0.35 }
    [void]$row.Children.Add($th)
    $sp = New-Object Windows.Controls.StackPanel; $sp.VerticalAlignment = 'Center'
    $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = $StateNames[$s]; $t1.Style = $app.Resources['Label']
    [void]$sp.Children.Add($t1)
    if (-not $own) { $t2 = New-Object Windows.Controls.TextBlock; $t2.Text = '未单独设置，暂用「平时」'; $t2.Style = $app.Resources['Hint']; [void]$sp.Children.Add($t2) }
    [void]$row.Children.Add($sp)
    [void]$u.ExprList.Children.Add($row)
  }
}
function Fill-Sounds {
  $u = $script:Ui; $u.SetList.Children.Clear()
  foreach ($set in (Get-SoundSets)) {
    $rb = New-Object Windows.Controls.RadioButton; $rb.Style = $app.Resources['Seg']; $rb.GroupName = 'sound'; $rb.Content = $set.label; $rb.Tag = $set.id
    $rb.IsChecked = ($set.id -eq [string]$script:Cfg.soundSet)
    $rb.Add_Checked({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'sound-set' { $script:Cfg.soundSet = [string]$s.Tag; Save-Config; Load-Sounds; Play-Sound 'pop' -Force } })
    [void]$u.SetList.Children.Add($rb)
  }
}
$GroupHints = @{ click = '点气泡时说的话'; random = '平时随口闲聊'; coding = '刚用过 Claude Code、看你在写代码时'; quota_ok = '额度还多时'; quota_low = '额度低于 20% 时'; quota_empty = '额度快见底时'; reset = '5 小时额度刚重置时'; morning = '早上 6—10 点'; late_night = '凌晨 0—5 点'; weekend = '周末'; idle_long = '好几个小时没用 Claude Code 时'; done = 'Claude Code 回复结束、弹「做完了」气泡时'; poke = '4 秒内连点角色 5 下以上时' }
$script:QuoteGroup = 'random'
function Fill-Groups {
  $u = $script:Ui; $u.GroupList.Children.Clear()
  $book = Get-QuoteBook; $total = 0
  foreach ($k in $QuoteGroups.Keys) {
    $n = if ($book.Contains($k)) { $book[$k].Count } else { 0 }; $total += $n
    $rb = New-Object Windows.Controls.RadioButton; $rb.Style = $app.Resources['Seg']; $rb.GroupName = 'qgroup'; $rb.Tag = $k
    $rb.Content = "$($QuoteGroups[$k]) $n"; $rb.Margin = '0,0,4,4'
    $rb.IsChecked = ($k -eq $script:QuoteGroup)
    $rb.Add_Checked({ param($s, $e) Invoke-Safe 'pick-group' { $script:QuoteGroup = [string]$s.Tag; Load-GroupText } })
    [void]$u.GroupList.Children.Add($rb)
  }
  $u.QuoteCount.Text = "共 $total 句"
  Load-GroupText
}
function Load-GroupText {
  $u = $script:Ui; $g = $script:QuoteGroup; $book = Get-QuoteBook
  $u.GroupHint.Text = "「$($QuoteGroups[$g])」：$($GroupHints[$g])。一行一句，结尾不用加句号"
  $u.QuoteBox.Text = if ($book.Contains($g)) { ($book[$g] -join "`r`n") } else { '' }
}
function Open-Settings {
  if ($script:Ui) { $script:Ui.Win.Activate(); return }
  $sw = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $AppHome 'settings.xaml')))
  $u = @{ Win = $sw }
  foreach ($n in 'TitleBar', 'CloseBtn', 'Nav', 'PageLook', 'PageChar', 'PageSound', 'PageBubble', 'PagePlace', 'ScaleSl', 'ScaleVal', 'P1', 'P2', 'P3', 'P4', 'BubbleSl', 'BubbleVal', 'OpacitySl', 'OpacityVal', 'BreathCk',
                 'CharList', 'NewCharBtn', 'OpenCharBtn', 'ExprTitle', 'ExprList', 'SoundCk', 'VolSl', 'VolVal', 'SetList', 'TryList', 'ImportList', 'OpenSoundBtn',
                 'HideSl', 'HideVal', 'AutoSl', 'AutoVal', 'WarnSl', 'WarnVal', 'EditQuoteBtn', 'TestQuoteBtn', 'PlaceDesk', 'PlaceClaude', 'PlaceHint', 'TopCk', 'ResetPosBtn', 'StartCk',
                 'PageQuote', 'F0', 'F1', 'F2', 'F3', 'QuietCk', 'QuoteCount', 'GroupList', 'GroupHint', 'QuoteBox', 'SaveQuoteBtn', 'TitleIcon', 'Scroller', 'RefreshCk', 'RefreshSl', 'RefreshVal', 'RefreshNowBtn', 'AskCk', 'DoneCk', 'TestAskBtn', 'TestDoneBtn') {
    $u[$n] = $sw.FindName($n)
  }
  $script:Ui = $u
  try { $sw.Icon = $win.Icon } catch {}
  $u.TitleBar.Add_MouseLeftButtonDown({ try { $script:Ui.Win.DragMove() } catch {} })
  $u.CloseBtn.Add_Click({ $script:Ui.Win.Close() })
  $sw.Add_Closed({ $script:Ui = $null; Save-Config })
  $u.Nav.Add_SelectionChanged({ param($s, $e)
    $sel = [string]$s.SelectedItem.Tag
    foreach ($p in 'PageLook', 'PageChar', 'PageQuote', 'PageSound', 'PageBubble', 'PagePlace') { $script:Ui[$p].Visibility = $(if ($p -eq $sel) { 'Visible' } else { 'Collapsed' }) }
    $script:Ui.Scroller.ScrollToTop()
  })
  # 外观
  $u.ScaleSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'scale' { Set-Scale $s.Value } })
  foreach ($p in $u.P1, $u.P2, $u.P3, $u.P4) { $p.Add_Checked({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'preset' { Set-Scale ([double]$s.Tag) } }) }
  $u.BubbleSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'bubble-scale' {
    $v = [math]::Round($s.Value, 2); $script:Cfg.bubbleScale = $v; $XBubbleSize.ScaleX = $v; $XBubbleSize.ScaleY = $v; Update-Canvas; Save-ConfigSoon; $script:Ui.BubbleVal.Text = Pct $v
    if ($script:Mode -eq 'hidden') { Show-Bubble 'quote' '气泡现在这么大' } } })
  $u.OpacitySl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'opacity' { $v = [math]::Round($s.Value, 2); $script:Cfg.opacity = $v; Set-Now $win $OP $v; Save-ConfigSoon; $script:Ui.OpacityVal.Text = Pct $v } })
  $u.BreathCk.Add_Click({ param($s, $e) Invoke-Safe 'breath' { $script:Cfg.breathing = [bool]$s.IsChecked; Save-Config; Start-Breathing } })
  # 角色
  $u.NewCharBtn.Add_Click({ Invoke-Safe 'new-char' {
    $f = Pick-File '选一张图作为新角色的「平时」表情（透明背景 PNG 最好）' '图片 (*.png;*.gif;*.jpg;*.jpeg)|*.png;*.gif;*.jpg;*.jpeg'
    if (-not $f) { return }
    $name = [IO.Path]::GetFileNameWithoutExtension($f); $name = ($name -replace '[\\/:*?"<>|]', '_'); if ($name.Length -gt 16) { $name = $name.Substring(0, 16) }
    $d = Join-Path $CharRoot $name; $i = 2; while (Test-Path -LiteralPath $d) { $d = Join-Path $CharRoot "$name-$i"; $i++ }
    New-Item -ItemType Directory -Force $d | Out-Null
    Copy-Item -LiteralPath $f (Join-Path $d ('idle' + [IO.Path]::GetExtension($f).ToLower())) -Force
    $script:Cfg.character = (Split-Path $d -Leaf); Save-Config; Select-Character; Update-Canvas; Update-Expression; Fill-Characters; Fill-Expressions
  } })
  $u.OpenCharBtn.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$(if ($script:CharDir) { $script:CharDir } else { $CharRoot })`"" })
  # 声音
  $u.SoundCk.Add_Click({ param($s, $e) Invoke-Safe 'sound' { $script:Cfg.soundEnabled = [bool]$s.IsChecked; Save-Config; Sync-Settings } })
  $u.VolSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'vol' { $v = [math]::Round($s.Value, 2); $script:Cfg.volume = $v; foreach ($p in $script:Players.Values) { $p.Volume = $v }; $script:Ui.VolVal.Text = Pct $v; Save-ConfigSoon } })
  $u.VolSl.Add_PreviewMouseLeftButtonUp({ Play-Sound 'press' -Force })
  foreach ($slot in $SoundSlots) {
    $b = New-Object Windows.Controls.Button; $b.Style = $app.Resources['Ghost']; $b.Content = '▶ ' + $SlotNames[$slot]; $b.Tag = $slot
    $b.Add_Click({ param($s, $e) Play-Sound ([string]$s.Tag) -Force }); [void]$u.TryList.Children.Add($b)
    $b2 = New-Object Windows.Controls.Button; $b2.Style = $app.Resources['Ghost']; $b2.Content = $SlotNames[$slot] + '…'; $b2.Tag = $slot
    $b2.Add_Click({ param($s, $e) Invoke-Safe 'import' { Import-Sound ([string]$s.Tag); Fill-Sounds } }); [void]$u.ImportList.Children.Add($b2)
  }
  $u.OpenSoundBtn.Add_Click({ New-Item -ItemType Directory -Force $MySoundDir | Out-Null; Start-Process explorer.exe -ArgumentList "`"$MySoundDir`"" })
  # 气泡与语录
  $u.HideSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'hide' { $script:Cfg.autoHideSeconds = [int]$s.Value; Save-ConfigSoon; Sync-Settings } })
  foreach ($f in $u.F0, $u.F1, $u.F2, $u.F3) { $f.Add_Checked({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'freq' {
    $m = [int]$s.Tag; if ($m -le 0) { $script:Cfg.autoQuote = $false } else { $script:Cfg.autoQuote = $true; $script:Cfg.autoQuoteMinutes = $m; $script:LastBubbleAt = Get-Date }
    Save-Config; Sync-Settings } }) }
  $u.AutoSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'autos' { $script:Cfg.autoQuote = $true; $script:Cfg.autoQuoteMinutes = [int]$s.Value; Save-ConfigSoon; Sync-Settings } })
  $u.RefreshCk.Add_Click({ param($s, $e) Invoke-Safe 'autoref' { $script:Cfg.autoRefresh = [bool]$s.IsChecked; Save-Config; Sync-Settings } })
  $u.RefreshSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'refmin' { $script:Cfg.refreshMinutes = [int]$s.Value; Save-ConfigSoon; Sync-Settings } })
  $u.RefreshNowBtn.Add_Click({ Invoke-Safe 'refnow' { Start-UsageRefresh -Manual; Show-Bubble 'quota' } })
  $u.AskCk.Add_Click({ param($s, $e) Invoke-Safe 'ask' { $script:Cfg.notifyPermission = [bool]$s.IsChecked; Save-Config } })
  $u.DoneCk.Add_Click({ param($s, $e) Invoke-Safe 'done' { $script:Cfg.notifyDone = [bool]$s.IsChecked; Save-Config } })
  $u.TestAskBtn.Add_Click({ Invoke-Safe 'test-ask' { Show-Notice @{ kind = 'ask'; where = '示例项目'; text = '想用 Bash，要你点一下同意'; hint = '点气泡切回 Claude，在那里允许或拒绝' } } })
  $u.TestDoneBtn.Add_Click({ Invoke-Safe 'test-done' { Show-Notice @{ kind = 'done'; where = '示例项目'; text = (Get-Quote 'done'); hint = '点气泡切回 Claude 看看' } } })
  $u.QuietCk.Add_Click({ param($s, $e) Invoke-Safe 'quiet' { $script:Cfg.quietNight = [bool]$s.IsChecked; Save-Config } })
  $u.SaveQuoteBtn.Add_Click({ Invoke-Safe 'save-quotes' {
    $g = $script:QuoteGroup; if (-not $g) { return }
    $book = Get-QuoteBook
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($script:Ui.QuoteBox.Text -split "`r?`n")) { $t = $l.Trim(); if ($t -and -not $t.StartsWith('#')) { $list.Add($t) } }
    $book[$g] = $list; Save-QuoteBook $book; Fill-Groups
    $script:Ui.SaveQuoteBtn.Content = '已保存 ✓'
    After 1500 { if ($script:Ui) { $script:Ui.SaveQuoteBtn.Content = '保存这一组' } }
  } })
  $u.WarnSl.Add_ValueChanged({ param($s, $e) if ($script:Syncing) { return }; Invoke-Safe 'warn' { $script:Cfg.lowWarnPercent = [int]$s.Value; Save-ConfigSoon; Sync-Settings } })
  $u.EditQuoteBtn.Add_Click({ Start-Process notepad.exe -ArgumentList "`"$QuotesPath`"" })
  $u.TestQuoteBtn.Add_Click({ Invoke-Safe 'test-quote' { Show-Bubble 'quote' (Get-Quote $script:QuoteGroup) } })
  # 位置
  $u.PlaceDesk.Add_Checked({ if ($script:Syncing) { return }; Invoke-Safe 'place' { $script:Cfg.placement = 'desktop'; Save-Config; Apply-Placement; Sync-Settings } })
  $u.PlaceClaude.Add_Checked({ if ($script:Syncing) { return }; Invoke-Safe 'place' { $script:Cfg.placement = 'claude'; Save-Config; Apply-Placement; Sync-Settings } })
  $u.StartCk.Add_Click({ param($s, $e) Invoke-Safe 'autostart' { Set-Autostart ([bool]$s.IsChecked); Sync-Settings } })
  $u.TopCk.Add_Click({ param($s, $e) Invoke-Safe 'top' { $script:Cfg.topmost = [bool]$s.IsChecked; Save-Config; if ($script:Cfg.placement -ne 'claude') { $win.Topmost = [bool]$script:Cfg.topmost } } })
  $u.ResetPosBtn.Add_Click({ Invoke-Safe 'reset-pos' {
    if ($script:Cfg.placement -eq 'claude') { $script:Follower.OffX = 150; $script:Follower.OffY = 120; $script:Follower.Sync(); $script:Cfg.hostOffX = 150; $script:Cfg.hostOffY = 120; Save-Config }
    else { Restore-DesktopPosition -Reset; Save-Position }
  } })
  try {
    $ai = Join-Path $IconDir 'app-icon.png'; $src = if (Test-Path -LiteralPath $ai) { $ai } else { Join-Path $AppHome 'icon.ico' }
    $u.TitleIcon.Source = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $src))
  } catch {}
  Fill-Characters; Fill-Expressions; Fill-Sounds; Fill-Groups; Sync-Settings
  $sw.Show(); $sw.Activate()
}

# ---------- 定时：读数据、自动冒泡、找 Claude 窗口 ----------
$Poll = New-Object Windows.Threading.DispatcherTimer
$Poll.Interval = [TimeSpan]::FromSeconds(3)   # 兜底：文件监视漏了事件也能在 3 秒内跟上
$Poll.Add_Tick({ Invoke-Safe 'poll' { if (Read-State) { On-NewState } } })
# 文件一变就知道：额度数据和提醒都在几百毫秒内显示，不用等 3 秒 / 0.8 秒的轮询
# （监视器只在后台线程里数「变了几次」，真正读文件仍在界面线程上，不会有并发问题）
$script:StateWatch = $null; $script:EventWatch = $null
$script:SeenStateVer = 0; $script:SeenEventVer = 0
function Start-Watchers {
  try { $script:StateWatch = New-Object QBWatch $AppHome, 'state.json'; if (-not $script:StateWatch.Ok) { $script:StateWatch.Dispose(); $script:StateWatch = $null } } catch { $script:StateWatch = $null; Write-Log "state watcher unavailable: $($_.Exception.Message)" }
  try { $script:EventWatch = New-Object QBWatch $EventDir, '*'; if (-not $script:EventWatch.Ok) { $script:EventWatch.Dispose(); $script:EventWatch = $null } } catch { $script:EventWatch = $null; Write-Log "event watcher unavailable: $($_.Exception.Message)" }
  if ($script:EventWatch) { $EventTimer.Interval = [TimeSpan]::FromSeconds(2) }
}
function Stop-Watchers { foreach ($w in @($script:StateWatch, $script:EventWatch)) { if ($w) { try { $w.Dispose() } catch {} } }; $script:StateWatch = $null; $script:EventWatch = $null }
$FastTimer = New-Object Windows.Threading.DispatcherTimer
$FastTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$FastTimer.Add_Tick({
  Invoke-Safe 'fast-state' {
    $v = if ($script:StateWatch) { $script:StateWatch.Version } else { $script:SeenStateVer }
    if ($v -ne $script:SeenStateVer -or $script:StateRetry -gt 0) { $script:SeenStateVer = $v; if (Read-State) { On-NewState } }
  }
  Invoke-Safe 'fast-events' {
    $v = if ($script:EventWatch) { $script:EventWatch.Version } else { $script:SeenEventVer }
    if ($v -ne $script:SeenEventVer -or $script:EventRetry) { $script:SeenEventVer = $v; Read-Events }
  }
})
$script:LastSig = $null
# 低额度提醒用「回差」：降到阈值以下提醒一次，之后要回到阈值 +5% 以上（比如重置）才会再提醒。
# 以前按「窗口 + 重置时间」去重，mod 和 /usage 给的重置时间差几秒就会重复提醒；没有重置时间时又永远不再提醒。
function Get-WarnedSet {
  $set = @{}
  foreach ($p in ([string]$script:Cfg.warnedKey -split ',')) { $k = ($p -split ':')[0].Trim(); if ($k) { $set[$k] = $true } }   # 兼容旧格式 five_hour:1764...
  return $set
}
function Get-StateSignature($ws) { return ((@($ws) | ForEach-Object { '{0}={1:0.#}@{2}' -f $_.key, $_.remaining, $_.reset }) -join ';') }
# 额度气泡开着时原地换数字：不重新弹、不重置自动收起的计时、进度条不从 0 重长
function Update-QuotaInPlace {
  if ($script:Mode -ne 'quota') { return }
  $script:NoGrow = $true
  try { Build-Quota $script:PendingArg; Fit-BubbleX } finally { $script:NoGrow = $false }
}
function On-NewState {
  Update-Tooltip
  $ws = @(Get-Windows)
  $sig = Get-StateSignature $ws
  if ($sig -eq $script:LastSig) {   # 只是更新了时间（mod 每次请求都会写一遍），数字没变：刷新「几分钟前」就够了
    if ($script:Mode -eq 'quota') { Update-LiveTexts }
    return
  }
  $script:LastSig = $sig
  $five = $ws | Where-Object { $_.key -eq 'five_hour' } | Select-Object -First 1
  $justReset = $false
  if ($five) { $used = 100 - $five.remaining; if ($null -ne $script:PrevFiveUsed -and $script:PrevFiveUsed -ge 30 -and $used -lt 10) { $justReset = $true }; $script:PrevFiveUsed = $used }
  Update-QuotaInPlace
  $warn = [double]$script:Cfg.lowWarnPercent
  $set = Get-WarnedSet; $before = (@($set.Keys) | Sort-Object) -join ','
  $warned = $false
  $fresh = (Get-DataAgeSeconds) -lt 3600   # 很旧的数据不拿来吓人
  $busy = $script:Mode -eq 'notice' -and $script:PendingNotice -and @('ask', 'wait') -contains $script:PendingNotice.kind   # 正在等你批准时，不拿额度提醒盖掉它
  foreach ($w in $ws) {
    if ($warn -gt 0 -and $w.remaining -le $warn) {
      if (-not $set.ContainsKey($w.key) -and -not $warned -and $fresh -and -not $busy) {
        $set[$w.key] = $true; $warned = $true
        Show-Bubble 'quota' ("{0}额度只剩 {1}% 了" -f $w.label, [math]::Round($w.remaining))
        Play-Shake; Play-Sound 'warn'
      }
    } elseif ($w.remaining -gt [math]::Min(100.0, $warn + 5)) { [void]$set.Remove($w.key) }
  }
  $after = (@($set.Keys) | Sort-Object) -join ','
  if ($after -ne $before) { $script:Cfg.warnedKey = $after; Save-ConfigSoon }
  if (-not $warned -and $justReset -and $script:Mode -eq 'hidden') { Show-Bubble 'quote' (Get-Quote 'reset') }
  if (-not $script:Transient) { Update-Expression }
}
$Slow = New-Object Windows.Threading.DispatcherTimer
$Slow.Interval = [TimeSpan]::FromSeconds(20)
$Slow.Add_Tick({ Invoke-Safe 'slow' {
  if ($script:Cfg.placement -eq 'claude' -and -not $script:Follower.Alive) { Apply-Placement }
  if ($script:Cfg.placement -eq 'claude' -and $script:HostState -eq 'missing') { Apply-Placement }
  if ($script:Ui) { Sync-Settings }
  if (-not $script:Transient) { Update-Expression }
  # 数据本来就够新（刚用过 Claude Code，mod 已经写过）就不再起一个 Claude Code 进程去问
  $mins = [double]$script:Cfg.refreshMinutes
  if ([bool]$script:Cfg.autoRefresh -and ((Get-Date) - $script:LastRefreshAt).TotalMinutes -ge $mins -and (Get-DataAgeSeconds) -ge ($mins * 60 - 15)) { Start-UsageRefresh }
  $quiet = [bool]$script:Cfg.quietNight -and ((Get-Date).Hour -ge 1) -and ((Get-Date).Hour -lt 6)
  if ([bool]$script:Cfg.autoQuote -and -not $quiet -and $script:Mode -eq 'hidden' -and $win.IsVisible) {
    if (((Get-Date) - $script:LastBubbleAt).TotalMinutes -ge [double]$script:Cfg.autoQuoteMinutes) { Show-Bubble 'quote' (Get-Quote (Pick-QuoteGroup)) }
  }
} })

$win.Add_SourceInitialized({ Invoke-Safe 'source-init' {
  $h = (New-Object Windows.Interop.WindowInteropHelper $win).Handle
  [QBNative]::MakeToolWindow($h)
  $script:Follower = New-Object QBFollower $h
} })
$win.Add_Loaded({
  try { Animate $win $OP ([double]$script:Cfg.opacity) 450 'out' 0 } catch { $win.Opacity = 1 }
  Invoke-Safe 'loaded' {
    Migrate-Character; Select-Character
    $XBubbleSize.ScaleX = [double]$script:Cfg.bubbleScale; $XBubbleSize.ScaleY = [double]$script:Cfg.bubbleScale
    Update-Canvas; Update-Expression
    Load-Sounds; [void](Read-State); Update-Tooltip; $script:LastSig = Get-StateSignature (Get-Windows)
    $five = Get-Windows | Where-Object { $_.key -eq 'five_hour' } | Select-Object -First 1; if ($five) { $script:PrevFiveUsed = 100 - $five.remaining }
    Restore-DesktopPosition; Apply-Placement
    Sync-NotifyFlags; Start-Breathing; Start-Watchers; $Poll.Start(); $FastTimer.Start(); $Slow.Start(); $HostTimer.Start(); $LiveTimer.Start(); $EventTimer.Start()
    if ([bool]$script:Cfg.autoRefresh -and (Get-DataAgeSeconds) -gt 60) { Start-UsageRefresh }
    Write-Log "widget started (v0.4.5, watch: state=$([bool]$script:StateWatch) events=$([bool]$script:EventWatch))"
  }
})
$win.Add_Closed({ try { Save-Position } catch {}; foreach ($t in @($Poll, $FastTimer, $Slow, $HostTimer, $LiveTimer, $EventTimer, $RefreshTimer, $HideTimer, $SaveTimer)) { try { $t.Stop() } catch {} }; Stop-Watchers; Stop-Refresh $script:Refresh; $script:Refresh = $null; Close-Sounds; if ($script:Follower) { $script:Follower.Dispose() }; if ($script:Ui) { $script:Ui.Win.Close() }; try { $script:Mutex.ReleaseMutex() } catch {}; Write-Log 'widget closed' })

$ErrorActionPreference = 'Continue'
try {
  $app.Add_DispatcherUnhandledException({ param($s, $e) Write-Log "unhandled: $($e.Exception.Message)"; $e.Handled = $true })
  [void]$app.Run($win)
} catch {
  Write-Log "fatal: $_"
  throw
}
