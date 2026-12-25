// Compiled once per machine (see Pty.ps1) and cached.
//
//   VtRenderer  turns a recorded terminal stream into the text a terminal would show.
//   LazyVariable  the variable that holds the last output, worked out when read.
//   ConPtyHost  Windows only: runs a child shell inside a pseudoconsole, relays
//               keyboard and screen, and writes everything the child displays to a log.

using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.IO;
using System.Management.Automation;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace ClipOut
{
    /// <summary>
    /// A variable whose value is worked out when it is read (the last output, as lines).
    /// Assigning to it does nothing.
    /// </summary>
    public sealed class LazyVariable : PSVariable
    {
        private readonly ScriptBlock getter;

        public LazyVariable(string name, ScriptBlock getter) : base(name, null, ScopedItemOptions.None)
        {
            this.getter = getter;
            Description = "ClipOut: what the last command displayed, as lines of text";
        }

        public override object Value
        {
            get
            {
                try
                {
                    Collection<PSObject> r = getter.Invoke();
                    if (r == null || r.Count == 0) return null;
                    if (r.Count == 1) return r[0] == null ? null : r[0].BaseObject;
                    object[] all = new object[r.Count];
                    for (int i = 0; i < all.Length; i++) all[i] = r[i] == null ? null : r[i].BaseObject;
                    return all;
                }
                catch { return null; }
            }
            set { }
        }
    }

    public static class VtRenderer
    {
        private sealed class Row
        {
            public readonly List<string> Cells = new List<string>();   // null = blank, "" = right half of a wide character
            public bool Wrapped;                                        // continues on the next row (no line break)
        }

        /// <summary>
        /// Replays <paramref name="data"/> on a virtual screen and returns the lines written
        /// from the starting cursor row onwards, with soft-wrapped rows joined again.
        /// </summary>
        public static string[] Render(byte[] data, int cols, int rows, int startRow)
        {
            if (cols < 2) cols = 80;
            if (rows < 1) rows = 24;
            if (startRow < 0) startRow = 0;
            if (startRow > rows - 1) startRow = rows - 1;

            string text = Encoding.UTF8.GetString(data ?? new byte[0]);
            var lines = new List<Row>();
            for (int i = 0; i <= startRow; i++) lines.Add(new Row());

            int top = 0, r = startRow, c = 0, outStart = startRow;
            int savedR = startRow, savedC = 0;
            bool pendingWrap = false, alt = false;
            int n = text.Length;

            Action<int> ensure = idx => { while (lines.Count <= idx) lines.Add(new Row()); };
            Action lineFeed = () =>
            {
                r++;
                if (r > top + rows - 1) top = r - (rows - 1);
                ensure(r);
            };

            for (int i = 0; i < n; i++)
            {
                char ch = text[i];

                if (ch == '\x1b')
                {
                    if (i + 1 >= n) break;
                    char k = text[++i];
                    if (k == '[')
                    {
                        int p = i + 1;
                        while (p < n && text[p] >= 0x20 && text[p] <= 0x3F) p++;       // parameters + intermediates
                        if (p >= n) break;
                        string prm = text.Substring(i + 1, p - (i + 1));
                        char fin = text[p];
                        i = p;
                        bool priv = prm.Length > 0 && (prm[0] == '?' || prm[0] == '>' || prm[0] == '=' || prm[0] == '<');
                        int[] a = ParseParams(priv ? prm.Substring(1) : prm);
                        int a0 = a.Length > 0 ? a[0] : 0, a1 = a.Length > 1 ? a[1] : 0;
                        int cnt = a0 < 1 ? 1 : a0;

                        if (priv)
                        {
                            if (prm[0] == '?' && (fin == 'h' || fin == 'l'))
                            {
                                foreach (int mode in a)
                                {
                                    if (mode != 1049 && mode != 1047 && mode != 47) continue;
                                    if (fin == 'h' && !alt) { alt = true; savedR = r; savedC = c; }
                                    else if (fin == 'l' && alt) { alt = false; r = savedR; c = savedC; pendingWrap = false; }
                                }
                            }
                            continue;
                        }
                        if (alt || fin == 'm') continue;      // full-screen program, or colours

                        switch (fin)
                        {
                            case 'A': r = Math.Max(top, r - cnt); pendingWrap = false; break;
                            case 'B': case 'e': r = Math.Min(top + rows - 1, r + cnt); ensure(r); pendingWrap = false; break;
                            case 'C': case 'a': c = Math.Min(cols - 1, c + cnt); pendingWrap = false; break;
                            case 'D': c = Math.Max(0, c - cnt); pendingWrap = false; break;
                            case 'E': r = Math.Min(top + rows - 1, r + cnt); c = 0; ensure(r); pendingWrap = false; break;
                            case 'F': r = Math.Max(top, r - cnt); c = 0; pendingWrap = false; break;
                            case 'G': case '`': c = Math.Min(cols - 1, cnt - 1); pendingWrap = false; break;
                            case 'd': r = top + Math.Min(rows - 1, cnt - 1); ensure(r); pendingWrap = false; break;
                            case 'H': case 'f':
                                r = top + Math.Min(rows - 1, cnt - 1);
                                c = Math.Min(cols - 1, (a1 < 1 ? 1 : a1) - 1);
                                ensure(r); pendingWrap = false;
                                break;
                            case 'J':
                                if (a0 == 2 || a0 == 3)
                                {
                                    for (int y = top; y < lines.Count; y++) { lines[y].Cells.Clear(); lines[y].Wrapped = false; }
                                    outStart = a0 == 3 ? top : Math.Min(outStart, top);
                                    if (a0 == 3) for (int y = 0; y < top; y++) { lines[y].Cells.Clear(); lines[y].Wrapped = false; }
                                }
                                else if (a0 == 0)
                                {
                                    EraseInLine(lines[r], c, int.MaxValue);
                                    for (int y = r + 1; y < lines.Count; y++) { lines[y].Cells.Clear(); lines[y].Wrapped = false; }
                                }
                                else if (a0 == 1)
                                {
                                    for (int y = top; y < r; y++) { lines[y].Cells.Clear(); lines[y].Wrapped = false; }
                                    EraseInLine(lines[r], 0, c + 1);
                                }
                                break;
                            case 'K':
                                if (a0 == 0) EraseInLine(lines[r], c, int.MaxValue);
                                else if (a0 == 1) EraseInLine(lines[r], 0, c + 1);
                                else { lines[r].Cells.Clear(); }
                                lines[r].Wrapped = false;
                                break;
                            case 'X': EraseInLine(lines[r], c, c + cnt); break;
                            case 'P':
                                for (int q = 0; q < cnt && c < lines[r].Cells.Count; q++) lines[r].Cells.RemoveAt(c);
                                break;
                            case '@':
                                if (c < lines[r].Cells.Count) for (int q = 0; q < cnt; q++) lines[r].Cells.Insert(c, null);
                                break;
                            case 'L':
                                for (int q = 0; q < cnt; q++) lines.Insert(r, new Row());
                                break;
                            case 'M':
                                for (int q = 0; q < cnt && r < lines.Count; q++) lines.RemoveAt(r);
                                ensure(r);
                                break;
                            case 'S':
                                for (int q = 0; q < cnt; q++) { top++; ensure(top + rows - 1); }
                                r = Math.Min(r + cnt, top + rows - 1);
                                break;
                            case 's': savedR = r; savedC = c; break;
                            case 'u': r = Math.Max(top, savedR); c = savedC; ensure(r); pendingWrap = false; break;
                        }
                    }
                    else if (k == ']' || k == 'P' || k == 'X' || k == '^' || k == '_')
                    {
                        // string sequence: ends with BEL (OSC only) or ESC \
                        int p = i + 1;
                        while (p < n)
                        {
                            if (text[p] == '\a' && k == ']') break;
                            if (text[p] == '\x1b' && p + 1 < n && text[p + 1] == '\\') { p++; break; }
                            p++;
                        }
                        i = p;
                    }
                    else if (k == '(' || k == ')' || k == '*' || k == '+' || k == '#' || k == ' ' || k == '%') { i++; }
                    else if (!alt)
                    {
                        if (k == '7') { savedR = r; savedC = c; }
                        else if (k == '8') { r = Math.Max(top, savedR); c = savedC; ensure(r); pendingWrap = false; }
                        else if (k == 'M') { r = Math.Max(top, r - 1); pendingWrap = false; }
                        else if (k == 'D') { lineFeed(); pendingWrap = false; }
                        else if (k == 'E') { lineFeed(); c = 0; pendingWrap = false; }
                    }
                    continue;
                }

                if (alt) continue;

                if (ch == '\r') { c = 0; pendingWrap = false; continue; }
                if (ch == '\n' || ch == '\v' || ch == '\f') { lines[r].Wrapped = false; lineFeed(); pendingWrap = false; continue; }
                if (ch == '\b') { if (c > 0) c--; pendingWrap = false; continue; }
                if (ch == '\t') { c = Math.Min(cols - 1, (c / 8 + 1) * 8); pendingWrap = false; continue; }
                if (ch < 0x20 || ch == 0x7f) continue;

                string el;
                int cp;
                if (char.IsHighSurrogate(ch) && i + 1 < n && char.IsLowSurrogate(text[i + 1]))
                {
                    el = text.Substring(i, 2);
                    cp = char.ConvertToUtf32(ch, text[i + 1]);
                    i++;
                }
                else { el = ch.ToString(); cp = ch; }

                int w = Width(cp, el);
                if (w == 0)
                {
                    // combining mark / joiner: attach to the character before the cursor
                    int at = pendingWrap ? c : c - 1;
                    Row row0 = lines[r];
                    while (at >= 0 && at < row0.Cells.Count && row0.Cells[at] == "") at--;
                    if (at >= 0 && at < row0.Cells.Count && row0.Cells[at] != null) row0.Cells[at] += el;
                    continue;
                }

                if (pendingWrap || c + w > cols)
                {
                    lines[r].Wrapped = true;
                    lineFeed();
                    c = 0;
                    pendingWrap = false;
                }
                Row row = lines[r];
                while (row.Cells.Count < c + w) row.Cells.Add(null);
                row.Cells[c] = el;
                if (w == 2) row.Cells[c + 1] = "";
                c += w;
                if (c >= cols) { c = cols - 1; pendingWrap = true; }
            }

            var result = new List<string>();
            var sb = new StringBuilder();
            for (int y = Math.Min(outStart, lines.Count); y < lines.Count; y++)
            {
                Row row = lines[y];
                foreach (string cell in row.Cells)
                {
                    if (cell == null) sb.Append(' ');
                    else sb.Append(cell);
                }
                if (row.Wrapped && y + 1 < lines.Count)
                {
                    // a soft-wrapped row is exactly `cols` wide; pad so the join keeps inner spaces
                    for (int pad = row.Cells.Count; pad < cols; pad++) sb.Append(' ');
                    continue;
                }
                result.Add(sb.ToString().TrimEnd());
                sb.Clear();
            }
            if (sb.Length > 0) result.Add(sb.ToString().TrimEnd());
            while (result.Count > 0 && result[result.Count - 1].Length == 0) result.RemoveAt(result.Count - 1);
            return result.ToArray();
        }

        private static void EraseInLine(Row row, int from, int to)
        {
            for (int x = from; x < to && x < row.Cells.Count; x++) row.Cells[x] = null;
        }

        private static int[] ParseParams(string s)
        {
            if (s.Length == 0) return new int[0];
            string[] parts = s.Split(';');
            var list = new int[parts.Length];
            for (int i = 0; i < parts.Length; i++)
            {
                int v = 0;
                foreach (char d in parts[i])
                {
                    if (d >= '0' && d <= '9') { if (v < 100000) v = v * 10 + (d - '0'); }
                    else if (d == ':') break;
                }
                list[i] = v;
            }
            return list;
        }

        private static int Width(int cp, string el)
        {
            if (cp == 0x200D || (cp >= 0xFE00 && cp <= 0xFE0F) || cp == 0x200B || cp == 0x200C || cp == 0x2060 || cp == 0xFEFF) return 0;
            UnicodeCategory cat = CharUnicodeInfo.GetUnicodeCategory(el, 0);
            if (cat == UnicodeCategory.NonSpacingMark || cat == UnicodeCategory.EnclosingMark) return 0;
            if ((cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3) ||
                (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60) ||
                (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1F64F) || (cp >= 0x1F900 && cp <= 0x1FAFF) ||
                (cp >= 0x20000 && cp <= 0x3FFFD))
                return 2;
            return 1;
        }

        /// <summary>First index of <paramref name="needle"/> in data[from..to), or -1.</summary>
        public static int IndexOf(byte[] data, byte[] needle, int from, int to)
        {
            if (needle.Length == 0) return -1;
            if (to > data.Length) to = data.Length;
            for (int i = Math.Max(0, from); i <= to - needle.Length; i++)
            {
                int j = 0;
                while (j < needle.Length && data[i + j] == needle[j]) j++;
                if (j == needle.Length) return i;
            }
            return -1;
        }
    }

    public static class ConPtyHost
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct COORD { public short X; public short Y; }

        [StructLayout(LayoutKind.Sequential)]
        private struct SMALL_RECT { public short Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        private struct CONSOLE_SCREEN_BUFFER_INFO
        {
            public COORD dwSize; public COORD dwCursorPosition; public short wAttributes;
            public SMALL_RECT srWindow; public COORD dwMaximumWindowSize;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFO
        {
            public int cb; public string lpReserved, lpDesktop, lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2;
            public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFOEX { public STARTUPINFO StartupInfo; public IntPtr lpAttributeList; }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

        private delegate bool CtrlHandler(int type);

        private const int STD_INPUT_HANDLE = -10, STD_OUTPUT_HANDLE = -11;
        private const uint ENABLE_PROCESSED_INPUT = 0x1, ENABLE_LINE_INPUT = 0x2, ENABLE_ECHO_INPUT = 0x4,
            ENABLE_WINDOW_INPUT = 0x8, ENABLE_MOUSE_INPUT = 0x10, ENABLE_VIRTUAL_TERMINAL_INPUT = 0x200;
        private const uint ENABLE_PROCESSED_OUTPUT = 0x1, ENABLE_WRAP_AT_EOL_OUTPUT = 0x2,
            ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x4, DISABLE_NEWLINE_AUTO_RETURN = 0x8;
        private const uint EXTENDED_STARTUPINFO_PRESENT = 0x00080000, CREATE_UNICODE_ENVIRONMENT = 0x00000400;
        private static readonly IntPtr PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE = (IntPtr)0x00020016;

        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr GetStdHandle(int n);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetConsoleMode(IntPtr h, out uint mode);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetConsoleMode(IntPtr h, uint mode);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetConsoleScreenBufferInfo(IntPtr h, out CONSOLE_SCREEN_BUFFER_INFO info);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CreatePipe(out SafeFileHandle read, out SafeFileHandle write, IntPtr attrs, int size);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern int CreatePseudoConsole(COORD size, SafeFileHandle input, SafeFileHandle output, uint flags, out IntPtr hpc);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern int ResizePseudoConsole(IntPtr hpc, COORD size);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern void ClosePseudoConsole(IntPtr hpc);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr attribute, IntPtr value, IntPtr size, IntPtr prev, IntPtr ret);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool CreateProcessW(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFOEX si, out PROCESS_INFORMATION pi);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern uint WaitForSingleObject(IntPtr h, uint ms);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetExitCodeProcess(IntPtr h, out uint code);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr h);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool ReadFile(SafeFileHandle h, byte[] buf, int len, out int read, IntPtr ov);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool WriteFile(SafeFileHandle h, byte[] buf, int len, out int written, IntPtr ov);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool ReadConsoleW(IntPtr h, char[] buf, int len, out int read, IntPtr ctl);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool WriteConsoleW(IntPtr h, char[] buf, int len, out int written, IntPtr reserved);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetConsoleCtrlHandler(CtrlHandler handler, bool add);

        private static COORD WindowSize(IntPtr hOut)
        {
            CONSOLE_SCREEN_BUFFER_INFO info;
            var size = new COORD { X = 120, Y = 30 };
            if (GetConsoleScreenBufferInfo(hOut, out info))
            {
                size.X = (short)Math.Max(2, info.srWindow.Right - info.srWindow.Left + 1);
                size.Y = (short)Math.Max(1, info.srWindow.Bottom - info.srWindow.Top + 1);
            }
            return size;
        }

        /// <summary>
        /// Runs <paramref name="commandLine"/> in a pseudoconsole attached to this console.
        /// Blocks until the child exits and returns its exit code. Throws before the child
        /// is started if the pseudoconsole cannot be set up, so the caller can fall back.
        /// </summary>
        public static int Run(string application, string commandLine, string logPath)
        {
            IntPtr hIn = GetStdHandle(STD_INPUT_HANDLE), hOut = GetStdHandle(STD_OUTPUT_HANDLE);
            uint inMode, outMode;
            if (!GetConsoleMode(hIn, out inMode) || !GetConsoleMode(hOut, out outMode))
                throw new InvalidOperationException("standard input/output is not a console");

            SafeFileHandle ptyInRead, ptyInWrite, ptyOutRead, ptyOutWrite;
            if (!CreatePipe(out ptyInRead, out ptyInWrite, IntPtr.Zero, 0) || !CreatePipe(out ptyOutRead, out ptyOutWrite, IntPtr.Zero, 0))
                throw new InvalidOperationException("CreatePipe failed: " + Marshal.GetLastWin32Error());

            COORD size = WindowSize(hOut);
            IntPtr hpc;
            int hr = CreatePseudoConsole(size, ptyInRead, ptyOutWrite, 0, out hpc);
            if (hr != 0) throw new InvalidOperationException("CreatePseudoConsole failed: 0x" + hr.ToString("X8"));

            var si = new STARTUPINFOEX();
            si.StartupInfo.cb = Marshal.SizeOf(typeof(STARTUPINFOEX));
            IntPtr listSize = IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref listSize);
            si.lpAttributeList = Marshal.AllocHGlobal(listSize);
            PROCESS_INFORMATION pi;
            try
            {
                if (!InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, ref listSize) ||
                    !UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, hpc, (IntPtr)IntPtr.Size, IntPtr.Zero, IntPtr.Zero))
                {
                    int e = Marshal.GetLastWin32Error();
                    ClosePseudoConsole(hpc);
                    throw new InvalidOperationException("process attribute list failed: " + e);
                }
                if (!CreateProcessW(application, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false,
                        EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT, IntPtr.Zero, null, ref si, out pi))
                {
                    int e = Marshal.GetLastWin32Error();
                    ClosePseudoConsole(hpc);
                    throw new InvalidOperationException("CreateProcess failed: " + e);
                }
            }
            finally
            {
                DeleteProcThreadAttributeList(si.lpAttributeList);
                Marshal.FreeHGlobal(si.lpAttributeList);
            }

            // From here on the child is running: never throw, always restore the console.
            ptyInRead.Dispose();
            ptyOutWrite.Dispose();
            CloseHandle(pi.hThread);

            CtrlHandler ignore = type => type == 0 || type == 1;      // Ctrl+C / Ctrl+Break belong to the child
            SetConsoleCtrlHandler(ignore, true);
            uint rawIn = (inMode & ~(ENABLE_PROCESSED_INPUT | ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_MOUSE_INPUT | ENABLE_WINDOW_INPUT)) | ENABLE_VIRTUAL_TERMINAL_INPUT;
            SetConsoleMode(hIn, rawIn);
            SetConsoleMode(hOut, outMode | ENABLE_PROCESSED_OUTPUT | ENABLE_WRAP_AT_EOL_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING | DISABLE_NEWLINE_AUTO_RETURN);

            bool done = false;
            FileStream log = null;
            try { log = new FileStream(logPath, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete, 4096); } catch { }

            var output = new Thread(() =>
            {
                var buf = new byte[32768];
                var chars = new char[32768 + 8];
                Decoder dec = new UTF8Encoding(false).GetDecoder();
                int read;
                while (ReadFile(ptyOutRead, buf, buf.Length, out read, IntPtr.Zero) && read > 0)
                {
                    int cn = dec.GetChars(buf, 0, read, chars, 0, false);
                    int off = 0, written;
                    while (off < cn)
                    {
                        int chunk = Math.Min(8192, cn - off);
                        char[] part = chars;
                        if (off > 0) { part = new char[chunk]; Array.Copy(chars, off, part, 0, chunk); }
                        if (!WriteConsoleW(hOut, part, chunk, out written, IntPtr.Zero)) break;
                        off += chunk;
                    }
                    if (log != null) { try { log.Write(buf, 0, read); log.Flush(); } catch { } }
                }
            });
            output.IsBackground = true;
            output.Start();

            var input = new Thread(() =>
            {
                var chars = new char[4096];
                var bytes = new byte[4096 * 4];
                Encoder enc = new UTF8Encoding(false).GetEncoder();
                int read, written;
                while (!done && ReadConsoleW(hIn, chars, chars.Length, out read, IntPtr.Zero) && read > 0)
                {
                    int bn = enc.GetBytes(chars, 0, read, bytes, 0, false);
                    if (bn > 0 && !WriteFile(ptyInWrite, bytes, bn, out written, IntPtr.Zero)) break;
                }
            });
            input.IsBackground = true;
            input.Start();

            var resize = new Thread(() =>
            {
                COORD last = size;
                while (!done)
                {
                    Thread.Sleep(150);
                    COORD now = WindowSize(hOut);
                    if (now.X != last.X || now.Y != last.Y) { last = now; ResizePseudoConsole(hpc, now); }
                }
            });
            resize.IsBackground = true;
            resize.Start();

            uint code = 0;
            WaitForSingleObject(pi.hProcess, 0xFFFFFFFF);
            GetExitCodeProcess(pi.hProcess, out code);
            done = true;
            CloseHandle(pi.hProcess);

            // Closing the pseudoconsole flushes what is left and ends the output pipe.
            var closer = new Thread(() => ClosePseudoConsole(hpc));
            closer.IsBackground = true;
            closer.Start();
            output.Join(3000);
            closer.Join(1000);

            if (log != null) { try { log.Dispose(); } catch { } }
            SetConsoleMode(hIn, inMode);
            SetConsoleMode(hOut, outMode);
            SetConsoleCtrlHandler(ignore, false);
            GC.KeepAlive(ignore);
            return unchecked((int)code);
        }
    }
}
