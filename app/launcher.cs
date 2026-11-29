// 额度气泡 quota-bubble —— 启动器：在自己的进程里运行 bubble.ps1，任务管理器里显示为 QuotaBubble.exe，不弹控制台。
// 安装时用 Windows 自带的 csc.exe 编译。作者：Claude。MIT License。
using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;

[assembly: AssemblyTitle("额度气泡")]
[assembly: AssemblyProduct("quota-bubble")]
[assembly: AssemblyDescription("Claude 额度桌面挂件")]
[assembly: AssemblyVersion("0.3.0.0")]

static class QuotaBubbleHost {
  [STAThread]
  static int Main(string[] args) {
    string dir = AppDomain.CurrentDomain.BaseDirectory;
    string log = Path.Combine(dir, "widget.log");
    try {
      var iss = InitialSessionState.CreateDefault();
      iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;
      using (var rs = RunspaceFactory.CreateRunspace(iss)) {
        rs.ThreadOptions = PSThreadOptions.UseCurrentThread;   // 主线程是 STA，WPF 需要
        rs.Open();
        using (var ps = PowerShell.Create()) {
          ps.Runspace = rs;
          ps.AddCommand(Path.Combine(dir, "bubble.ps1"));
          ps.Invoke();
          foreach (var e in ps.Streams.Error) File.AppendAllText(log, "[" + DateTime.Now.ToString("o") + "] host: " + e + Environment.NewLine);
        }
      }
    } catch (Exception ex) {
      try { File.AppendAllText(log, "[" + DateTime.Now.ToString("o") + "] host fatal: " + ex + Environment.NewLine); } catch { }
      return 1;
    }
    return 0;
  }
}
