<#
.SYNOPSIS
  Standalone Zoom reader for the JWL Assistant (protocol version 1).

.DESCRIPTION
  Reads the Zoom desktop app through the native COM UI Automation API, in a process of its own, so that a Zoom reader
  that has gone blind can simply be restarted. Read-only: it never clicks, types or moves a window.

  Run with Windows PowerShell 5.1 (powershell.exe). It cannot run in PowerShell 7: the interop assembly for the native
  UI Automation API is generated with .NET Framework's TypeLibConverter.

  Protocol: one JSON request per line on stdin, one JSON reply per line on stdout, log lines on stderr.
  The first stdout line is {"ready":true,"version":1,...} or {"ready":false,"error":...,"detail":...}.
  Every reply carries the request's "id", "ok" and "elapsedMs"; failures carry "error" (and "detail").

  Requests ("type"):
    ping           helper and Zoom process facts
    windows        Zoom's top-level windows (params: all = include hidden ones)
    diagnose       element counts per Zoom window and a verdict: no-meeting | ready | recovered | unreadable
    participants   the participants list rows (params: phrase = extra raised-hand text)
    own-status     the user's own tile or row: found, micOn, cameraOn, via, text (params: name = display name)
    open-participants  opens the Participants panel through its toolbar button, no mouse or keys (params: timeoutMs)
    launch-poll    opens Zoom's Polls panel through its toolbar button and launches the first poll (params: timeoutMs, hide = minimize the Polls window afterwards)
    polls-window   hides (Windows minimize, still readable), shows or reports the Polls window (params: action = hide | show | state, open = open it when there is none)
    waiting-room   reads the waiting room and admits known guests (params: admit = normalised names, cooldown = names to leave alone, dryRun)
    poll-attendance  reads the Polls panel: found, attendance (answer number x votes, added up), responded, total, state, opened, closed
                   (params: open = open the Polls panel through its toolbar button when it is closed, then put it away again like the user's Minimize and give the focus back)
    raised-hands   names of participants with a raised hand (params: phrase, includeMe)
    press-button   presses Zoom's microphone or camera toolbar button without keys or focus change (params: what = mic | camera,
                   want = on | off to press only when the own tile/row says otherwise, name = display name)
    dump           flat list of UI elements of a window (params: handle, max)
    reset          recreate the UI Automation connection (what a blind reader needs)
    sleep          test aid: answers after "ms" milliseconds
    shutdown       the helper ends

.PARAMETER Request
  Runs this one JSON request, prints the reply and exits (for testing by hand).

.PARAMETER CacheDir
  Where the generated interop and the compiled helper are kept between runs.

.PARAMETER Rebuild
  Throws away the cached files first.
#>
param(
    [string]$Request,
    [string]$CacheDir = (Join-Path $env:LOCALAPPDATA 'JWL-Assistant\zoom-helper'),
    [switch]$Rebuild
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding $false
[Console]::InputEncoding = $utf8
[Console]::OutputEncoding = $utf8

function Write-StartupFailure([string]$reason, [string]$detail) {
    $line = '{"ready":false,"error":"' + $reason + '","detail":' + (ConvertTo-Json -Compress -InputObject ([string]$detail)) + '}'
    [Console]::Out.WriteLine($line)
    [Console]::Out.Flush()
}

# ERROR_SYSTEM_INTEGRITY_POLICY_VIOLATION: Windows App Control (Smart App Control) refuses files that aren't signed
$appControlBlocked = -2147020345
function Test-BlockedByAppControl([Exception]$ex) {
    for ($i = $ex; $i; $i = $i.InnerException) { if ($i.HResult -eq $appControlBlocked) { return $true } }
    return $false
}

if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-StartupFailure 'wrong-powershell' 'Run this helper with Windows PowerShell 5.1 (powershell.exe), not PowerShell 7'
    exit 1
}
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-StartupFailure 'powershell-restricted' "$($ExecutionContext.SessionState.LanguageMode)"
    exit 1
}

$csharp = @'
// C# 5 (Windows PowerShell's compiler): no string interpolation, "?.", "nameof" or expression bodies.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using Interop.UIAutomationClient;

namespace JwlZoom
{
    public class ZoomError : Exception
    {
        public ZoomError(string message) : base(message) { }
    }

    internal static class Native
    {
        public delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        public struct Rect { public int Left, Top, Right, Bottom; }

