using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Microsoft.Win32;

namespace NetSpeed
{
    internal static class Settings
    {
        private static readonly string File_ = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NetSpeed", "settings.txt");
        private static readonly Dictionary<string, string> Values = Load();
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

        private static Dictionary<string, string> Load()
        {
            var values = new Dictionary<string, string>();
            try
            {
                foreach (var line in File.ReadAllLines(File_))
                {
                    var parts = line.Split(new[] { '=' }, 2);
                    if (parts.Length == 2) values[parts[0]] = parts[1];
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return values;
        }

        public static bool Get(string key, bool fallback) => Values.TryGetValue(key, out var v) ? v == "1" : fallback;
        public static int Get(string key, int fallback) => Values.TryGetValue(key, out var v) && int.TryParse(v, out var n) ? n : fallback;

        public static void Set(string key, bool value) => Set(key, value ? 1 : 0);

        public static void Set(string key, int value)
        {
            Values[key] = value.ToString();
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(File_));
                File.WriteAllLines(File_, Values.Select(p => p.Key + "=" + p.Value));
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        public static bool StartWithWindows
        {
            get { using (var key = Registry.CurrentUser.OpenSubKey(RunKey)) return key?.GetValue("NetSpeed") != null; }
            set
            {
                using (var key = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (value) key.SetValue("NetSpeed", "\"" + System.Reflection.Assembly.GetExecutingAssembly().Location + "\"");
                    else key.DeleteValue("NetSpeed", false);
                }
            }
        }
    }
}
