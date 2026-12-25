using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Management;
using System.Runtime.InteropServices;

namespace NetSpeed
{
    /// <summary>Facts about this PC, read once, and per-core load, read while the window is open.</summary>
    internal sealed class Device
    {
        public sealed class Core { public int Id; public bool Efficiency; }

        public string Name = Environment.MachineName;
        public string Maker = "", Model = "PC", Chip = "-", Board = "-", Bios = "-", Serial = "-";
        public string OsName = "Windows", MemoryType = "-", Driver = "-";
        public ulong Installed;
        public int RefreshRate;
        public List<Core> Cores = new List<Core>();
        public DateTime Booted = DateTime.Now;
        public bool Detailed;
        public double[] Loads = new double[0];
        private long[] lastBusy = new long[0], lastTotal = new long[0];

        public string Summary => (Maker + " " + Model).Trim() + ", " + Chip + (Installed > 0 ? ", " + (Installed / 1073741824d).ToString("0") + " GB" : "");

        public string Uptime
        {
            get
            {
                var up = DateTime.Now - Booted;
                return up.Days > 0 ? up.Days + " d " + up.Hours + " h" : up.Hours + " h " + up.Minutes + " m";
            }
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetLogicalProcessorInformationEx(int relationship, IntPtr buffer, ref int length);

        [StructLayout(LayoutKind.Sequential)]
        private struct ProcessorTimes { public long Idle, Kernel, User, Dpc, Interrupt; public uint Interrupts; }

        [DllImport("ntdll.dll")]
        private static extern int NtQuerySystemInformation(int kind, [Out] ProcessorTimes[] times, int length, out int returned);

        /// <summary>Takes a second or so because of WMI, so call it off the interface thread.</summary>
        public void ReadDetails()
        {
            Query("SELECT Manufacturer, Model FROM Win32_ComputerSystem", row => { Maker = Text(row, "Manufacturer"); Model = Text(row, "Model"); });
            Query("SELECT Name FROM Win32_Processor", row => Chip = Text(row, "Name"));
            Query("SELECT Caption, BuildNumber, LastBootUpTime FROM Win32_OperatingSystem", row =>
            {
                OsName = Text(row, "Caption").Replace("Microsoft ", "") + " (build " + Text(row, "BuildNumber") + ")";
                Booted = ManagementDateTimeConverter.ToDateTime(Text(row, "LastBootUpTime"));
            });
            ulong installed = 0;
            Query("SELECT Capacity, Speed, SMBIOSMemoryType FROM Win32_PhysicalMemory", row =>
            {
                installed += Convert.ToUInt64(row["Capacity"] ?? 0);
                int kind = Convert.ToInt32(row["SMBIOSMemoryType"] ?? 0);
                string name = kind == 24 ? "DDR3" : kind == 26 ? "DDR4" : kind == 30 ? "LPDDR4" : kind == 34 ? "DDR5" : kind == 35 ? "LPDDR5" : "RAM";
                var speed = Text(row, "Speed");
                MemoryType = speed.Length > 0 && speed != "0" ? name + ", " + speed + " MT/s" : name;
            });
            Installed = installed;
            Query("SELECT Manufacturer, Product FROM Win32_BaseBoard", row => Board = (Text(row, "Manufacturer") + " " + Text(row, "Product")).Trim());
            Query("SELECT SMBIOSBIOSVersion, SerialNumber FROM Win32_BIOS", row => { Bios = Text(row, "SMBIOSBIOSVersion"); Serial = Text(row, "SerialNumber"); });
            Query("SELECT DriverVersion, CurrentRefreshRate FROM Win32_VideoController", row =>
            {
                int rate = Convert.ToInt32(row["CurrentRefreshRate"] ?? 0);
                if (rate > RefreshRate) { RefreshRate = rate; Driver = Text(row, "DriverVersion"); }
            });
            Detailed = true;
        }

        private static string Text(ManagementBaseObject row, string key) => Convert.ToString(row[key] ?? "").Trim();

        private static void Query(string query, Action<ManagementBaseObject> row)
        {
            try
            {
                using (var search = new ManagementObjectSearcher(query))
                    foreach (var item in search.Get()) row(item);
            }
            catch (Exception) { /* a detail Windows won't share stays as a dash */ }
        }

        /// <summary>Logical processors, marked as efficiency cores when the chip has two kinds.</summary>
        public void ReadCores()
        {
            var classes = new Dictionary<int, byte>();
            int length = 0;
            GetLogicalProcessorInformationEx(0, IntPtr.Zero, ref length);
            if (length > 0)
            {
                var buffer = Marshal.AllocHGlobal(length);
                try
                {
                    if (GetLogicalProcessorInformationEx(0, buffer, ref length))
                    {
                        for (int at = 0; at < length;)
                        {
                            int size = Marshal.ReadInt32(buffer, at + 4);
                            byte efficiency = Marshal.ReadByte(buffer, at + 9);
                            long mask = Marshal.ReadIntPtr(buffer, at + 32).ToInt64();
                            if (Marshal.ReadInt16(buffer, at + 32 + IntPtr.Size) == 0)
                                for (int bit = 0; bit < 64; bit++)
                                    if ((mask & (1L << bit)) != 0) classes[bit] = efficiency;
                            if (size <= 0) break;
                            at += size;
                        }
                    }
                }
                finally { Marshal.FreeHGlobal(buffer); }
            }
            int count = Math.Min(64, Environment.ProcessorCount);
            byte fastest = classes.Count > 0 ? classes.Values.Max() : (byte)0;
            Cores = Enumerable.Range(0, count)
                .Select(i => new Core { Id = i, Efficiency = classes.TryGetValue(i, out byte kind) && kind < fastest }).ToList();
        }

        public void ReadLoads()
        {
            var times = new ProcessorTimes[64];
            int size = Marshal.SizeOf(typeof(ProcessorTimes));
            if (NtQuerySystemInformation(8, times, size * times.Length, out int returned) != 0) return;
            int count = returned / size;
            var busy = new long[count];
            var total = new long[count];
            var loads = new double[count];
            for (int i = 0; i < count; i++)
            {
                total[i] = times[i].Kernel + times[i].User;          // kernel time includes idle time
                busy[i] = total[i] - times[i].Idle;
                if (i < lastTotal.Length && total[i] > lastTotal[i])
                    loads[i] = Math.Max(0, Math.Min(100, 100d * (busy[i] - lastBusy[i]) / (total[i] - lastTotal[i])));
            }
            lastBusy = busy; lastTotal = total; Loads = loads;
        }

        public static List<(string name, string format, long free, long total)> Volumes()
        {
            var volumes = new List<(string, string, long, long)>();
            foreach (var drive in DriveInfo.GetDrives())
            {
                try
                {
                    if (!drive.IsReady || (drive.DriveType != DriveType.Fixed && drive.DriveType != DriveType.Removable)) continue;
                    var label = string.IsNullOrEmpty(drive.VolumeLabel) ? "Local disk" : drive.VolumeLabel;
                    volumes.Add((label + " (" + drive.Name.TrimEnd('\\') + ")", drive.DriveFormat, drive.AvailableFreeSpace, drive.TotalSize));
                }
                catch (Exception) { /* a drive that stopped answering */ }
            }
            return volumes;
        }
    }
}
