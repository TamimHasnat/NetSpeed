using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Management;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace NetSpeed
{
    internal static class Native
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct MemoryStatus
        {
            public uint Length, MemoryLoad;
            public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtendedVirtual;
        }

        [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref MemoryStatus status);
        [DllImport("kernel32.dll")] public static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
        [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr process);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    }

    public sealed class AppUsage
    {
        public int Id { get; set; }
        public string Name { get; set; }
        public long Bytes { get; set; }
        public string Memory => Format.Gigabytes(Bytes);
    }

    public static class Format
    {
        public static string Gigabytes(double bytes) => (bytes / 1073741824d).ToString("0.0") + " GB";

        public static string Size(double bytes) =>
            bytes >= 1e9 ? (bytes / 1e9).ToString("0.00") + " GB" :
            bytes >= 1e6 ? (bytes / 1e6).ToString("0.0") + " MB" : (bytes / 1e3).ToString("0") + " KB";

        public static string Speed(double bytesPerSecond, bool bits)
        {
            double value = bits ? bytesPerSecond * 8 : bytesPerSecond;
            string unit = bits ? "b/s" : "B/s";
            return value < 1e6 ? (value / 1e3).ToString("0") + " K" + unit : (value / 1e6).ToString("0.0") + " M" + unit;
        }
    }

    internal sealed class Readings
    {
        private long lastIdle, lastKernel, lastUser, lastReceived = -1, lastSent = -1;
        private DateTime lastTime = DateTime.UtcNow;

        public double Cpu, Download, Upload, TotalDownload, TotalUpload;
        public double MemoryUsed, MemoryTotal, DiskFree, DiskTotal;

        public void Tick()
        {
            Native.GetSystemTimes(out long idle, out long kernel, out long user);
            long total = (kernel - lastKernel) + (user - lastUser);   // kernel time includes idle
            if (lastKernel > 0 && total > 0) Cpu = Math.Max(0, Math.Min(100, 100.0 * (total - (idle - lastIdle)) / total));
            lastIdle = idle; lastKernel = kernel; lastUser = user;

            var status = new Native.MemoryStatus();
            status.Length = (uint)Marshal.SizeOf(typeof(Native.MemoryStatus));
            if (Native.GlobalMemoryStatusEx(ref status))
            {
                MemoryTotal = status.TotalPhys;
                MemoryUsed = status.TotalPhys - status.AvailPhys;
            }

            try
            {
                var drive = new DriveInfo(Path.GetPathRoot(Environment.SystemDirectory));
                DiskFree = drive.AvailableFreeSpace; DiskTotal = drive.TotalSize;
            }
            catch (IOException) { }

            long received = 0, sent = 0;
            foreach (var adapter in PhysicalAdapters())
            {
                var statistics = adapter.GetIPStatistics();
                received += statistics.BytesReceived; sent += statistics.BytesSent;
            }
            var now = DateTime.UtcNow;
            double seconds = Math.Max(0.1, (now - lastTime).TotalSeconds);
            if (lastReceived >= 0)
            {
                double down = Math.Max(0, received - lastReceived), up = Math.Max(0, sent - lastSent);
                Download = down / seconds; Upload = up / seconds;
                TotalDownload += down; TotalUpload += up;
            }
            lastReceived = received; lastSent = sent; lastTime = now;
        }

        private static IEnumerable<NetworkInterface> PhysicalAdapters() =>
            NetworkInterface.GetAllNetworkInterfaces().Where(a =>
                a.OperationalStatus == OperationalStatus.Up &&
                (a.NetworkInterfaceType == NetworkInterfaceType.Ethernet || a.NetworkInterfaceType == NetworkInterfaceType.Wireless80211) &&
                a.Description.IndexOf("Virtual", StringComparison.OrdinalIgnoreCase) < 0);

        public static (string kind, string device, string router) LocalNetwork()
        {
            foreach (var adapter in PhysicalAdapters())
            {
                var properties = adapter.GetIPProperties();
                var gateway = properties.GatewayAddresses.FirstOrDefault(g => g.Address.AddressFamily == AddressFamily.InterNetwork);
                if (gateway == null) continue;
                var address = properties.UnicastAddresses.FirstOrDefault(u => u.Address.AddressFamily == AddressFamily.InterNetwork);
                return (adapter.Name, address?.Address.ToString() ?? "-", gateway.Address.ToString());
            }
            return ("Offline", "-", "-");
        }

        public static List<AppUsage> Apps()
        {
            var all = Process.GetProcesses();
            var windowed = all.Where(p => p.MainWindowHandle != IntPtr.Zero && p.Id != Process.GetCurrentProcess().Id).ToList();
            var result = new List<AppUsage>();
            foreach (var group in windowed.GroupBy(p => p.ProcessName))
            {
                long bytes = 0;
                foreach (var process in all.Where(p => p.ProcessName == group.Key))
                {
                    try { bytes += process.WorkingSet64; } catch (InvalidOperationException) { }
                }
                result.Add(new AppUsage { Id = group.First().Id, Name = group.Key, Bytes = bytes });
            }
            return result.OrderByDescending(a => a.Bytes).ToList();
        }

        /// <summary>Asks Windows to page out idle memory of your own apps. Nothing is closed.</summary>
        public static int TrimMemory()
        {
            Native.GetWindowThreadProcessId(Native.GetForegroundWindow(), out uint front);
            int session = Process.GetCurrentProcess().SessionId, trimmed = 0;
            foreach (var process in Process.GetProcesses())
            {
                try
                {
                    if (process.SessionId != session || process.Id == front) continue;
                    if (Native.EmptyWorkingSet(process.Handle)) trimmed++;
                }
                catch (Exception) { /* protected process: leave it alone */ }
            }
            return trimmed;
        }

        public static async Task<(string ip, string country)> PublicAddress()
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            using (var client = new HttpClient { Timeout = TimeSpan.FromSeconds(10) })
            {
                var text = await client.GetStringAsync("https://www.cloudflare.com/cdn-cgi/trace");
                string ip = null, country = null;
                foreach (var line in text.Split('\n'))
                {
                    if (line.StartsWith("ip=")) ip = line.Substring(3).Trim();
                    if (line.StartsWith("loc=")) country = line.Substring(4).Trim();
                }
                return (ip, country);
            }
        }

        /// <summary>Eight seconds down, then eight seconds up, against Cloudflare's speed test endpoints. Results in Mbps.</summary>
        public static async Task<(double down, double up)> SpeedTest(Action<string> progress, CancellationToken cancel)
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            ServicePointManager.DefaultConnectionLimit = 16;
            using (var client = new HttpClient { Timeout = TimeSpan.FromSeconds(60) })
            {
                progress("Testing download...");
                double down = await Measure(cancel, async (count, token) =>
                {
                    using (var response = await client.GetAsync("https://speed.cloudflare.com/__down?bytes=25000000", HttpCompletionOption.ResponseHeadersRead, token))
                    using (var stream = await response.EnsureSuccessStatusCode().Content.ReadAsStreamAsync())
                    {
                        var buffer = new byte[65536];
                        int read;
                        while ((read = await stream.ReadAsync(buffer, 0, buffer.Length, token)) > 0) count(read);
                    }
                });
                progress("Testing upload...");
                var payload = new byte[1000000];
                double up = await Measure(cancel, async (count, token) =>
                {
                    using (var content = new ByteArrayContent(payload))
                    using (var response = await client.PostAsync("https://speed.cloudflare.com/__up", content, token))
                    {
                        response.EnsureSuccessStatusCode();
                        count(payload.Length);
                    }
                });
                return (down, up);
            }
        }

        private static async Task<double> Measure(CancellationToken cancel, Func<Action<int>, CancellationToken, Task> transfer)
        {
            long bytes = 0;
            var watch = Stopwatch.StartNew();
            using (var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel))
            {
                limit.CancelAfter(TimeSpan.FromSeconds(8));
                var workers = Enumerable.Range(0, 4).Select(async _ =>
                {
                    while (!limit.IsCancellationRequested)
                    {
                        try { await transfer(n => Interlocked.Add(ref bytes, n), limit.Token); }
                        catch (Exception) when (limit.IsCancellationRequested) { }
                    }
                }).ToArray();
                await Task.WhenAll(workers);
            }
            cancel.ThrowIfCancellationRequested();
            return Interlocked.Read(ref bytes) * 8 / watch.Elapsed.TotalSeconds / 1e6;
        }
    }

    internal sealed class Gpu
    {
        public string Name = "GPU";
        public double Usage, Memory;
        private readonly Dictionary<string, CounterSample> last = new Dictionary<string, CounterSample>();

        private bool named;

        /// <summary>Asking Windows for the card's name is slow, so it happens on the first background update.</summary>
        private void ReadName()
        {
            named = true;
            try
            {
                using (var search = new ManagementObjectSearcher("SELECT Name FROM Win32_VideoController"))
                    foreach (var item in search.Get()) { Name = item["Name"] as string ?? Name; break; }
            }
            catch (Exception) { }
        }

        /// <summary>Uses the same Windows performance counters as Task Manager (Windows 10 1709 and later).</summary>
        public void Tick()
        {
            if (!named) ReadName();
            try
            {
                var data = new PerformanceCounterCategory("GPU Engine").ReadCategory()["Utilization Percentage"];
                double total = 0;
                foreach (InstanceData instance in data.Values)
                {
                    if (instance.InstanceName.IndexOf("engtype_3D", StringComparison.OrdinalIgnoreCase) < 0) continue;
                    if (last.TryGetValue(instance.InstanceName, out var before)) total += CounterSample.Calculate(before, instance.Sample);
                    last[instance.InstanceName] = instance.Sample;
                }
                Usage = Math.Max(0, Math.Min(100, total));
                var memory = new PerformanceCounterCategory("GPU Adapter Memory").ReadCategory()["Dedicated Usage"];
                double used = 0;
                foreach (InstanceData instance in memory.Values) used += instance.RawValue;
                Memory = used;
            }
            catch (Exception) { /* no GPU counters on this system */ }
        }
    }
}
