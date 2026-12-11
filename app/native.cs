// 额度气泡 quota-bubble —— 原生辅助：隐藏于 Alt+Tab、查找 Claude 桌面窗口、跟随宿主窗口移动。作者：Claude。MIT License。
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.IO;
using System.Text;
using System.Threading;

public static class QBNative {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(POINT pt, uint flags);

  // 这个点（物理像素）是否落在某块真实的显示器上；拔掉副屏后旧坐标可能落在「空地」里
  public static bool IsOnScreen(int x, int y) {
    POINT p; p.X = x; p.Y = y;
    return MonitorFromPoint(p, 0) != IntPtr.Zero;   // MONITOR_DEFAULTTONULL
  }

  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
  // 把某个窗口叫到前面（最小化的先还原）
  public static void Activate(IntPtr h) {
    if (h == IntPtr.Zero || !IsWindow(h)) return;
    if (IsIconic(h)) ShowWindow(h, 9);
    SetForegroundWindow(h);
  }

  // 不在任务栏、不进 Alt+Tab
  public static void MakeToolWindow(IntPtr h) {
    int ex = GetWindowLong(h, -20);
    ex |= 0x00000080;          // WS_EX_TOOLWINDOW
    ex &= ~0x00040000;         // WS_EX_APPWINDOW
    SetWindowLong(h, -20, ex);
  }

  // Claude 桌面版（Electron）主窗口：进程名 claude，类名 Chrome_WidgetWin_1，可见、无所有者、有标题，取面积最大的那个
  public static IntPtr FindClaudeWindow() {
    var pids = new HashSet<uint>();
    foreach (var p in Process.GetProcesses()) {
      try { if (string.Equals(p.ProcessName, "claude", StringComparison.OrdinalIgnoreCase)) pids.Add((uint)p.Id); } catch { }
      finally { p.Dispose(); }
    }
    if (pids.Count == 0) return IntPtr.Zero;
    IntPtr best = IntPtr.Zero; long bestArea = 0;
    EnumWindows(delegate (IntPtr h, IntPtr l) {
      if (!IsWindowVisible(h)) return true;
      uint pid; GetWindowThreadProcessId(h, out pid);
      if (!pids.Contains(pid)) return true;
      if (GetWindow(h, 4) != IntPtr.Zero) return true;             // GW_OWNER：有所有者的是弹窗
      var cls = new StringBuilder(256); GetClassName(h, cls, 256);
      if (cls.ToString() != "Chrome_WidgetWin_1") return true;
      var title = new StringBuilder(256); GetWindowText(h, title, 256);
      if (title.Length == 0) return true;
      RECT r; if (!GetWindowRect(h, out r)) return true;
      long area = (long)(r.Right - r.Left) * (r.Bottom - r.Top);
      if (area > bestArea) { bestArea = area; best = h; }
      return true;
    }, IntPtr.Zero);
    return best;
  }
}

