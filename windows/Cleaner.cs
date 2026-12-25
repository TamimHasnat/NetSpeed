using System;
using System.Collections.Generic;
using System.IO;
using Microsoft.VisualBasic.FileIO;

namespace NetSpeed
{
    public sealed class CleanCategory
    {
        public string Title { get; set; }
        public string Detail { get; set; }
        public string Root { get; set; }
        public bool Selected { get; set; } = true;
        public List<string> Files { get; } = new List<string>();
        public long Bytes { get; set; }
        public string Summary => Format.Size(Bytes) + " in " + Files.Count.ToString("N0") + " files";
    }

    /// <summary>
    /// Only temporary folders are looked at, only files that haven't changed for a number of days, never files
    /// another program has open. "In use" is checked at the moment of removal, which keeps scanning fast. Removed files go to the Recycle Bin.
    /// </summary>
    internal static class Cleaner
    {
        public static List<CleanCategory> Scan(int minimumAgeDays)
        {
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var categories = new List<CleanCategory>
            {
                new CleanCategory { Title = "Your temporary files", Detail = "Leftovers from apps and installers.", Root = Path.GetTempPath() },
                new CleanCategory { Title = "Windows temporary files", Detail = "Only those your account may remove.", Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Temp") },
                new CleanCategory { Title = "Crash dumps", Detail = "Reports left behind by crashed apps.", Root = Path.Combine(local, "CrashDumps") },
            };
            var cutoff = DateTime.UtcNow.AddDays(-minimumAgeDays);
            System.Threading.Tasks.Parallel.ForEach(categories, category => Collect(category, category.Root, cutoff));
            return categories;
        }

        private static void Collect(CleanCategory category, string folder, DateTime cutoff)
        {
            try
            {
                var directory = new DirectoryInfo(folder);
                if (!directory.Exists || (directory.Attributes & FileAttributes.ReparsePoint) != 0) return;   // never follow links
                foreach (var file in directory.GetFiles())
                {
                    if ((file.Attributes & FileAttributes.ReparsePoint) != 0 || file.LastWriteTimeUtc >= cutoff || file.CreationTimeUtc >= cutoff) continue;
                    category.Files.Add(file.FullName);
                    category.Bytes += file.Length;
                }
                foreach (var child in directory.GetDirectories()) Collect(category, child.FullName, cutoff);
            }
            catch (UnauthorizedAccessException) { }
            catch (IOException) { }
        }

        private static bool InUse(string path)
        {
            try
            {
                using (new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.None)) { return false; }
            }
            catch (Exception) { return true; }
        }

        public static (int moved, long bytes) Clean(IEnumerable<CleanCategory> categories)
        {
            int moved = 0;
            long bytes = 0;
            foreach (var category in categories)
            {
                if (!category.Selected) continue;
                foreach (var path in category.Files)
                {
                    try
                    {
                        if (InUse(path)) continue;
                        long length = new FileInfo(path).Length;
                        FileSystem.DeleteFile(path, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin);
                        moved++; bytes += length;
                    }
                    catch (Exception) { }
                }
            }
            return (moved, bytes);
        }
    }
}
