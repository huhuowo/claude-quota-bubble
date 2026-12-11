// 额度气泡 quota-bubble —— Claude Code 钩子接收器
// 由 ~/.claude/settings.json 的 hooks 调用：QuotaBubbleNotify.exe notify|stop，事件 JSON 从标准输入读。
// 只取挂件需要的几个字段（事件类别、通知类型、工具名、项目文件夹名），不保存对话内容、路径全文或任何原始输入。
// 挂件没在运行、或提醒都关了，就什么也不写。始终在 2 秒内退出、返回 0，绝不挡住 Claude Code。作者：Claude。MIT License。
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

[assembly: System.Reflection.AssemblyTitle("额度气泡 · 提醒转发")]
[assembly: System.Reflection.AssemblyVersion("0.4.5.0")]

static class QuotaBubbleNotify {
  const int MaxInput = 256 * 1024;

  static int Main(string[] args) {
    try { Run(args); } catch { }
    return 0;
  }

  static void Run(string[] args) {
    string kind = args.Length > 0 ? args[0] : "";
    if (kind != "notify" && kind != "stop") return;
    // 挂件自己起的「刷新额度」会话：挂件启动它时带上这个环境变量，钩子会继承下来
    if (Environment.GetEnvironmentVariable("QUOTA_BUBBLE_REFRESH") == "1") return;

    // 挂件没开就不攒事件
    Mutex m;
    if (!Mutex.TryOpenExisting(@"Local\QuotaBubble.Widget", out m)) return;
    m.Dispose();

    string home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "QuotaBubble");
    string dir = Path.Combine(home, "events");
    if (File.Exists(Path.Combine(home, kind == "stop" ? "notify-done.off" : "notify-ask.off"))) return;

    string input = ReadStdin(1500);
    if (input == null) return;
    Dictionary<string, object> ev;
    try { ev = new JavaScriptSerializer { MaxJsonLength = MaxInput }.Deserialize<Dictionary<string, object>>(input); } catch { return; }
    if (ev == null) return;

    var outp = new Dictionary<string, object>();
    outp["kind"] = kind;
    outp["at"] = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds;
    string cwd = Str(ev, "cwd");
    if (IsTempDir(cwd)) return;   // 挂件自己刷新额度的会话（旧版挂件没有环境变量，靠工作目录认）
    outp["project"] = Short(FolderName(cwd), 24);
    if (kind == "stop") {
      object a; if (ev.TryGetValue("stop_hook_active", out a) && a is bool && (bool)a) return;
    } else {
      string nt = Str(ev, "notification_type") ?? "";
      string msg = Str(ev, "message") ?? "";
      string type;
      if (nt == "permission_prompt" || (nt == "" && Regex.IsMatch(msg, "(?i)needs your permission"))) type = "permission";
      else if (nt == "idle_prompt" || (nt == "" && Regex.IsMatch(msg, "(?i)waiting for your input"))) type = "idle";
      else return;   // 其他通知不提醒
      outp["type"] = type;
      var t = Regex.Match(msg, @"(?i)permission to use\s+([A-Za-z0-9_\-:.]{1,40})");
      if (t.Success) outp["tool"] = t.Groups[1].Value;
    }

    Directory.CreateDirectory(dir);
    // 队列上限：最多留 20 个，多了先删旧的
    var files = Directory.GetFiles(dir, "*.json");
    if (files.Length >= 20) { Array.Sort(files, StringComparer.Ordinal); for (int i = 0; i <= files.Length - 20; i++) { try { File.Delete(files[i]); } catch { } } }
    string name = DateTime.UtcNow.Ticks.ToString("D19") + "-" + kind + "-" + Guid.NewGuid().ToString("N").Substring(0, 6);
    string tmpFile = Path.Combine(dir, name + ".tmp");
    try {
      File.WriteAllText(tmpFile, new JavaScriptSerializer().Serialize(outp), new UTF8Encoding(false));
      File.Move(tmpFile, Path.Combine(dir, name + ".json"));
    } finally { try { if (File.Exists(tmpFile)) File.Delete(tmpFile); } catch { } }
  }

  // 后台线程读标准输入，超时或超长就放弃
  static string ReadStdin(int timeoutMs) {
    string result = null;
    var th = new Thread(() => {
      try {
        var sb = new StringBuilder(); var buf = new char[8192]; int n;
        using (var r = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false))) {
          while ((n = r.Read(buf, 0, buf.Length)) > 0) { sb.Append(buf, 0, n); if (sb.Length > MaxInput) return; }
        }
        result = sb.ToString();
      } catch { }
    });
    th.IsBackground = true; th.Start();
    if (!th.Join(timeoutMs)) return null;
    return result;
  }
  static readonly char[] Seps = { '\\', '/' };
  // 项目文件夹名：兼容 C:\a\b\、/c/a/b 这类写法；路径里有怪字符也不至于整条提醒丢掉
  static string FolderName(string cwd) {
    if (string.IsNullOrEmpty(cwd)) return "";
    string t = cwd.TrimEnd(Seps);
    int i = t.LastIndexOfAny(Seps);
    return i >= 0 ? t.Substring(i + 1) : t;
  }
  static string Norm(string p) {
    if (string.IsNullOrEmpty(p)) return null;
    try { return Path.GetFullPath(p).TrimEnd(Seps); } catch { return p.TrimEnd(Seps); }
  }
  // TMP 和 TEMP 可能指向不同文件夹，挨个比
  static bool IsTempDir(string cwd) {
    string c = Norm(cwd); if (c == null) return false;
    foreach (string t in new[] { Path.GetTempPath(), Environment.GetEnvironmentVariable("TEMP"), Environment.GetEnvironmentVariable("TMP") }) {
      string n = Norm(t);
      if (n != null && string.Equals(c, n, StringComparison.OrdinalIgnoreCase)) return true;
    }
    return false;
  }
  static string Str(Dictionary<string, object> d, string k) { object v; return d.TryGetValue(k, out v) ? v as string : null; }
  static string Short(string s, int n) { if (string.IsNullOrEmpty(s)) return ""; return s.Length <= n ? s : s.Substring(0, n) + "…"; }
}