        [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc callback, IntPtr lParam);
        [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr lParam);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd, StringBuilder buffer, int max);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hwnd, StringBuilder buffer, int max);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, IntPtr processId);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int command);
        [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint attach, uint attachTo, bool doAttach);
        [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
        [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

        /// <summary>Brings a window to the front. Windows only lets the foreground app hand focus over, so this briefly shares the
        /// foreground window's input state. (Tapping Alt must not be used: in Zoom a lone Alt toggles "Always show meeting controls".)</summary>
        public static void BringToFront(IntPtr handle)
        {
            if (IsIconic(handle)) { ShowWindow(handle, 9); System.Threading.Thread.Sleep(400); }
            var foreground = GetForegroundWindow();
            if (foreground == handle) return;
            var foregroundThread = GetWindowThreadProcessId(foreground, IntPtr.Zero);
            var thisThread = GetCurrentThreadId();
            var attached = foregroundThread != 0 && foregroundThread != thisThread && AttachThreadInput(thisThread, foregroundThread, true);
            try
            {
                BringWindowToTop(handle);
                SetForegroundWindow(handle);
            }
            finally
            {
                if (attached) AttachThreadInput(thisThread, foregroundThread, false);
            }
        }

        public static bool ModifierHeld()
        {
            return (GetAsyncKeyState(0x10) & 0x8000) != 0 || (GetAsyncKeyState(0x11) & 0x8000) != 0 || (GetAsyncKeyState(0x12) & 0x8000) != 0;
        }

        public static void TapKey(byte vk)
        {
            keybd_event(vk, 0, 0, UIntPtr.Zero);
            System.Threading.Thread.Sleep(30);
            keybd_event(vk, 0, 2 /* KEYEVENTF_KEYUP */, UIntPtr.Zero);
        }

        public static string ClassOf(IntPtr hwnd)
        {
            var buffer = new StringBuilder(256);
            GetClassName(hwnd, buffer, buffer.Capacity);
            return buffer.ToString();
        }

        public static string TitleOf(IntPtr hwnd)
        {
            var buffer = new StringBuilder(512);
            GetWindowText(hwnd, buffer, buffer.Capacity);
            return buffer.ToString();
        }
    }

    /// <summary>An element with the properties this helper reads, fetched in one round trip (cache request).</summary>
    public sealed class El
    {
        public readonly IUIAutomationElement Raw;
        public readonly string Name;
        public readonly int ControlType;
        public readonly string ClassName;
        public readonly tagRECT Rect;

        public El(IUIAutomationElement raw)
        {
            Raw = raw;
            Name = raw.CachedName ?? "";
            ControlType = raw.CachedControlType;
            ClassName = raw.CachedClassName ?? "";
            Rect = raw.CachedBoundingRectangle;
        }
    }

    public static class Uia
    {
        public const int NameProperty = 30005;
        public const int ControlTypeProperty = 30003;
        public const int ClassNameProperty = 30012;
        public const int BoundingRectangleProperty = 30001;
        public const int ListItemType = 50007;
        public const int ButtonType = 50000;
        public const int InvokePattern = 10000;
        public const int LegacyIAccessiblePattern = 10018;

        static CUIAutomation8 automation;
        static IUIAutomationCacheRequest cache;

        static Uia() { Reset(); }

        /// <summary>A new UI Automation connection: what a reader that went blind needs.</summary>
        public static void Reset()
        {
            automation = new CUIAutomation8();
            cache = automation.CreateCacheRequest();
            cache.AddProperty(NameProperty);
            cache.AddProperty(ControlTypeProperty);
            cache.AddProperty(ClassNameProperty);
            cache.AddProperty(BoundingRectangleProperty);
        }

        public static El FromHandle(IntPtr handle)
        {
            return new El(automation.ElementFromHandleBuildCache(handle, cache));
        }

        static List<El> Find(El root, TreeScope scope, IUIAutomationCondition condition)
        {
            var result = new List<El>();
            IUIAutomationElementArray found;
            try { found = root.Raw.FindAllBuildCache(scope, condition, cache); }
            catch (COMException) { return result; } // the element went away
            if (found == null) return result;
            for (int i = 0; i < found.Length; i++) result.Add(new El(found.GetElement(i)));
            return result;
        }

        static IUIAutomationCondition OfType(int controlType)
        {
            return controlType == 0
                ? automation.CreateTrueCondition()
                : automation.CreatePropertyCondition(ControlTypeProperty, controlType);
        }

        public static List<El> Descendants(El root, int controlType)
        {
            return Find(root, TreeScope.TreeScope_Descendants, OfType(controlType));
        }

        public static List<El> Children(El root, int controlType)
        {
            return Find(root, TreeScope.TreeScope_Children, OfType(controlType));
        }

        public static int CountDescendants(El root)
        {
            var found = root.Raw.FindAll(TreeScope.TreeScope_Descendants, automation.CreateTrueCondition());
            return found == null ? 0 : found.Length;
        }

        public static El FirstByClass(El root, string className)
        {
            try
            {
                var found = root.Raw.FindFirstBuildCache(TreeScope.TreeScope_Descendants,
                    automation.CreatePropertyCondition(ClassNameProperty, className), cache);
                return found == null ? null : new El(found);
            }
            catch (COMException) { return null; }
        }

        /// <summary>Presses a control without the mouse: Invoke, else its default action. False when Zoom allows neither.</summary>
        public static bool Press(El element)
        {
            try
            {
                var invoke = element.Raw.GetCurrentPattern(InvokePattern) as IUIAutomationInvokePattern;
                if (invoke != null) { invoke.Invoke(); return true; }
            }
            catch (COMException) { }
            try
            {
                var legacy = element.Raw.GetCurrentPattern(LegacyIAccessiblePattern) as IUIAutomationLegacyIAccessiblePattern;
                if (legacy != null) { legacy.DoDefaultAction(); return true; }
            }
            catch (COMException) { }
            return false;
        }

        public static El Parent(El element)
        {
            try
            {
                var parent = automation.RawViewWalker.GetParentElementBuildCache(element.Raw, cache);
                return parent == null ? null : new El(parent);
            }
            catch (COMException) { return null; }
        }

        public static bool OnScreen(El element)
        {
            try
            {
                var rect = element.Raw.CurrentBoundingRectangle;
                return rect.right > rect.left && rect.bottom > rect.top && element.Raw.CurrentIsOffscreen == 0;
            }
            catch (COMException) { return false; } // gone
        }
    }

    public sealed class WinInfo
    {
        public IntPtr Handle;
        public uint Pid;
        public string Class;
        public string Title;
        public bool Visible;
        public bool Iconic;
        public int Left, Top, Width, Height;
        public int Area { get { return Math.Max(0, Width) * Math.Max(0, Height); } }
    }

    public sealed class Row
    {
        public string Text;
        public El Element;
        public string Name;
        public string Details;
        public string Section;
        public bool Me;
        public bool Hand;
    }

    public static class Helper
    {
        public const string Version = "1.4.0";
        public const int ProtocolVersion = 1;

        // Zoom's window classes: the same in every Zoom language.
        const string MeetingClass = "ConfMultiTabContentWndClass";
        const string ControlPanelClass = "ZPControlPanelClass";
        const string PoppedOutPanelClass = "ZPlistPopupContainerWndClass";
        const string ShareToolbarClass = "ZPFloatToolbarClass";
        const string FloatVideoClass = "ZPFloatVideoWndClass";
        const string HomeClass = "ZPPTMainFrmWndClassEx";

        // A meeting window read blind has 5 to 10 elements; one that shows its controls has about 50 with the Participants panel closed
        // (52 seen on 2026-12-17) and about 100 with it open. The limit sits well between the two.
        const int MeetingMinElements = 20;
        const int PanelMinElements = 15;

        // A participants-list row says who it is and what it does ("name, (Host, me), Computer audio muted, Video off, Press tab for
        // more options"). Other lists (chat, polls, device drop-downs) have no such text. A bare "audio" must not match.
        static readonly Regex PartRow = new Regex(@"(computer|phone|telephone|dial[- ]?in) audio|audio (muted|unmuted|on|off)|video (on|off)|no video|press tab for more options|press space to admit|^waiting room \(\d+\)", RegexOptions.IgnoreCase);
        static readonly Regex WaitRow = new Regex(@"press space to admit", RegexOptions.IgnoreCase);
        static readonly Regex WaitHeader = new Regex(@"^waiting room \(\d+\)", RegexOptions.IgnoreCase);
        static readonly Regex MeRow = new Regex(@"\((?:[^)]*,\s*)?me\)");
        static readonly Regex HandRow = new Regex(@"raised hand|hand raised|raise[sd]? (?:their|his|her) hand|lower hand|\u270B", RegexOptions.IgnoreCase);
        static readonly char[] Separators = { ',', '\u3001', '\uFF0C' };

        // The participants list read last time: finding it takes a search through Zoom's whole window, reading it takes a fraction.
        // It is only reused while it is still in the same window, on screen and still holding participant rows.
        static El handsList;
        static IntPtr handsHost = IntPtr.Zero;

        static void Log(string message)
        {
            Console.Error.WriteLine(DateTime.Now.ToString("HH:mm:ss.fff") + " " + message);
        }

        // --- Windows ---------------------------------------------------------

        static HashSet<uint> ZoomPids()
        {
            var pids = new HashSet<uint>();
            int session;
            using (var self = Process.GetCurrentProcess()) session = self.SessionId;
            foreach (var process in Process.GetProcessesByName("Zoom"))
            {
                try { if (process.SessionId == session) pids.Add((uint)process.Id); }
                catch (Exception) { }
                finally { process.Dispose(); }
            }
            return pids;
        }

        static List<WinInfo> ZoomWindows()
        {
            var pids = ZoomPids();
            var windows = new List<WinInfo>();
            if (pids.Count == 0) return windows;
            Native.EnumWindows(delegate (IntPtr hwnd, IntPtr lParam)
            {
                uint pid;
                Native.GetWindowThreadProcessId(hwnd, out pid);
                if (!pids.Contains(pid)) return true;
                Native.Rect rect;
                Native.GetWindowRect(hwnd, out rect);
                windows.Add(new WinInfo
                {
                    Handle = hwnd, Pid = pid, Class = Native.ClassOf(hwnd), Title = Native.TitleOf(hwnd),
                    Visible = Native.IsWindowVisible(hwnd), Iconic = Native.IsIconic(hwnd),
                    Left = rect.Left, Top = rect.Top, Width = rect.Right - rect.Left, Height = rect.Bottom - rect.Top,
                });
                return true;
            }, IntPtr.Zero);
            return windows;
        }

        static bool HasChild(IntPtr parent, string className)
        {
            bool found = false;
            Native.EnumChildWindows(parent, delegate (IntPtr hwnd, IntPtr lParam)
            {
                if (Native.ClassOf(hwnd) != className) return true;
                found = true;
                return false;
            }, IntPtr.Zero);
            return found;
        }

        /// <summary>The window the participants list is read in: the list's own window when there is one (popped out, or opened while
        /// sharing, when Zoom hides the meeting window), else the visible meeting window that has Zoom's toolbar (with Zoom's "Dual
        /// window" on there is a second, often bigger, window without it), else the biggest one.</summary>
        static WinInfo FindHost(List<WinInfo> windows)
        {
            foreach (var w in windows)
                if (w.Class == PoppedOutPanelClass && w.Visible && w.Area > 0) return w;
            return FindMeetingWindow(windows);
        }

        /// <summary>The meeting window: the visible one that has Zoom's toolbar (with Zoom's "Dual window" on there is a second, often
        /// bigger, window without it), else the biggest one.</summary>
        static WinInfo FindMeetingWindow(List<WinInfo> windows)
        {
            WinInfo best = null;
            bool bestHasToolbar = false;
            foreach (var w in windows)
            {
                if (w.Class != MeetingClass || w.Area == 0 || !(w.Visible || w.Iconic)) continue;
                bool toolbar = HasChild(w.Handle, ControlPanelClass);
                if (best == null || (toolbar && !bestHasToolbar) || (toolbar == bestHasToolbar && w.Area > best.Area))
                {
                    best = w;
                    bestHasToolbar = toolbar;
                }
            }
            return best;
        }

        static int MinElements(WinInfo host)
        {
            return host.Class == PoppedOutPanelClass ? PanelMinElements : MeetingMinElements;
        }

        static string Hex(IntPtr handle)
        {
            return "0x" + handle.ToInt64().ToString("X");
        }

        static Dictionary<string, object> Describe(WinInfo w)
        {
            return new Dictionary<string, object>
            {
                { "class", w.Class }, { "handle", Hex(w.Handle) }, { "height", w.Height }, { "iconic", w.Iconic },
                { "pid", (int)w.Pid }, { "title", w.Title }, { "visible", w.Visible }, { "width", w.Width },
                { "x", w.Left }, { "y", w.Top },
            };
        }

        // --- Participants ----------------------------------------------------

        static bool HasPartRow(List<El> items)
        {
            foreach (var item in items) if (PartRow.IsMatch(item.Name)) return true;
            return false;
        }

        static List<string> lastHeaders = new List<string>();

        static List<Row> ToRows(List<El> items, string phrase)
        {
            var rows = new List<Row>();
            var headers = new List<string>();
            foreach (var item in items)
            {
                var text = item.Name;
                if (!PartRow.IsMatch(text)) continue;
                if (WaitHeader.IsMatch(text)) { headers.Add(text); continue; }
                int comma = text.IndexOfAny(Separators);
                var details = comma >= 0 ? text.Substring(comma + 1).Trim() : "";
                bool hand = HandRow.IsMatch(details) ||
                    (!string.IsNullOrEmpty(phrase) && details.IndexOf(phrase, StringComparison.OrdinalIgnoreCase) >= 0);
                rows.Add(new Row
                {
                    Name = (comma >= 0 ? text.Substring(0, comma) : text).Trim(),
                    Details = details,
                    Section = WaitRow.IsMatch(text) ? "waiting" : "meeting",
                    Me = MeRow.IsMatch(text),
                    Hand = hand,
                    Text = text,
                    Element = item,
                });
            }
            lastHeaders = headers;
            return rows;
        }

        static List<Row> ReadRowsOnce(WinInfo host, string phrase, Dictionary<string, object> meta)
        {
            if (handsList != null && handsHost == host.Handle && Uia.OnScreen(handsList))
            {
                var direct = Uia.Children(handsList, Uia.ListItemType);
                if (HasPartRow(direct))
                {
                    meta["fast"] = true;
                    return ToRows(direct, phrase);
                }
            }
            handsList = null;

            var all = Uia.Descendants(Uia.FromHandle(host.Handle), Uia.ListItemType);
            El first = null;
            int expected = 0;
            foreach (var item in all)
            {
                if (!PartRow.IsMatch(item.Name) || WaitHeader.IsMatch(item.Name)) continue;
                expected++;
                if (first == null) first = item;
            }
            if (first != null)
            {
                // Remember the list only when its direct rows are exactly the participant rows the full search found.
                var parent = Uia.Parent(first);
                if (parent != null)
                {
                    int got = 0;
                    foreach (var item in Uia.Children(parent, Uia.ListItemType))
                        if (PartRow.IsMatch(item.Name) && !WaitHeader.IsMatch(item.Name)) got++;
                    if (got == expected)
                    {
                        handsList = parent;
                        handsHost = host.Handle;
                    }
                }
            }
            meta["listItems"] = all.Count;
            return ToRows(all, phrase);
        }

        /// <summary>Reads the participants list. An empty answer from a window with too few elements is a reader gone blind: the
        /// UI Automation connection is recreated and the read repeated once ("recovered" tells M3 it happened).</summary>
        static List<Row> ReadRows(WinInfo host, string phrase, Dictionary<string, object> meta)
        {
            for (int attempt = 0; attempt < 2; attempt++)
            {
                List<Row> rows = null;
                try { rows = ReadRowsOnce(host, phrase, meta); }
                catch (COMException) { handsList = null; }
                if (rows != null && rows.Count > 0)
                {
                    if (attempt > 0) meta["recovered"] = true;
                    return rows;
                }
                int elements = -1;
                try { elements = Uia.CountDescendants(Uia.FromHandle(host.Handle)); }
                catch (COMException) { }
                meta["elements"] = elements;
                if (elements >= MinElements(host)) return rows ?? new List<Row>(); // readable, just no list: the panel is closed
                meta["blind"] = true;
                if (attempt == 0)
                {
                    Log("participants: window " + Hex(host.Handle) + " shows " + elements + " elements, recreating the UI Automation connection");
                    Uia.Reset();
                    handsList = null;
                    Thread.Sleep(300);
                }
            }
            return new List<Row>();
        }

        static Dictionary<string, object> RowObject(Row row)
        {
            return new Dictionary<string, object>
            {
                { "details", row.Details }, { "handRaised", row.Hand }, { "me", row.Me },
                { "name", row.Name }, { "section", row.Section },
            };
        }

        static Dictionary<string, object> Participants(Dictionary<string, object> request, bool onlyHands)
        {
            var host = FindHost(ZoomWindows());
            if (host == null) throw new ZoomError("meeting-not-found");
            var meta = new Dictionary<string, object>();
            var rows = ReadRows(host, GetString(request, "phrase"), meta);
            bool includeMe = GetBool(request, "includeMe");
            var reply = new Dictionary<string, object>(meta);
            reply["host"] = Describe(host);
            reply["panelOpen"] = rows.Count > 0;
            if (onlyHands)
            {
                var names = new List<object>();
                foreach (var row in rows)
                    if (row.Hand && row.Section == "meeting" && (includeMe || !row.Me) && !names.Contains(row.Name)) names.Add(row.Name);
                reply["raisedHands"] = names;
                reply["rows"] = rows.Count;
            }
            else
            {
                var list = new List<object>();
                foreach (var row in rows) list.Add(RowObject(row));
                reply["participants"] = list;
            }
            if (meta.ContainsKey("blind") && !meta.ContainsKey("recovered")) reply["error"] = "unreadable";
            return reply;
        }

        // --- Own status ------------------------------------------------------

        /// <summary>The user's own video tile or Participants row ("Michel, (Host, me), Computer audio unmuted, Video on, ..."), found
        /// by its "(me)" mark (or the display name), whichever control it is and whichever role the user has. Mic and camera come
        /// from the same words in either. Looked for in the list's own window, the meeting window and any other meeting window.</summary>
        static El FindOwn(List<WinInfo> windows, WinInfo host, string displayName, out int elements, out string windowClass)
        {
            elements = 0;
            windowClass = null;
            var candidates = new List<WinInfo> { host };
            foreach (var w in windows)
                if (w.Class == MeetingClass && w.Visible && w.Area > 0 && w.Handle != host.Handle) candidates.Add(w);
            El byName = null;
            foreach (var window in candidates)
            {
                var all = Uia.Descendants(Uia.FromHandle(window.Handle), 0);
                if (window.Handle == host.Handle) elements = all.Count;
                foreach (var el in all)
                {
                    if (el.Name.Length == 0 || !PartRow.IsMatch(el.Name) || WaitHeader.IsMatch(el.Name)) continue;
                    if (MeRow.IsMatch(el.Name))
                    {
                        windowClass = window.Class;
                        return el;
                    }
                    if (byName == null && !string.IsNullOrEmpty(displayName) &&
                        el.Name.IndexOf(displayName, StringComparison.OrdinalIgnoreCase) >= 0) byName = el;
                }
            }
            if (byName != null) windowClass = host.Class;
            return byName;
        }

        static Dictionary<string, object> OwnStatus(Dictionary<string, object> request)
        {
            var windows = ZoomWindows();
            var host = FindHost(windows);
            if (host == null) throw new ZoomError("meeting-not-found");
            var displayName = GetString(request, "name");
            var reply = new Dictionary<string, object> { { "host", Describe(host) } };
            El own = null;
            int elements = 0;
            string windowClass = null;
            for (int attempt = 0; attempt < 2; attempt++)
            {
                try { own = FindOwn(windows, host, displayName, out elements, out windowClass); }
                catch (COMException) { own = null; }
                if (own != null)
                {
                    if (attempt > 0) reply["recovered"] = true;
                    break;
                }
                // Not found in a window with too few elements is a reader gone blind: start over with a new connection, once.
                if (elements >= MinElements(host)) break;
                reply["blind"] = true;
                if (attempt == 0)
                {
                    Log("own-status: window " + Hex(host.Handle) + " shows " + elements + " elements, recreating the UI Automation connection");
                    Uia.Reset();
                    handsList = null;
                    Thread.Sleep(300);
                }
            }
            reply["elements"] = elements;
            if (own == null)
            {
                reply["found"] = false;
                reply["unreadable"] = elements < MinElements(host);
                return reply;
            }
            var text = own.Name;
            bool? mic = null;
            if (text.IndexOf("unmuted", StringComparison.OrdinalIgnoreCase) >= 0) mic = true;
            else if (text.IndexOf("muted", StringComparison.OrdinalIgnoreCase) >= 0) mic = false;
            reply["found"] = true;
            reply["text"] = text;
            reply["via"] = own.ControlType == Uia.ListItemType ? "row" : "tile";
            reply["micOn"] = mic;
            reply["cameraOn"] = text.IndexOf("video off", StringComparison.OrdinalIgnoreCase) < 0 &&
                text.IndexOf("no video", StringComparison.OrdinalIgnoreCase) < 0;
            reply["windowClass"] = windowClass;
            return reply;
        }

        // --- Opening the Participants panel ----------------------------------

        static readonly Regex AltU = new Regex(@"(?<![\w+])Alt\+U(?![\w+])");

        /// <summary>Zoom's toolbar, shown or hidden: Zoom hides it a few seconds after the mouse stops moving, and a hidden toolbar
        /// leaves the meeting's UI Automation tree, but it stays a child window of the meeting that still exposes its buttons.</summary>
        static El ToolbarOf(WinInfo host)
        {
            var window = Uia.FromHandle(host.Handle);
            var panel = Uia.FirstByClass(window, ControlPanelClass);
            if (panel != null) return panel;
            IntPtr child = IntPtr.Zero;
            Native.EnumChildWindows(host.Handle, delegate (IntPtr hwnd, IntPtr lParam)
            {
                if (Native.ClassOf(hwnd) != ControlPanelClass) return true;
                child = hwnd;
                return false;
            }, IntPtr.Zero);
            if (child == IntPtr.Zero) return null;
            try
            {
                var toolbar = Uia.FromHandle(child);
                return Uia.Descendants(toolbar, Uia.ButtonType).Count > 0 ? toolbar : null;
            }
            catch (COMException) { return null; }
        }

        /// <summary>The toolbar's Participants button: the one with Zoom's Alt+U in its name, else one named "Participants".</summary>
        static El FindParticipantsButton(WinInfo host)
        {
            var toolbar = ToolbarOf(host);
            if (toolbar == null) return null;
            El byName = null;
            foreach (var button in Uia.Descendants(toolbar, Uia.ButtonType))
            {
                if (AltU.IsMatch(button.Name)) return button;
                if (byName == null && button.Name.IndexOf("participants", StringComparison.OrdinalIgnoreCase) >= 0) byName = button;
            }
            return byName;
        }

        /// <summary>Opens the Participants panel through its toolbar button (no mouse, no keys), once; waits for the meeting window and
        /// the panel's rows as long as "timeoutMs". Never presses the button while the window can't be read (the panel may be open
        /// and merely unseen: pressing would close it) or when a second press would be the only way on.</summary>
        static Dictionary<string, object> OpenParticipants(Dictionary<string, object> request)
        {
            var deadline = DateTime.UtcNow.AddMilliseconds(GetInt(request, "timeoutMs", 15000));
            string lastError = "meeting-not-found";
            int presses = 0;
            var pressedAt = DateTime.MinValue;
            while (true)
            {
                var host = FindHost(ZoomWindows());
                if (host != null)
                {
                    var meta = new Dictionary<string, object>();
                    if (ReadRows(host, null, meta).Count > 0)
                    {
                        return new Dictionary<string, object>
                        {
                            { "alreadyOpen", presses == 0 }, { "host", Describe(host) }, { "opened", presses > 0 },
                        };
                    }
                    bool readable = !meta.ContainsKey("blind");
                    lastError = presses > 0 ? "participants-panel-not-opened" : "participants-button-not-found";
                    if (readable && (presses == 0 || (DateTime.UtcNow - pressedAt).TotalSeconds >= 5))
                    {
                        if (presses >= 2) throw new ZoomError("participants-panel-not-opened");
                        var button = FindParticipantsButton(host);
                        if (button != null)
                        {
                            if (!Uia.Press(button)) throw new ZoomError("participants-button-not-invokable");
                            presses++;
                            pressedAt = DateTime.UtcNow;
                            lastError = "participants-panel-not-opened";
                        }
                    }
                }
                if (DateTime.UtcNow >= deadline) throw new ZoomError(lastError);
                Thread.Sleep(host == null ? 1500 : 700);
            }
        }

        // --- Polls -----------------------------------------------------------

        static readonly Regex PollWord = new Regex(@"poll", RegexOptions.IgnoreCase);
        static readonly Regex PollsButtonName = new Regex(@"^\s*polls?\s*/\s*quizz?es\b|^\s*polls?\b", RegexOptions.IgnoreCase);
        static readonly Regex EndPollName = new Regex(@"(end poll|stop poll|end quiz|stop quiz)", RegexOptions.IgnoreCase);
        static readonly Regex LaunchName = new Regex(@"(launch|start|re-launch|relaunch)", RegexOptions.IgnoreCase);
        static readonly Regex LaunchOnlyName = new Regex(@"(launch|re-launch|relaunch)", RegexOptions.IgnoreCase);
        const int PaneType = 50033;
        const int TextType = 50020;
        const int SelectionItemPattern = 10010;

        /// <summary>Zoom's Polls window (a window of Zoom's own with "poll" in its title) or a pane of the meeting window named so.
        /// Windows of other programs with "poll" in their title (an editor, a browser tab) never count.</summary>
        static El FindPollPanel(List<WinInfo> windows, WinInfo meeting)
        {
            foreach (var w in windows)
                if (w.Visible && w.Area > 0 && w.Class != MeetingClass && PollWord.IsMatch(w.Title)) return Uia.FromHandle(w.Handle);
            if (meeting != null)
            {
                foreach (var pane in Uia.Descendants(Uia.FromHandle(meeting.Handle), PaneType))
                    if (PollWord.IsMatch(pane.Name)) return pane;
            }
            return null;
        }

        static El FindPollsButton(WinInfo meeting)
        {
            foreach (var button in Uia.Descendants(Uia.FromHandle(meeting.Handle), Uia.ButtonType))
                if (PollsButtonName.IsMatch(button.Name)) return button;
            var toolbar = ToolbarOf(meeting);
            if (toolbar != null)
                foreach (var button in Uia.Descendants(toolbar, Uia.ButtonType))
                    if (PollsButtonName.IsMatch(button.Name)) return button;
            return null;
        }

        static bool TrySelect(El element)
        {
            try
            {
                var pattern = element.Raw.GetCurrentPattern(SelectionItemPattern) as IUIAutomationSelectionItemPattern;
                if (pattern == null) return false;
                pattern.Select();
                return true;
            }
            catch (COMException) { return false; }
        }

        /// <summary>Starts the first poll: opens Zoom's Polls panel through its toolbar button (never when it is open already: that
        /// would close it), selects the first poll and presses Launch. Waits up to "timeoutMs" for the meeting window, the button
        /// and the poll list to be there. Replies launched = true, or alreadyRunning = true when an End poll button shows. With
        /// "hide" the Polls window is then minimized the Windows way (see TuckPollWindow): out of the way, but still readable.</summary>
        static Dictionary<string, object> LaunchPoll(Dictionary<string, object> request)
        {
            var deadline = DateTime.UtcNow.AddMilliseconds(GetInt(request, "timeoutMs", 30000));
            string lastError = "meeting-not-found";
            string detail = null;
            bool clicked = false;
            bool reloaded = false;
            DateTime noLaunchSince = DateTime.MinValue;
            while (DateTime.UtcNow < deadline)
            {
                var windows = ZoomWindows();
                var meeting = FindMeetingWindow(windows);
                if (meeting == null) { lastError = "meeting-not-found"; Thread.Sleep(1500); continue; }

                var panel = FindPollPanel(windows, meeting);
                if (panel == null && !clicked)
                {
                    var button = FindPollsButton(meeting);
                    if (button == null) { lastError = "polls-button-not-found"; Thread.Sleep(1500); continue; }
                    if (!Uia.Press(button)) throw new ZoomError("polls-button-not-invokable");
                    clicked = true;
                    for (int i = 0; i < 12 && panel == null; i++)
                    {
                        Thread.Sleep(500);
                        windows = ZoomWindows();
                        panel = FindPollPanel(windows, meeting);
                    }
                }

                // Polls embedded in the meeting window: only real "launch" buttons count there, so unrelated toolbar buttons such as
                // "Start video" can never be pressed by mistake.
                El root = panel;
                var launchName = LaunchName;
                if (root == null)
                {
                    if (!clicked) { Thread.Sleep(1000); continue; }
                    root = Uia.FromHandle(meeting.Handle);
                    launchName = LaunchOnlyName;
                }

                foreach (var b in Uia.Descendants(root, Uia.ButtonType))
                    if (EndPollName.IsMatch(b.Name))
                    {
                        if (GetBool(request, "hide")) TuckPollWindow();
                        return new Dictionary<string, object> { { "alreadyRunning", true }, { "hidden", GetBool(request, "hide") } };
                    }

                if (panel != null)
                {
                    var items = Uia.Descendants(root, Uia.ListItemType);
                    if (items.Count == 0) items = Uia.Descendants(root, TextType);
                    if (items.Count > 0)
                    {
                        TrySelect(items[0]);
                        Thread.Sleep(600);
                    }
                }

                var buttons = Uia.Descendants(root, Uia.ButtonType);
                bool dryRun = GetBool(request, "dryRun");
                foreach (var b in buttons)
                {
                    if (!launchName.IsMatch(b.Name)) continue;
                    if (dryRun) return new Dictionary<string, object> { { "dryRun", true }, { "wouldPress", b.Name }, { "panelFound", panel != null } };
                    if (Uia.Press(b))
                    {
                        // "hide": the Polls window is minimized the Windows way (still readable) once the poll has started
                        bool hidden = false;
                        if (GetBool(request, "hide")) { Thread.Sleep(900); hidden = TuckPollWindow(); }
                        return new Dictionary<string, object> { { "launched", true }, { "hidden", hidden } };
                    }
                }
                lastError = "launch-button-not-found";
                var seen = new List<string>();
                foreach (var b in buttons)
                    if (b.Name.Length > 0 && seen.Count < 12) seen.Add(b.Name.Length > 30 ? b.Name.Substring(0, 30) : b.Name);
                detail = string.Join("; ", seen.ToArray());

                // The panel is open but holds no poll to launch after 12 s (its list was still loading): closing and reopening it
                // makes Zoom load the list again, once.
                if (noLaunchSince == DateTime.MinValue) noLaunchSince = DateTime.UtcNow;
                else if (panel != null && !reloaded && (DateTime.UtcNow - noLaunchSince).TotalSeconds > 12)
                {
                    reloaded = true;
                    var again = FindPollsButton(meeting);
                    if (again != null)
                    {
                        Uia.Press(again);
                        Thread.Sleep(1500);
                        again = FindPollsButton(meeting);
                        if (again != null) Uia.Press(again);
                        Thread.Sleep(2500);
                    }
                }
                Thread.Sleep(1500);
            }
            var reply = new Dictionary<string, object> { { "error", lastError } };
            if (detail != null) reply["detail"] = detail;
            return reply;
        }

        // --- Poll attendance -------------------------------------------------

        static readonly Regex PollParticipated = new Regex(@"(\d+)\s+of\s+(\d+).*participated", RegexOptions.IgnoreCase);
        static readonly Regex PollVotes = new Regex(@"\((\d+)/(\d+)\)");
        static readonly Regex FirstNumber = new Regex(@"(\d+)");

        sealed class PollTally
        {
            public bool Found;
            public long Attendance;
            public int Responded;
            public int Total;
            public List<int> Used = new List<int>();
        }

        static int ToInt(string digits)
        {
            int value;
            return int.TryParse(digits, out value) ? value : 0;
        }

        /// <summary>The attendance poll's results: "X of Y participated" and, for every answer, a text with its number followed by a text
        /// with the votes "(votes/total)". The attendance is each answer's number times its votes, added up. "Used" lists the texts
        /// that fed the sum, to read again after a moment.</summary>
        static PollTally TallyPoll(List<string> texts)
        {
            var tally = new PollTally();
            int responded = 0, total = 0;
            foreach (var text in texts)
            {
                var m = PollParticipated.Match(text);
                if (!m.Success) continue;
                responded = ToInt(m.Groups[1].Value);
                total = ToInt(m.Groups[2].Value);
                break;
            }
            for (int i = 1; i < texts.Count; i++)
            {
                var m = PollVotes.Match(texts[i]);
                if (!m.Success) continue;
                int votes = ToInt(m.Groups[1].Value);
                int all = ToInt(m.Groups[2].Value);
                if (all > total) total = all;
                if (responded == 0) responded = all;
                var number = FirstNumber.Match(texts[i - 1]);
                int answer = number.Success ? ToInt(number.Groups[1].Value) : 0;
                if (votes > 0 && answer > 0)
                {
                    tally.Attendance += (long)answer * votes;
                    tally.Found = true;
                    tally.Used.Add(i);
                    tally.Used.Add(i - 1);
                }
            }
            tally.Responded = responded;
            tally.Total = total;
            return tally;
        }

        static List<El> PollTexts(El panel)
        {
            var kept = new List<El>();
            foreach (var item in Uia.Descendants(panel, TextType))
                if (item.Name.Length > 0) kept.Add(item);
            return kept;
        }

        static List<string> Names(List<El> items)
        {
            var names = new List<string>();
            foreach (var item in items) names.Add(item.Name);
            return names;
        }

        sealed class PollOpen
        {
            public bool Opened;
            public IntPtr Previous = IntPtr.Zero;
        }

        static readonly Regex MinimizeName = new Regex(@"^\s*minimi[sz]e\s*$", RegexOptions.IgnoreCase);

        /// <summary>Gives back what opening the Polls panel changed: puts the Polls window away with a real (Windows) minimize, which keeps
        /// it readable, and hands the focus back to the window the user was in. (Zoom's own Minimize button hides the window instead, so
        /// it cannot be read again without opening it.) The toolbar button cannot do this: while the window shows it only brings it to the
        /// front. A panel docked in the meeting window is closed with that toolbar button. Zoom sometimes shows a window again a moment
        /// after it was hidden, so it counts as put away only when it was gone on two checks 0.8 s apart.
        /// Returns whether it was put away.</summary>
        static bool ClosePolls(PollOpen session)
        {
            int clean = 0;
            bool dockedPressed = false;
            try
            {
                for (int round = 0; round < 6 && clean < 2; round++)
                {
                    var windows = ZoomWindows();
                    WinInfo pollWindow = null;
                    foreach (var w in windows)
                        if (w.Visible && !w.Iconic && w.Area > 0 && w.Class != MeetingClass && PollWord.IsMatch(w.Title)) { pollWindow = w; break; }
                    if (pollWindow != null)
                    {
                        clean = 0;
                        // A real minimize, not Zoom's own Minimize button: that button hides the window, and a hidden window cannot be read,
                        // so every later read had to open it again. A minimized window stays readable.
                        Native.ShowWindow(pollWindow.Handle, 7);   // SW_SHOWMINNOACTIVE
                        Thread.Sleep(500);
                        continue;
                    }
                    var meeting = FindMeetingWindow(windows);
                    if (!dockedPressed && meeting != null && FindPollPanel(windows, meeting) != null)
                    {
                        var polls = FindPollsButton(meeting);
                        if (polls != null) { Uia.Press(polls); dockedPressed = true; Thread.Sleep(500); clean = 0; continue; }
                    }
                    clean++;
                    if (clean < 2) Thread.Sleep(800);
                }
            }
            catch (COMException) { }
            try
            {
                if (session.Previous != IntPtr.Zero && Native.GetForegroundWindow() != session.Previous) Native.BringToFront(session.Previous);
            }
            catch (Exception) { }
            return clean >= 2;
        }

        /// <summary>Zoom's Polls window (a window of Zoom's own with "poll" in its title) when it is up, on screen or minimized.
        /// Null when it is closed or hidden by Zoom's own Minimize button (a hidden window is not visible to anybody).</summary>
        static WinInfo FindPollWindow(List<WinInfo> windows)
        {
            foreach (var w in windows)
                if (w.Visible && w.Class != MeetingClass && PollWord.IsMatch(w.Title)) return w;
            return null;
        }

        /// <summary>Minimizes the Polls window the Windows way (SW_SHOWMINNOACTIVE: no focus change). Unlike Zoom's own Minimize button
        /// this keeps the window readable, so the votes can be read without opening it again. False when there was nothing to minimize.</summary>
        static bool TuckPollWindow()
        {
            bool done = false;
            foreach (var w in ZoomWindows())
            {
                if (!w.Visible || w.Iconic || w.Class == MeetingClass || !PollWord.IsMatch(w.Title)) continue;
                Native.ShowWindow(w.Handle, 7);
                done = true;
            }
            return done;
        }

        /// <summary>Hides, shows or reports the Polls window (params: action = hide | show | state; open = with "show", open the Polls panel
        /// through its toolbar button when there is no window). Hide minimizes it the Windows way and show restores it without taking the
        /// focus; either way it stays readable. Replies found (a window exists), hidden (minimized, or gone: hidden by Zoom itself) and
        /// opened.</summary>
        static Dictionary<string, object> PollsWindow(Dictionary<string, object> request)
        {
            var action = (GetString(request, "action") ?? "state").ToLowerInvariant();
            if (action != "hide" && action != "show" && action != "state") throw new ZoomError("invalid-request");
            var reply = new Dictionary<string, object> { { "opened", false } };
            var window = FindPollWindow(ZoomWindows());
            if (window == null && action == "show" && GetBool(request, "open"))
            {
                var windows = ZoomWindows();
                var meeting = FindMeetingWindow(windows);
                if (meeting == null) throw new ZoomError("meeting-not-found");
                var button = FindPollsButton(meeting);
                if (button == null) throw new ZoomError("polls-button-not-found");
                if (!Uia.Press(button)) throw new ZoomError("polls-button-not-invokable");
                reply["opened"] = true;
                for (int i = 0; i < 10 && window == null; i++)
                {
                    Thread.Sleep(400);
                    window = FindPollWindow(ZoomWindows());
                }
            }
            if (window == null)
            {
                reply["found"] = false;
                reply["hidden"] = true;
                return reply;
            }
            if (action == "hide" && !window.Iconic) Native.ShowWindow(window.Handle, 7);
            else if (action == "show" && window.Iconic) Native.ShowWindow(window.Handle, 4);   // SW_SHOWNOACTIVATE
            if (action != "state") Thread.Sleep(200);
            reply["found"] = true;
            reply["hidden"] = Native.IsIconic(window.Handle);
            return reply;
        }

        /// <summary>Reads the poll results (params: open = open the Polls panel through its toolbar button when it is closed, then put it
        /// away again and give the focus back; settleMs). Zoom hides the panel by itself when another window is clicked, so a read without
        /// "open" only sees it while it is up. Replies found, attendance, responded, total, state, opened, closed (opened and put away).</summary>
        static Dictionary<string, object> PollAttendance(Dictionary<string, object> request)
        {
            var session = new PollOpen();
            bool restored = false;
            try
            {
                var reply = PollAttendanceRead(request, GetBool(request, "open"), session);
                reply["opened"] = session.Opened;
                if (session.Opened)
                {
                    restored = true;
                    reply["closed"] = ClosePolls(session);
                }
                return reply;
            }
            finally
            {
                if (session.Opened && !restored) ClosePolls(session);
            }
        }

        /// <summary>Reads the poll results without touching anything (unless "open"): the Polls panel (its own window, or a pane of the meeting window)
        /// holds the texts. Without such a panel the whole meeting window is searched, as the built-in reader does, and "state" says
        /// so (panel-not-found). An empty meeting window with too few elements is a reader gone blind: the UI Automation connection
        /// is recreated and the read repeated once. A tally whose texts may still be one step behind a fresh vote is read again
        /// after "settleMs" (default 700), from the texts that fed it.</summary>
        static Dictionary<string, object> PollAttendanceRead(Dictionary<string, object> request, bool open, PollOpen session)
        {
            var reply = new Dictionary<string, object>();
            for (int attempt = 0; attempt < 2; attempt++)
            {
                var windows = ZoomWindows();
                var meeting = FindMeetingWindow(windows);
                var panel = FindPollPanel(windows, meeting);
                if (panel == null && open && !session.Opened && meeting != null)
                {
                    var polls = FindPollsButton(meeting);
                    if (polls != null)
                    {
                        session.Previous = Native.GetForegroundWindow();
                        if (Uia.Press(polls))
                        {
                            session.Opened = true;
                            for (int i = 0; i < 12 && panel == null; i++)
                            {
                                Thread.Sleep(400);
                                windows = ZoomWindows();
                                panel = FindPollPanel(windows, meeting);
                            }
                        }
                    }
                }
                string state = "panel-found";
                if (panel == null)
                {
                    if (meeting == null) throw new ZoomError("meeting-not-found");
                    panel = Uia.FromHandle(meeting.Handle);
                    state = "panel-not-found";
                }

                var items = PollTexts(panel);
                var texts = Names(items);
                var tally = TallyPoll(texts);
                // A panel that has just been opened fills in its results a moment later
                if (session.Opened && state == "panel-found")
                {
                    for (int i = 0; i < 6 && !tally.Found; i++)
                    {
                        Thread.Sleep(500);
                        items = PollTexts(panel);
                        texts = Names(items);
                        tally = TallyPoll(texts);
                    }
                }
                if (state == "panel-not-found" && !tally.Found)
                {
                    int elements = -1;
                    try { elements = Uia.CountDescendants(panel); }
                    catch (COMException) { }
                    reply["elements"] = elements;
                    if (elements < MeetingMinElements)
                    {
                        reply["blind"] = true;
                        if (attempt == 0)
                        {
                            Log("poll-attendance: window " + Hex(meeting.Handle) + " shows " + elements + " elements, recreating the UI Automation connection");
                            Uia.Reset();
                            Thread.Sleep(300);
                            continue;
                        }
                        reply["state"] = state;
                        reply["found"] = false;
                        reply["error"] = "unreadable";
                        return reply;
                    }
                }
                if (attempt > 0) reply["recovered"] = true;

                if (tally.Found && tally.Used.Count > 0)
                {
                    Thread.Sleep(Math.Max(0, Math.Min(3000, GetInt(request, "settleMs", 700))));
                    var seen = new HashSet<int>();
                    foreach (int index in tally.Used)
                    {
                        if (!seen.Add(index)) continue;
                        try { texts[index] = items[index].Raw.CurrentName ?? texts[index]; }
                        catch (COMException) { }
                    }
                    var again = TallyPoll(texts);
                    if (again.Found) tally = again;
                }

                reply["found"] = tally.Found;
                reply["state"] = state;
                reply["texts"] = texts.Count;
                if (tally.Found)
                {
                    reply["attendance"] = tally.Attendance;
                    reply["responded"] = tally.Responded;
                    reply["total"] = tally.Total;
                }
                return reply;
            }
            return reply;
        }

        // --- Waiting room ----------------------------------------------------

        static readonly Regex WaitingName = new Regex(@"^(.+),\s*Press Space to admit$", RegexOptions.IgnoreCase);
        static readonly Regex NormRole = new Regex(@"\s*\((host|co-host|guest|phone|ipad|iphone)\)\s*$");
        static readonly Regex NormDevice = new Regex(@"\s*-\s*(iphone|ipad|android|phone)\s*$");
        static readonly Regex AdmitButton = new Regex(@"^\s*Admit\s*$", RegexOptions.IgnoreCase);

        /// <summary>The same normalisation the app uses for its list of known guests (Get-NormalizedZoomName): keep in sync.</summary>
        static string Normalize(string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return "";
            var x = name.Trim().ToLowerInvariant();
            x = NormRole.Replace(x, "");
            x = NormDevice.Replace(x, "");
            x = Regex.Replace(x, @"\s+", " ");
            return x.Trim();
        }

        static List<string> GetStringList(Dictionary<string, object> request, string key)
        {
            var list = new List<string>();
            object value;
            if (!request.TryGetValue(key, out value) || value == null) return list;
            var items = value as System.Collections.IEnumerable;
            if (items == null || value is string) throw new ZoomError("invalid-request");
            foreach (var item in items) if (item != null) list.Add(item.ToString());
            return list;
        }

        static bool HasKeyboardFocus(El element)
        {
            try { return element.Raw.CurrentHasKeyboardFocus != 0; }
            catch (COMException) { return false; }
        }

        /// <summary>Whether the row no longer says "Press Space to admit": it was admitted, or its element is gone.</summary>
        static bool WaitRowGone(El row, int timeoutMs)
        {
            var deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
            while (true)
            {
                try { if (!WaitRow.IsMatch(row.Raw.CurrentName ?? "")) return true; }
                catch (COMException) { return true; }
                if (DateTime.UtcNow >= deadline) return false;
                Thread.Sleep(200);
            }
        }

        /// <summary>Admits one waiting guest: through an "Admit" button inside their own row when there is one (never "Admit all"), else
        /// by selecting the row, which gives it the keyboard focus (Zoom comes forward), and pressing Space as the row's name says. The key
        /// is only pressed while the row really has the focus and no Ctrl, Shift or Alt is held, so it can never reach another window.
        /// Returns null when the guest is in, else why not.</summary>
        static string AdmitRow(WinInfo host, Row row, ref IntPtr previous, ref bool tookFocus)
        {
            var element = row.Element;
            TrySelect(element);
            foreach (var button in Uia.Descendants(element, Uia.ButtonType))
                if (AdmitButton.IsMatch(button.Name) && Uia.Press(button) && WaitRowGone(element, 2000)) return null;

            for (int attempt = 0; attempt < 2; attempt++)
            {
                if (!HasKeyboardFocus(element))
                {
                    if (!tookFocus) previous = Native.GetForegroundWindow();
                    tookFocus = true;
                    Native.BringToFront(host.Handle);
                    Thread.Sleep(350);
                    TrySelect(element);
                    Thread.Sleep(150);
                }
                if (!HasKeyboardFocus(element)) continue;
                if (Native.ModifierHeld()) return "a Ctrl, Shift or Alt key is held down";
                Native.TapKey(0x20);
                if (WaitRowGone(element, 1500)) return null;
            }
            return HasKeyboardFocus(element) ? "the row is still in the waiting room after 2 tries" : "the row did not get the keyboard focus";
        }

        /// <summary>Reads the waiting room and admits the known guests in it. "admit" = normalised names that may be admitted,
        /// "cooldown" = normalised names tried a moment ago (left alone for now), "dryRun" = read only.</summary>
        static Dictionary<string, object> WaitingRoom(Dictionary<string, object> request)
        {
            var host = FindHost(ZoomWindows());
            if (host == null) throw new ZoomError("meeting-not-found");
            var admitNames = new HashSet<string>(GetStringList(request, "admit"));
            var cooldown = new HashSet<string>(GetStringList(request, "cooldown"));
            bool dryRun = GetBool(request, "dryRun");

            var meta = new Dictionary<string, object>();
            var rows = ReadRows(host, null, meta);
            var reply = new Dictionary<string, object>(meta);
            var headers = new List<object>();
            foreach (var header in lastHeaders) headers.Add(header);
            var waiting = new List<object>();
            var admitted = new List<object>();
            var attempted = new List<object>();
            var failures = new List<object>();
            IntPtr previous = IntPtr.Zero;
            bool tookFocus = false;
            foreach (var row in rows)
            {
                if (row.Section != "waiting") continue;
                var match = WaitingName.Match(row.Text);
                var person = match.Success ? match.Groups[1].Value : row.Name;
                var normal = Normalize(person);
                if (dryRun || !admitNames.Contains(normal) || cooldown.Contains(normal))
                {
                    waiting.Add(person);
                    continue;
                }
                attempted.Add(person);
                string error;
                try { error = AdmitRow(host, row, ref previous, ref tookFocus); }
                catch (COMException e) { error = "Zoom's list changed while admitting (" + e.Message + ")"; }
                if (error == null) admitted.Add(person);
                else
                {
                    failures.Add(new Dictionary<string, object> { { "error", error }, { "name", person } });
                    waiting.Add(person);
                }
            }
            // Give the window the user was working in back, once for the whole batch
            if (tookFocus && previous != IntPtr.Zero) Native.SetForegroundWindow(previous);
            reply["admitted"] = admitted;
            reply["attempted"] = attempted;
            reply["failures"] = failures;
            reply["headers"] = headers;
            reply["rows"] = rows.Count;
            reply["waiting"] = waiting;
            reply["host"] = Describe(host);
            if (meta.ContainsKey("blind") && !meta.ContainsKey("recovered")) reply["error"] = "unreadable";
            return reply;
        }

        // --- Microphone and camera buttons -----------------------------------

        static readonly Regex AltA = new Regex(@"(?<![\w+])Alt\+A(?![\w+])");
        static readonly Regex AltV = new Regex(@"(?<![\w+])Alt\+V(?![\w+])");

        /// <summary>Presses Zoom's microphone or camera toolbar button (the one whose name carries Zoom's Alt+A or Alt+V): no keys, no
        /// focus taken, which is what the keyboard shortcut needed. "want" (on | off) presses only when the own tile or row says the
        /// state is not that yet; without it the button is simply toggled. Zoom brings its window forward when a button is pressed: the
        /// window the user was working in gets the focus back.</summary>
        static Dictionary<string, object> PressButton(Dictionary<string, object> request)
        {
            var what = (GetString(request, "what") ?? "").ToLowerInvariant();
            Regex hotkey;
            if (what == "mic") hotkey = AltA;
            else if (what == "camera") hotkey = AltV;
            else throw new ZoomError("invalid-request");
            var want = (GetString(request, "want") ?? "").ToLowerInvariant();
            var windows = ZoomWindows();
            var meeting = FindMeetingWindow(windows);
            if (meeting == null) throw new ZoomError("meeting-not-found");
            var reply = new Dictionary<string, object>();

            if (want == "on" || want == "off")
            {
                int elements;
                string windowClass;
                El own = null;
                try { own = FindOwn(windows, meeting, GetString(request, "name"), out elements, out windowClass); }
                catch (COMException) { }
                if (own != null)
                {
                    bool? state = null;
                    if (what == "mic")
                    {
                        if (own.Name.IndexOf("unmuted", StringComparison.OrdinalIgnoreCase) >= 0) state = true;
                        else if (own.Name.IndexOf("muted", StringComparison.OrdinalIgnoreCase) >= 0) state = false;
                    }
                    else
                    {
                        if (own.Name.IndexOf("video off", StringComparison.OrdinalIgnoreCase) >= 0 ||
                            own.Name.IndexOf("no video", StringComparison.OrdinalIgnoreCase) >= 0) state = false;
                        else if (own.Name.IndexOf("video on", StringComparison.OrdinalIgnoreCase) >= 0) state = true;
                    }
                    if (state.HasValue && state.Value == (want == "on"))
                    {
                        reply["already"] = true;
                        reply["pressed"] = false;
                        return reply;
                    }
                }
            }

            var toolbar = ToolbarOf(meeting);
            if (toolbar == null) throw new ZoomError("toolbar-not-found");
            El found = null;
            foreach (var button in Uia.Descendants(toolbar, Uia.ButtonType))
                if (hotkey.IsMatch(button.Name)) { found = button; break; }
            if (found == null) throw new ZoomError("button-not-found");

            var previous = Native.GetForegroundWindow();
            if (!Uia.Press(found)) throw new ZoomError("button-not-invokable");
            Thread.Sleep(300);
            var after = Native.GetForegroundWindow();
            if (previous != IntPtr.Zero && after != previous)
            {
                uint pid;
                Native.GetWindowThreadProcessId(after, out pid);
                uint previousPid;
                Native.GetWindowThreadProcessId(previous, out previousPid);
                var zoomPids = ZoomPids();
                if (zoomPids.Contains(pid) && !zoomPids.Contains(previousPid)) Native.SetForegroundWindow(previous);
            }
            reply["pressed"] = true;
            reply["button"] = found.Name;
            return reply;
        }

        // --- Commands --------------------------------------------------------

        static Dictionary<string, object> Ping()
        {
            var windows = ZoomWindows();
            int meeting = 0;
            foreach (var w in windows) if (w.Class == MeetingClass && w.Visible) meeting++;
            return new Dictionary<string, object>
            {
                { "helperVersion", Version }, { "meetingWindows", meeting }, { "pid", Process.GetCurrentProcess().Id },
                { "protocol", ProtocolVersion }, { "zoomRunning", ZoomPids().Count > 0 }, { "zoomVersion", ZoomVersion() },
            };
        }

        static string ZoomVersion()
        {
            foreach (var process in Process.GetProcessesByName("Zoom"))
            {
                try
                {
                    var module = process.MainModule;
                    var version = module == null ? null : module.FileVersionInfo.FileVersion;
                    if (!string.IsNullOrEmpty(version)) return version;
                }
                catch (Exception) { }
                finally { process.Dispose(); }
            }
            return null;
        }

        static Dictionary<string, object> Windows(Dictionary<string, object> request)
        {
            bool all = GetBool(request, "all");
            var list = new List<object>();
            foreach (var w in ZoomWindows())
                if (all || (w.Visible && w.Area > 0)) list.Add(Describe(w));
            return new Dictionary<string, object> { { "windows", list } };
        }

        static Dictionary<string, object> Diagnose()
        {
            var windows = ZoomWindows();
            var entries = new List<object>();
            foreach (var w in windows)
            {
                if (w.Class != MeetingClass && w.Class != PoppedOutPanelClass && w.Class != ShareToolbarClass &&
                    w.Class != FloatVideoClass && w.Class != HomeClass) continue;
                // Zoom keeps many hidden floating windows around; only the meeting, list and home windows matter hidden
                if (!w.Visible && w.Class != MeetingClass && w.Class != PoppedOutPanelClass && w.Class != HomeClass) continue;
                var entry = Describe(w);
                entry["toolbar"] = w.Class == MeetingClass && HasChild(w.Handle, ControlPanelClass);
                var watch = Stopwatch.StartNew();
                try { entry["elements"] = Uia.CountDescendants(Uia.FromHandle(w.Handle)); }
                catch (COMException error) { entry["elements"] = -1; entry["readError"] = error.Message; }
                entry["readMs"] = watch.ElapsedMilliseconds;
                entries.Add(entry);
            }

            var host = FindHost(windows);
            var reply = new Dictionary<string, object>
            {
                { "windows", entries }, { "zoomRunning", ZoomPids().Count > 0 }, { "minElements", MeetingMinElements },
            };
            if (host == null)
            {
                reply["state"] = "no-meeting";
                return reply;
            }
            reply["host"] = Describe(host);
            int elements = Uia.CountDescendants(Uia.FromHandle(host.Handle));
            reply["elements"] = elements;
            if (elements >= MinElements(host))
            {
                reply["state"] = "ready";
                return reply;
            }
            // Unreadable: recreate the connection and look again, which is all a blind reader needs.
            Uia.Reset();
            handsList = null;
            Thread.Sleep(300);
            elements = Uia.CountDescendants(Uia.FromHandle(host.Handle));
            reply["elementsAfterReset"] = elements;
            reply["state"] = elements >= MinElements(host) ? "recovered" : "unreadable";
            return reply;
        }

        static Dictionary<string, object> Dump(Dictionary<string, object> request)
        {
            IntPtr handle = IntPtr.Zero;
            var text = GetString(request, "handle");
            if (!string.IsNullOrEmpty(text))
            {
                try { handle = new IntPtr(Convert.ToInt64(text.StartsWith("0x") ? text.Substring(2) : text, 16)); }
                catch (FormatException) { throw new ZoomError("invalid-request"); }
            }
            else
            {
                var host = FindHost(ZoomWindows());
                if (host == null) throw new ZoomError("meeting-not-found");
                handle = host.Handle;
            }
            int max = GetInt(request, "max", 200);
            var list = new List<object>();
            var all = Uia.Descendants(Uia.FromHandle(handle), 0);
            foreach (var el in all)
            {
                if (list.Count >= max) break;
                var name = el.Name.Length > 100 ? el.Name.Substring(0, 100) : el.Name;
                list.Add(new Dictionary<string, object>
                {
                    { "class", el.ClassName }, { "name", name }, { "type", el.ControlType },
                    { "x", el.Rect.left }, { "y", el.Rect.top },
                    { "w", el.Rect.right - el.Rect.left }, { "h", el.Rect.bottom - el.Rect.top },
                });
            }
            return new Dictionary<string, object> { { "count", all.Count }, { "elements", list }, { "handle", Hex(handle) } };
        }

        // --- Requests --------------------------------------------------------

        static string GetString(Dictionary<string, object> request, string key)
        {
            object value;
            return request.TryGetValue(key, out value) && value != null ? value.ToString() : null;
        }

        static bool GetBool(Dictionary<string, object> request, string key)
        {
            object value;
            return request.TryGetValue(key, out value) && value is bool && (bool)value;
        }

        static int GetInt(Dictionary<string, object> request, string key, int fallback)
        {
            object value;
            if (!request.TryGetValue(key, out value) || value == null) return fallback;
            try { return Convert.ToInt32(value); }
            catch (Exception) { throw new ZoomError("invalid-request"); }
        }

        public static bool Stop;

        static Dictionary<string, object> Handle(Dictionary<string, object> request)
        {
            switch (GetString(request, "type"))
            {
                case "ping": return Ping();
                case "windows": return Windows(request);
                case "diagnose": return Diagnose();
                case "participants": return Participants(request, false);
                case "raised-hands": return Participants(request, true);
                case "own-status": return OwnStatus(request);
                case "open-participants": return OpenParticipants(request);
                case "launch-poll": return LaunchPoll(request);
                case "polls-window": return PollsWindow(request);
                case "waiting-room": return WaitingRoom(request);
                case "poll-attendance": return PollAttendance(request);
                case "press-button": return PressButton(request);
                case "toggle-participants": // test aid: presses the Participants button once (closes an open panel)
                    {
                        var host = FindHost(ZoomWindows());
                        if (host == null) throw new ZoomError("meeting-not-found");
                        var button = FindParticipantsButton(host);
                        if (button == null) throw new ZoomError("participants-button-not-found");
                        if (!Uia.Press(button)) throw new ZoomError("participants-button-not-invokable");
                        return new Dictionary<string, object> { { "button", button.Name } };
                    }
                case "dump": return Dump(request);
                case "reset":
                    Uia.Reset();
                    handsList = null;
                    return new Dictionary<string, object>();
                case "sleep":
                    Thread.Sleep(GetInt(request, "ms", 1000));
                    return new Dictionary<string, object>();
                case "shutdown":
                    Stop = true;
                    return new Dictionary<string, object>();
                default: throw new ZoomError("unknown-command");
            }
        }

        /// <summary>One request line in, one reply line out.</summary>
        public static string HandleLine(string line)
        {
            var json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 20 };
            object id = null;
            line = (line ?? "").TrimStart('\uFEFF');
            var watch = Stopwatch.StartNew();
            Dictionary<string, object> reply;
            try
            {
                var request = json.DeserializeObject(line) as Dictionary<string, object>;
                if (request == null) throw new ZoomError("invalid-request");
                request.TryGetValue("id", out id);
                reply = Handle(request);
                if (!reply.ContainsKey("error")) reply["ok"] = true;
                else reply["ok"] = false;
            }
            catch (ZoomError error)
            {
                reply = new Dictionary<string, object> { { "error", error.Message }, { "ok", false } };
            }
            catch (ArgumentException)
            {
                reply = new Dictionary<string, object> { { "error", "invalid-request" }, { "ok", false } };
            }
            catch (InvalidOperationException)
            {
                reply = new Dictionary<string, object> { { "error", "invalid-request" }, { "ok", false } };
            }
            catch (Exception error)
            {
                Log("error: " + error);
                reply = new Dictionary<string, object>
                {
                    { "detail", error.GetType().Name + ": " + error.Message }, { "error", "unexpected" }, { "ok", false },
                };
            }
            reply["elapsedMs"] = watch.ElapsedMilliseconds;
            reply["id"] = id;
            return json.Serialize(reply);
        }
    }

    public static class Program
    {
        public static void SetUp()
        {
            // Real (physical) coordinates, so window sizes are right on mixed-DPI multi-monitor setups.
            Native.SetProcessDpiAwarenessContext(new IntPtr(-4));
        }

        public static void Run()
        {
            SetUp();
            var json = new JavaScriptSerializer();
            Console.Out.WriteLine(json.Serialize(new Dictionary<string, object>
            {
                { "helperVersion", Helper.Version }, { "ready", true }, { "version", Helper.ProtocolVersion },
            }));
            Console.Out.Flush();
            string line;
            while (!Helper.Stop && (line = Console.In.ReadLine()) != null)
            {
                if (line.Trim().Length == 0) continue;
                Console.Out.WriteLine(Helper.HandleLine(line));
                Console.Out.Flush();
            }
        }
    }
}
'@

