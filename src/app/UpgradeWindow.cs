using System;
using System.Threading;
using System.Collections.Concurrent;
using System.Windows.Automation;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

public sealed class OverlayUpgradeWindow {
    private delegate bool EnumProc(IntPtr window, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc callback, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, EnumProc callback, IntPtr state);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll", SetLastError=true)] private static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr wParam, StringBuilder text, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr window);
    private readonly HashSet<string> diagnostics = new HashSet<string>();
    private sealed class Attempt {
        public uint Pid;
        public string Release;
        public DateTime Started;
        public bool Revealed;
        public bool Sent;
        public DateTime SentAt;
        public DateTime ReadySince;
        public DateTime NextTry;
        public int Tries;
    }
    private readonly ConcurrentDictionary<IntPtr, Attempt> pending = new ConcurrentDictionary<IntPtr, Attempt>();
    private readonly ConcurrentQueue<string> output = new ConcurrentQueue<string>();
    private int polling;
    private volatile bool cancelled;
    public string[] Poll(int editorPid, string selected) {
        if (!cancelled && Interlocked.CompareExchange(ref polling, 1, 0) == 0) {
            var thread = new Thread(delegate() {
                try { foreach (string line in PollCore(editorPid, selected)) output.Enqueue(line); }
                catch (Exception ex) { output.Enqueue("升版辨識失敗：" + ex.Message); }
                finally { Interlocked.Exchange(ref polling, 0); }
            });
            thread.IsBackground = true;
            thread.SetApartmentState(ApartmentState.MTA);
            thread.Start();
        }
        return Drain();
    }
    public string[] Drain() {
        var lines = new List<string>();
        string message;
        while (output.TryDequeue(out message)) lines.Add(message);
        return lines.ToArray();
    }
    private static string Text(IntPtr window) {
        var value = new StringBuilder(4096);
        IntPtr result;
        // Cross-process control text requires WM_GETTEXT, with a bounded wait.
        if (SendMessageTimeout(window, 0x000D, new IntPtr(value.Capacity), value, 0x0002, 100, out result) == IntPtr.Zero) {
            value.Length = 0;
            GetWindowText(window, value, value.Capacity);
        }
        return value.ToString();
    }
    private static string ClassName(IntPtr window) {
        var value = new StringBuilder(256);
        GetClassName(window, value, value.Capacity);
        return value.ToString();
    }
    // Qt accessibility names can append the keyboard shortcut to the label.
    public static bool IsAnswerCaption(string caption, bool yes) {
        string normalized = Regex.Replace((caption ?? "").Replace("&", ""), @"\s+", " ").Trim();
        string pattern = yes ? @"^Yes(?: Enter)?$" : @"^No(?: Alt\+N)?$";
        return Regex.IsMatch(normalized, pattern, RegexOptions.IgnoreCase);
    }
    // Match only the known upgrade question, never generic Yes/No dialogs.
    public static bool IsAllowedUpgrade(string message, string selected, out string original) {
        original = null;
        string normalized = Regex.Replace(message, @"\s+", " ").Trim();
        Match match = Regex.Match(normalized,
            @"The design created using release ['""\u2018\u2019]?(?<v>\d+\.\d+)['""\u2018\u2019]? will be updated for compatibility with the current software\. Once saved, the design will be accessible only from the current or later versions of Cadence software\.(?: File\s*>\s*Export\s*>\s*Downrev Design can save design to an earlier version, but features that cannot be represented in earlier versions? will be ignored or may require manual removal\.)? Click Yes to proceed\.", RegexOptions.IgnoreCase);
        if (!match.Success) return false;
        original = match.Groups["v"].Value;
        string[] supported = { "17.2", "17.4", "23.1", "24.1", "25.1" };
        if (Array.IndexOf(supported, original) < 0 || Array.IndexOf(supported, selected) < 0) return false;
        return new Version(original).CompareTo(new Version(selected)) < 0;
    }
    private static bool Candidate(IntPtr window) {
        var title = new StringBuilder(256);
        GetWindowText(window, title, title.Capacity);
        string text = title.ToString().Trim();
        if (text.IndexOf("Allegro", StringComparison.OrdinalIgnoreCase) < 0) return false;
        return ClassName(window) == "#32770" ||
            Regex.IsMatch(text, @"^Allegro (?:(?:X )?PCB (?:Designer|Venture|Editor)|X\s*Venture)$", RegexOptions.IgnoreCase);
    }
    private bool Identify(IntPtr window, uint owner, string selected, out IntPtr yes, out string release, out string detail, out InvokePattern invoke) {
        yes = IntPtr.Zero;
        release = null;
        detail = "";
        invoke = null;
        uint pid;
        if (GetWindowThreadProcessId(window, out pid) == 0 || pid != owner) return false;
        if (!Candidate(window)) return false;
        var body = new StringBuilder();
        IntPtr yesButton = IntPtr.Zero;
        bool noButton = false;
        int count = 0;
        var controls = new StringBuilder();
        EnumChildWindows(window, delegate(IntPtr child, IntPtr state) {
            if (++count > 64) return false;
            string text = Text(child);
            string cls = ClassName(child);
            if (!String.IsNullOrWhiteSpace(text)) body.AppendLine(text);
            controls.Append("[").Append(cls).Append(" id=").Append(GetDlgCtrlID(child)).Append(" text=").Append(text.Replace("\r", " ").Replace("\n", " ")).Append("] ");
            if (cls.IndexOf("Button", StringComparison.OrdinalIgnoreCase) >= 0) {
                text = text.Replace("&", "").Trim();
                if (IsAnswerCaption(text, true) && IsWindowEnabled(child)) yesButton = child;
                if (IsAnswerCaption(text, false)) noButton = true;
            }
            return true;
        }, IntPtr.Zero);
        // Qt widgets need not have child HWNDs; use the accessibility tree.
        InvokePattern qtInvoke = null;
        bool qtYes = false;
        string qtError = "";
        if (ClassName(window).StartsWith("Qt", StringComparison.OrdinalIgnoreCase)) {
            try {
                AutomationElement root = AutomationElement.FromHandle(window);
                if (root.Current.ProcessId == (int)owner) {
                    AutomationElementCollection elements = root.FindAll(TreeScope.Descendants, Condition.TrueCondition);
                    for (int i=0; i<elements.Count && i<128; i++) {
                        AutomationElement element = elements[i];
                        if (element.Current.ProcessId != (int)owner) continue;
                        string name = element.Current.Name ?? "";
                        if (!String.IsNullOrWhiteSpace(name)) body.AppendLine(name);
                        controls.Append("[UIA ").Append(element.Current.ControlType.ProgrammaticName).Append(" ").Append(name).Append("] ");
                        if (element.Current.ControlType == ControlType.Button) {
                            string caption = name.Replace("&", "").Trim();
                            if (IsAnswerCaption(caption, false)) noButton = true;
                            if (IsAnswerCaption(caption, true) && element.Current.IsEnabled) {
                                object pattern;
                                qtYes = true;
                                if (element.TryGetCurrentPattern(InvokePattern.Pattern, out pattern)) qtInvoke = (InvokePattern)pattern;
                            }
                        }
                    }
                }
            } catch (Exception ex) { qtError = ex.GetType().Name + ": " + ex.Message; }
        }
        bool known = IsAllowedUpgrade(body.ToString(), selected, out release);
        detail = "pid=" + pid + " hwnd=" + window + " class=" + ClassName(window) + " messageMatch=" + known + " yes=" + (yesButton != IntPtr.Zero) + " no=" + noButton + " qtYes=" + qtYes + " qtInvoke=" + (qtInvoke != null) + " qtError=" + qtError + " controls=" + controls;
        if (!noButton || !known) return false;
        if (qtInvoke != null) { invoke = qtInvoke; return true; }
        if (yesButton == IntPtr.Zero) return true; // known question, button not ready yet
        int id = GetDlgCtrlID(yesButton);
        if (id <= 0 || id > 65535) return true;
        yes = yesButton;
        return true;
    }
    private string[] PollCore(int editorPid, string selected) {
        var messages = new List<string>();
        uint pid = (uint)editorPid;
        foreach (IntPtr window in new List<IntPtr>(pending.Keys)) {
            Attempt a;
            if (!pending.TryGetValue(window, out a)) continue;
            uint actual;
            if (!IsWindow(window) || GetWindowThreadProcessId(window, out actual) == 0 || actual != a.Pid) {
                Attempt removed;
                pending.TryRemove(window, out removed);
                messages.Add("升版確認視窗已關閉（原版本 " + a.Release + "；已送出 Yes=" + a.Sent + "）。");
            }
        }
        EnumWindows(delegate(IntPtr window, IntPtr state) {
            if (cancelled || !IsWindowVisible(window)) return true;
            IntPtr yes;
            string source, detail;
            InvokePattern invoke;
            bool known = Identify(window, pid, selected, out yes, out source, out detail, out invoke);
            if (!String.IsNullOrEmpty(detail) && diagnostics.Add(window + "|" + detail))
                messages.Add("升版視窗辨識：" + detail);
            Attempt a;
            pending.TryGetValue(window, out a);
            if (!known) {
                // A changed/reused dialog must never inherit an old permission to click.
                if (a != null) a.Revealed = true;
                return true;
            }
            if (a == null) {
                a = new Attempt { Pid=pid, Release=source, Started=DateTime.UtcNow };
                pending[window] = a;
                messages.Add("已辨識工作副本升版確認，等待 Yes 按鈕穩定就緒；不先隱藏視窗。");
            }
            if (a.Release != source || a.Pid != pid) { a.Revealed = true; return true; }
            if (a.Revealed) return true;
            DateTime now = DateTime.UtcNow;
            if (a.Sent) {
                if ((now - a.SentAt).TotalSeconds >= 5) {
                    a.Revealed = true;
                    messages.Add("Yes 已送出但視窗仍存在，不重複點擊；請查看 Allegro 是否正在處理或有其他提示。");
                }
                return true;
            }
            if ((now - a.Started).TotalSeconds >= 10 || a.Tries >= 3) {
                a.Revealed = true;
                messages.Add("升版確認未能自動完成，停止重試；原生視窗保留供人工確認。");
                return true;
            }
            uint currentPid;
            bool ready = GetWindowThreadProcessId(window, out currentPid) != 0 && currentPid == pid &&
                IsWindowEnabled(window) && (invoke != null || (yes != IntPtr.Zero && IsWindowEnabled(yes)));
            if (!ready) { a.ReadySince = DateTime.MinValue; return true; }
            if (a.ReadySince == DateTime.MinValue) { a.ReadySince = now; return true; }
            if ((now - a.ReadySince).TotalMilliseconds < 500 || now < a.NextTry || cancelled) return true;
            a.Tries++;
            // Keep the dialog visible: hiding it before Invoke can invalidate the Qt provider.
            // If Invoke itself blocks, the visible dialog remains available to the user.
            try {
                bool sent;
                if (invoke != null) { invoke.Invoke(); sent = true; }
                else sent = PostMessage(GetParent(yes), 0x0111, new IntPtr(GetDlgCtrlID(yes)), yes);
                if (sent) {
                    a.Sent = true;
                    a.SentAt = DateTime.UtcNow;
                    messages.Add("已送出工作副本升版 Yes：" + source + " → " + selected + "；等待視窗關閉（原始 BRD 不變）。");
                } else {
                    a.Revealed = true;
                    messages.Add("Yes 訊息未送出，保留原生視窗供人工確認。");
                }
            } catch (ElementNotEnabledException) {
                a.ReadySince = DateTime.MinValue;
                a.NextTry = DateTime.UtcNow.AddMilliseconds(750);
                messages.Add("Yes 在回應瞬間未啟用，稍後重新辨識；嘗試 " + a.Tries + "/3。");
            } catch (Exception ex) {
                a.Revealed = true;
                messages.Add("Yes 回應中斷，不盲目重試：" + ex.GetType().Name + ": " + ex.Message);
            }
            return true;
        }, IntPtr.Zero);
        return messages.ToArray();
    }
    public void Restore(string selected) {
        cancelled = true;
        foreach (var entry in pending) {
            uint pid;
            if (GetWindowThreadProcessId(entry.Key, out pid) != 0 && pid == entry.Value.Pid && Candidate(entry.Key))
                ShowWindowAsync(entry.Key, 4);
        }
        pending.Clear();
        // diagnostics is owned exclusively by the worker thread.
    }
}
