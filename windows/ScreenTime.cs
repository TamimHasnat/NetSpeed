using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

namespace NetSpeed
{
    internal sealed class ScreenDay
    {
        public readonly double[] Hours = new double[24];
        public readonly Dictionary<string, double> Apps = new Dictionary<string, double>();
        public double Longest;
        public double Total => Hours.Sum();
    }

    /// <summary>
    /// How long each app was in front while you were at the computer. Counted by NetSpeed itself and kept in one
    /// small file on this PC for 30 days.
    /// </summary>
    internal sealed class ScreenTime
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct LastInput { public uint Size, Time; }
        [DllImport("user32.dll")] private static extern bool GetLastInputInfo(ref LastInput info);

        private const double BreakAfter = 300;   // five minutes without input counts as away
        private readonly string file;
        private readonly Dictionary<string, ScreenDay> days = new Dictionary<string, ScreenDay>();
        private DateTime last = DateTime.MinValue, saved = DateTime.Now;
        private double stretch;

        public ScreenTime(bool remember = true)
        {
            if (!remember) return;
            file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NetSpeed", "screentime.txt");
            try
            {
                foreach (var line in File.ReadAllLines(file))
                {
                    var part = line.Split('\t');
                    if (part.Length != 4 || !double.TryParse(part[3], NumberStyles.Float, CultureInfo.InvariantCulture, out var seconds)) continue;
                    var day = Day(part[0]);
                    if (part[1] == "H" && int.TryParse(part[2], out var hour) && hour >= 0 && hour < 24) day.Hours[hour] = seconds;
                    else if (part[1] == "A") day.Apps[part[2]] = seconds;
                    else if (part[1] == "L") day.Longest = seconds;
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private static string Key(DateTime date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

        private ScreenDay Day(string key)
        {
            if (!days.TryGetValue(key, out var day)) days[key] = day = new ScreenDay();
            return day;
        }

        public ScreenDay Today => days.TryGetValue(Key(DateTime.Now), out var day) ? day : new ScreenDay();
        public ScreenDay On(DateTime date) => days.TryGetValue(Key(date), out var day) ? day : new ScreenDay();

        public void Record(double longestGap)
        {
            var now = DateTime.Now;
            double elapsed = (now - last).TotalSeconds;
            last = now;
            var input = new LastInput { Size = (uint)Marshal.SizeOf(typeof(LastInput)) };
            GetLastInputInfo(ref input);
            double idle = unchecked((uint)Environment.TickCount - input.Time) / 1000.0;
            var app = Foreground();
            if (elapsed <= 0 || elapsed > longestGap || idle >= BreakAfter || app == null) { stretch = 0; return; }
            Add(elapsed, app, now);
            if ((now - saved).TotalSeconds > 60) Save();
        }

        private static string Foreground()
        {
            var window = Native.GetForegroundWindow();
            if (window == IntPtr.Zero) return null;
            Native.GetWindowThreadProcessId(window, out uint id);
            try
            {
                using (var process = Process.GetProcessById((int)id))
                    return process.ProcessName == "LockApp" ? null : process.ProcessName;
            }
            catch (ArgumentException) { return null; }
        }

        public void Add(double seconds, string app, DateTime date)
        {
            var day = Day(Key(date));
            day.Hours[date.Hour] += seconds;
            day.Apps[app] = (day.Apps.TryGetValue(app, out var before) ? before : 0) + seconds;
            stretch += seconds;
            day.Longest = Math.Max(day.Longest, stretch);
        }

        public void EndStretch() => stretch = 0;

        public void Save()
        {
            saved = DateTime.Now;
            if (file == null) return;
            foreach (var old in days.Keys.OrderByDescending(k => k).Skip(30).ToList()) days.Remove(old);
            var lines = new List<string>();
            foreach (var day in days)
            {
                string Line(string kind, string name, double value) => day.Key + "\t" + kind + "\t" + name + "\t" + value.ToString("0", CultureInfo.InvariantCulture);
                for (int hour = 0; hour < 24; hour++) if (day.Value.Hours[hour] > 0) lines.Add(Line("H", hour.ToString(), day.Value.Hours[hour]));
                lines.AddRange(day.Value.Apps.Select(a => Line("A", a.Key, a.Value)));
                lines.Add(Line("L", "", day.Value.Longest));
            }
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(file));
                File.WriteAllLines(file, lines);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        public void Erase()
        {
            days.Clear();
            stretch = 0;
            try { if (file != null) File.Delete(file); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        public static string Duration(double seconds)
        {
            int minutes = (int)(seconds / 60);
            return minutes < 60 ? minutes + "m" : minutes / 60 + "h " + minutes % 60 + "m";
        }
    }
}