// 跟随：宿主窗口一动，就在原生回调里直接挪挂件（不经过 PowerShell，避免拖尾）
public sealed class QBFollower : IDisposable {
  delegate void WinEventProc(IntPtr hook, uint ev, IntPtr hwnd, int idObject, int idChild, uint thread, uint time);
  [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc cb, uint pid, uint tid, uint flags);
  [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr h);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);

  readonly WinEventProc callback;
  IntPtr hook;
  public IntPtr Widget;
  public IntPtr Host { get; private set; }
  // 角色脚底中点相对宿主右下角的偏移（物理像素）：OffX = 宿主右边 - 脚底 x，OffY = 宿主下边 - 脚底 y
  public int OffX = 140, OffY = 110;
  public int CharW = 140, CharH = 140;   // 角色在屏幕上的像素尺寸，用来夹在宿主窗口里

  public QBFollower(IntPtr widget) { Widget = widget; callback = OnEvent; }

  public bool Attach(IntPtr host) {
    if (host == Host && hook != IntPtr.Zero) return true;
    Unhook(); Host = host;
    if (host == IntPtr.Zero || !QBNative.IsWindow(host)) { Host = IntPtr.Zero; return false; }
    uint pid; QBNative.GetWindowThreadProcessId(host, out pid);
    hook = SetWinEventHook(0x800B, 0x800B, IntPtr.Zero, callback, pid, 0, 0);   // EVENT_OBJECT_LOCATIONCHANGE
    if (hook == IntPtr.Zero) { Host = IntPtr.Zero; return false; }   // 挂不上监听就当没吸附，让上层过一会儿重试
    Sync();
    return true;
  }
  public void Detach() { Unhook(); Host = IntPtr.Zero; }
  void Unhook() { if (hook != IntPtr.Zero) { UnhookWinEvent(hook); hook = IntPtr.Zero; } }
  public bool Alive { get { return Host != IntPtr.Zero && hook != IntPtr.Zero && QBNative.IsWindow(Host); } }
  // 宿主窗口此刻是否真的显示在桌面上：被隐藏（关到托盘）或最小化都算不显示
  public bool HostShown { get { return Alive && QBNative.IsWindowVisible(Host) && !QBNative.IsIconic(Host); } }

  // 用户拖完之后，记下新的相对位置
  public void Capture() {
    QBNative.RECT h, w;
    if (!QBNative.GetWindowRect(Host, out h) || !QBNative.GetWindowRect(Widget, out w)) return;
    OffX = h.Right - (w.Left + w.Right) / 2;
    OffY = h.Bottom - w.Bottom;
    Clamp(h);
    Sync();
  }
  void Clamp(QBNative.RECT h) {
    int hw = h.Right - h.Left, hh = h.Bottom - h.Top;
    int minX = CharW / 2, maxX = Math.Max(minX, hw - CharW / 2);
    OffX = Math.Max(minX, Math.Min(maxX, OffX));
    int maxY = Math.Max(0, hh - CharH);
    OffY = Math.Max(0, Math.Min(maxY, OffY));
  }
  public void Sync() {
    if (Host == IntPtr.Zero) return;
    QBNative.RECT h, w;
    if (!QBNative.GetWindowRect(Host, out h) || !QBNative.GetWindowRect(Widget, out w)) return;
    if (QBNative.IsIconic(Host)) return;
    Clamp(h);
    int ww = w.Right - w.Left, wh = w.Bottom - w.Top;
    int cx = h.Right - OffX, by = h.Bottom - OffY;
    SetWindowPos(Widget, IntPtr.Zero, cx - ww / 2, by - wh, 0, 0, 0x0001 | 0x0004 | 0x0010);   // NOSIZE | NOZORDER | NOACTIVATE
  }
  void OnEvent(IntPtr h, uint ev, IntPtr hwnd, int idObject, int idChild, uint thread, uint time) {
    if (hwnd == Host && idObject == 0) Sync();
  }
  public void Dispose() { Unhook(); }
}

// 监视一个文件夹里的文件变化，只在后台线程里把计数加一；界面线程的定时器看到计数变了再去读文件。
// 这样数据和提醒能在几百毫秒内显示，又不用在后台线程里碰 PowerShell 或界面。
public sealed class QBWatch : IDisposable {
  FileSystemWatcher w;
  int version;
  public bool Ok { get; private set; }
  public int Version { get { return Thread.VolatileRead(ref version); } }

  public QBWatch(string dir, string filter) {
    try {
      Directory.CreateDirectory(dir);
      w = new FileSystemWatcher(dir, filter);
      w.IncludeSubdirectories = false;
      w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size;
      w.InternalBufferSize = 32768;
      w.Changed += OnChange; w.Created += OnChange; w.Deleted += OnChange;
      w.Renamed += OnRename;
      w.Error += OnError;                       // 缓冲区溢出等：也算「变了」，让界面线程整体重读一次
      w.EnableRaisingEvents = true;
      Ok = true;
    } catch {
      Ok = false;
      if (w != null) { try { w.Dispose(); } catch { } w = null; }
    }
  }
  void Bump() { Interlocked.Increment(ref version); }
  void OnChange(object s, FileSystemEventArgs e) { Bump(); }
  void OnRename(object s, RenamedEventArgs e) { Bump(); }
  void OnError(object s, ErrorEventArgs e) { Bump(); }
  public void Dispose() {
    if (w == null) return;
    try { w.EnableRaisingEvents = false; } catch { }
    w.Dispose(); w = null;
  }
}
