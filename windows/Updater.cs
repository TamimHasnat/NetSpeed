using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Threading.Tasks;

namespace NetSpeed
{
    /// <summary>
    /// Updates NetSpeed from its GitHub releases. Each build there carries a number and the fingerprint of each
    /// download; a higher number than this copy's means there is something newer. Nothing is installed without asking.
    /// </summary>
    internal static class Updater
    {
        private const string Release = "https://github.com/TamimHasnat/NetSpeed/releases/latest/download/";
        private static string Program => Assembly.GetExecutingAssembly().Location;

        public static int Build => Assembly.GetExecutingAssembly().GetName().Version.Build;

        public static async Task<(int build, string fingerprint)> Latest()
        {
            var info = new Dictionary<string, string>();
            using (var client = new HttpClient())
                foreach (var line in (await client.GetStringAsync(Release + "version.txt")).Split('\n'))
                {
                    var parts = line.Trim().Split(new[] { '=' }, 2);
                    if (parts.Length == 2) info[parts[0]] = parts[1];
                }
            return (int.Parse(info["build"]), info["windows"]);
        }

        public static async Task Install(string fingerprint)
        {
            byte[] zip;
            using (var client = new HttpClient()) zip = await client.GetByteArrayAsync(Release + "NetSpeed-Windows.zip");
            using (var hash = SHA256.Create())
                if (string.Concat(hash.ComputeHash(zip).Select(b => b.ToString("x2"))) != fingerprint)
                    throw new InvalidDataException("The download didn't match the release. Try again in a few minutes.");
            Apply(zip);
        }

        /// <summary>A running program can't be overwritten, but it can be renamed: step aside, put the new one in place, start it.</summary>
        public static void Apply(byte[] zip)
        {
            var folder = Path.GetDirectoryName(Program);
            var files = new Dictionary<string, byte[]>();
            using (var archive = new ZipArchive(new MemoryStream(zip)))
                foreach (var entry in archive.Entries.Where(e => e.Name == "NetSpeed.exe" || e.Name == "NetSpeed.exe.config"))
                    using (var from = entry.Open())
                    using (var to = new MemoryStream()) { from.CopyTo(to); files[entry.Name] = to.ToArray(); }
            if (!files.ContainsKey("NetSpeed.exe")) throw new InvalidDataException("The download isn't NetSpeed.");

            var program = Program;
            var old = program + ".old";
            File.WriteAllBytes(program + ".new", files["NetSpeed.exe"]);
            if (File.Exists(old)) File.Delete(old);
            File.Move(program, old);
            try { File.Move(program + ".new", program); }
            catch { File.Move(old, program); throw; }
            if (files.ContainsKey("NetSpeed.exe.config")) File.WriteAllBytes(Path.Combine(folder, "NetSpeed.exe.config"), files["NetSpeed.exe.config"]);
            Process.Start(program, "--updated");
        }

        /// <summary>Removes the copy an earlier update moved aside.</summary>
        public static void Tidy()
        {
            try { File.Delete(Program + ".old"); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