try {
    # The native COM UI Automation API is described by a type library inside Windows' own UIAutomationCore.dll; .NET turns it
    # into an interop assembly once per Windows version, then reuses it. The compiled helper is kept next to it, per source version.
    $core = Join-Path $env:SystemRoot 'System32\UIAutomationCore.dll'
    $winVersion = ((Get-Item $core).VersionInfo.FileVersion -replace '[^\w.]', '_')
    $folder = Join-Path $CacheDir $winVersion
    $interop = Join-Path $folder 'Interop.UIAutomationClient.dll'
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($csharp))).Replace('-', '').Substring(0, 12).ToLowerInvariant()
    $compiled = Join-Path $folder "JwlZoomHelper.$hash.dll"

    if ($Rebuild -and (Test-Path $CacheDir)) { Remove-Item -Recurse -Force $CacheDir -ErrorAction SilentlyContinue }

    if (-not (Test-Path $interop)) {
        New-Item -ItemType Directory -Force $folder | Out-Null
        Add-Type -TypeDefinition @'
using System;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

public class JwlTypeLibSink : ITypeLibImporterNotifySink
{
    public void ReportEvent(ImporterEventKind kind, int code, string message) { }
    public Assembly ResolveRef(object typeLib) { return null; }
}

public static class JwlTypeLibConverter
{
    [DllImport("oleaut32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void LoadTypeLibEx(string file, int regKind, out ITypeLib typeLib);

    public static void Convert(string typeLibPath, string outputPath)
    {
        ITypeLib typeLib;
        LoadTypeLibEx(typeLibPath, 2 /* REGKIND_NONE */, out typeLib);
        var builder = new TypeLibConverter().ConvertTypeLibToAssembly(
            typeLib, outputPath, TypeLibImporterFlags.None, new JwlTypeLibSink(),
            null, null, "Interop.UIAutomationClient", null);
        builder.Save(System.IO.Path.GetFileName(outputPath));
    }
}
'@
        # Generated under its final file name in a folder of its own, then moved, so two helpers starting at once can't see half a file.
        $staging = Join-Path $CacheDir "staging-$PID"
        New-Item -ItemType Directory -Force $staging | Out-Null
        Push-Location $staging   # AssemblyBuilder.Save writes to the current directory
        try { [JwlTypeLibConverter]::Convert($core, (Join-Path $staging 'Interop.UIAutomationClient.dll')) }
        finally { Pop-Location }
        Move-Item -Force (Join-Path $staging 'Interop.UIAutomationClient.dll') $interop -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $staging -ErrorAction SilentlyContinue
        if (-not (Test-Path $interop)) { throw "Could not save $interop" }
    }
    [Reflection.Assembly]::LoadFrom($interop) | Out-Null

    $loaded = $false
    if (-not (Test-Path $compiled)) {
        $staging = Join-Path $CacheDir "staging-$PID"
        New-Item -ItemType Directory -Force $staging | Out-Null
        try {
            Add-Type -TypeDefinition $csharp -ReferencedAssemblies $interop, 'System.Web.Extensions' -OutputAssembly (Join-Path $staging 'JwlZoomHelper.dll') -OutputType Library
            Move-Item -Force (Join-Path $staging 'JwlZoomHelper.dll') $compiled -ErrorAction SilentlyContinue
        }
        catch { [Console]::Error.WriteLine("zoom helper: could not keep the compiled helper ($_), compiling in memory") }
        finally { Remove-Item -Recurse -Force $staging -ErrorAction SilentlyContinue }
    }
    if (Test-Path $compiled) {
        try { [Reflection.Assembly]::LoadFrom($compiled) | Out-Null; $loaded = $true }
        catch { [Console]::Error.WriteLine("zoom helper: could not load the compiled helper ($_), compiling in memory") }
    }
    if (-not $loaded -and -not ('JwlZoom.Program' -as [type])) {
        Add-Type -TypeDefinition $csharp -ReferencedAssemblies $interop, 'System.Web.Extensions'
    }
}
catch {
    $reason = if (Test-BlockedByAppControl $_.Exception) { 'helper-blocked' } else { 'helper-not-compiled' }
    Write-StartupFailure $reason "$_"
    exit 1
}

if ($Request) {
    [JwlZoom.Program]::SetUp()
    [Console]::Out.WriteLine([JwlZoom.Helper]::HandleLine($Request))
    exit 0
}
[JwlZoom.Program]::Run()
