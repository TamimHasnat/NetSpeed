using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;

namespace NetSpeed
{
    public partial class MainWindow : Window
    {
        private readonly Readings readings = new Readings();
        private readonly Gpu gpu = new Gpu();
        private readonly Queue<double> gpuHistory = new Queue<double>(Enumerable.Repeat(0d, 60));
        private readonly DispatcherTimer timer = new DispatcherTimer();
        private readonly Widget widget = new Widget();
        private CancellationTokenSource speedTest;
        private List<CleanCategory> categories = new List<CleanCategory>();
        private DateTime lookedUp = DateTime.MinValue;
        private bool busy;
        public bool Quitting;
        public string Tooltip = "NetSpeed";

        public MainWindow()
        {
            InitializeComponent();
            ApplyTheme();
            BuildSettings();
            timer.Tick += async (s, e) => await Tick();
        }

        internal void OnWidgetOpen(Action open) => widget.Subscribe(open);

        public async void Start()
        {
            Restart();
            await Tick();
        }

        private void Restart()
        {
            timer.Stop();
            timer.Interval = TimeSpan.FromSeconds(Math.Max(1, Settings.Get("interval", 2)));
            timer.Start();
            if (Settings.Get("widget", true)) widget.Show(); else widget.Hide();
        }

        private async Task Tick()
        {
            if (busy) return;
            busy = true;
            bool bits = Settings.Get("bits", false), needGpu = IsVisible || Settings.Get("barGpu", false);
            var apps = await Task.Run(() =>
            {
                readings.Tick();
                if (needGpu) gpu.Tick();
                return IsAppsNeeded ? Readings.Apps() : null;
            });
            gpuHistory.Enqueue(gpu.Usage); gpuHistory.Dequeue();
            Show(apps, bits);
            busy = false;
            if (IsVisible && (DateTime.Now - lookedUp).TotalMinutes > 10) await LookUp();
        }

        private volatile bool appsNeeded;
        private bool IsAppsNeeded => appsNeeded;

        private void Show(List<AppUsage> apps, bool bits)
        {
            appsNeeded = IsVisible;
            double memory = readings.MemoryTotal > 0 ? 100 * readings.MemoryUsed / readings.MemoryTotal : 0;
            double disk = readings.DiskTotal > 0 ? 100 * (1 - readings.DiskFree / readings.DiskTotal) : 0;
            string down = Format.Speed(readings.Download, bits), up = Format.Speed(readings.Upload, bits);

            var parts = new List<string>();
            if (Settings.Get("barDown", true)) parts.Add("↓ " + down);
            if (Settings.Get("barUp", true)) parts.Add("↑ " + up);
            if (Settings.Get("barCpu", false)) parts.Add("CPU " + readings.Cpu.ToString("0") + "%");
            if (Settings.Get("barMemory", false)) parts.Add("MEM " + memory.ToString("0") + "%");
            if (Settings.Get("barGpu", false)) parts.Add("GPU " + gpu.Usage.ToString("0") + "%");
            if (Settings.Get("barDisk", false)) parts.Add("Free " + Format.Size(readings.DiskFree));
            widget.Text = parts.Count > 0 ? string.Join("   ", parts) : "NetSpeed";
            Tooltip = "Down " + down + ", up " + up;

            if (!IsVisible) return;
            CpuText.Text = readings.Cpu.ToString("0") + "%"; SetBar(CpuBar, readings.Cpu);
            MemoryText.Text = memory.ToString("0") + "%"; SetBar(MemoryBar, memory);
            MemoryNote.Text = Format.Gigabytes(readings.MemoryUsed) + " of " + Format.Gigabytes(readings.MemoryTotal);
            DiskText.Text = disk.ToString("0") + "%"; SetBar(DiskBar, disk);
            DiskNote.Text = Format.Size(readings.DiskFree) + " free";
            DownText.Text = down; UpText.Text = up + " up";
            TotalText.Text = Format.Size(readings.TotalDownload) + " down since start";
            var network = Readings.LocalNetwork();
            KindText.Text = network.kind; DeviceText.Text = network.device; RouterText.Text = network.router;
            if (apps != null)
            {
                int selected = (AppList.SelectedItem as AppUsage)?.Id ?? -1;
                AppList.ItemsSource = apps;
                AppList.SelectedItem = apps.FirstOrDefault(a => a.Id == selected);
            }
            GpuName.Text = gpu.Name;
            GpuText.Text = gpu.Usage.ToString("0") + "%"; SetBar(GpuBar, gpu.Usage);
            GpuMemoryText.Text = Format.Gigabytes(gpu.Memory);
            DrawChart();
        }

        /// <summary>Calm accent colour until something needs attention: amber from 75%, red from 90%.</summary>
        private void SetBar(ProgressBar bar, double value)
        {
            bar.Value = value;
            if (value >= 90) bar.Foreground = new SolidColorBrush(Color.FromRgb(0xE5, 0x48, 0x4D));
            else if (value >= 75) bar.Foreground = new SolidColorBrush(Color.FromRgb(0xE6, 0x8C, 0x00));
            else bar.SetResourceReference(ProgressBar.ForegroundProperty, "Accent");
        }

        private void DrawChart()
        {
            double width = GpuChart.ActualWidth > 0 ? GpuChart.ActualWidth : 680, height = GpuChart.Height;
            var points = new PointCollection();
            int index = 0;
            foreach (var value in gpuHistory) points.Add(new Point(width * index++ / 59.0, height - 2 - (height - 4) * value / 100));
            GpuLine.Points = points;
        }

        private async Task LookUp()
        {
            lookedUp = DateTime.Now;
            if (!Settings.Get("publicIp", true)) { PublicText.Text = "Turned off"; CountryText.Text = "-"; return; }
            try
            {
                var address = await Readings.PublicAddress();
                PublicText.Text = address.ip ?? "Unavailable";
                CountryText.Text = CountryName(address.country);
            }
            catch (Exception) { PublicText.Text = "Unavailable"; CountryText.Text = "-"; }
        }

        private static string CountryName(string code)
        {
            if (string.IsNullOrEmpty(code)) return "-";
            try { return new System.Globalization.RegionInfo(code).EnglishName + " (" + code + ")"; }
            catch (ArgumentException) { return code; }
        }

        private async void OnSpeedTest(object sender, RoutedEventArgs e)
        {
            if (speedTest != null) { speedTest.Cancel(); return; }
            speedTest = new CancellationTokenSource();
            SpeedButton.Content = "Cancel";
            try
            {
                var result = await Readings.SpeedTest(text => SpeedNote.Text = text, speedTest.Token);
                SpeedText.Text = "↓ " + result.down.ToString("0") + "   ↑ " + result.up.ToString("0") + " Mbps";
                SpeedNote.Text = "Tested " + DateTime.Now.ToShortTimeString() + " against Cloudflare.";
            }
            catch (OperationCanceledException) { SpeedNote.Text = "Cancelled."; }
            catch (Exception) { SpeedNote.Text = "Speed test failed. Check your connection and try again."; }
            speedTest = null;
            SpeedButton.Content = "Start test";
        }

        private Process Selected()
        {
            var app = AppList.SelectedItem as AppUsage;
            if (app == null) return null;
            try { return Process.GetProcessById(app.Id); } catch (ArgumentException) { return null; }
        }

        private void OnCloseApp(object sender, RoutedEventArgs e)
        {
            Selected()?.CloseMainWindow();   // the app can still ask you to save
        }

        private void OnEndApp(object sender, RoutedEventArgs e)
        {
            var process = Selected();
            if (process == null) return;
            var answer = MessageBox.Show(this, "End " + process.ProcessName + "? Unsaved changes will be lost.", "NetSpeed",
                                         MessageBoxButton.OKCancel, MessageBoxImage.Warning, MessageBoxResult.Cancel);
            if (answer != MessageBoxResult.OK) return;
            try { process.Kill(); } catch (Exception) { MessageBox.Show(this, "Windows didn't allow ending that app.", "NetSpeed"); }
        }

        private async void OnScan(object sender, RoutedEventArgs e)
        {
            ScanButton.IsEnabled = false;
            CleanNote.Text = "Looking for temporary files...";
            int age = Settings.Get("cleanerAge", 3);
            categories = await Task.Run(() => Cleaner.Scan(age));
            ShowCategories("Only files older than " + age + " days are listed.");
            ScanButton.IsEnabled = true;
        }

        private void ShowCategories(string note)
        {
            CleanNote.Text = note;
            CategoryList.ItemsSource = categories;
            CleanButton.Visibility = categories.Any(c => c.Files.Count > 0) ? Visibility.Visible : Visibility.Collapsed;
        }

        private async void OnClean(object sender, RoutedEventArgs e)
        {
            long total = categories.Where(c => c.Selected).Sum(c => c.Bytes);
            var answer = MessageBox.Show(this, "Move " + Format.Size(total) + " of temporary files to the Recycle Bin?", "NetSpeed",
                                         MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel);
            if (answer != MessageBoxResult.OK) return;
            CleanButton.IsEnabled = false;
            var chosen = categories;
            var done = await Task.Run(() => Cleaner.Clean(chosen));
            categories = new List<CleanCategory>();
            ShowCategories("Moved " + done.moved + " files (" + Format.Size(done.bytes) + ") to the Recycle Bin.");
            CleanButton.IsEnabled = true;
        }

        private async void OnTrim(object sender, RoutedEventArgs e)
        {
            double before = readings.MemoryUsed;
            int count = await Task.Run(() => Readings.TrimMemory());
            await Task.Delay(1500);
            readings.Tick();
            TrimNote.Text = "Trimmed " + count + " processes; " + Format.Gigabytes(Math.Max(0, before - readings.MemoryUsed)) + " freed. Nothing was closed.";
        }

        // ---- Settings ----

        private void BuildSettings()
        {
            SettingsPanel.Children.Clear();
            Heading("General");
            var general = Section();
            var start = new CheckBox { Content = "Start with Windows", IsChecked = Settings.StartWithWindows };
            start.Click += (s, e) => Settings.StartWithWindows = start.IsChecked == true;
            general.Children.Add(start);
            Option(general, "Dark appearance", "dark", true, ApplyTheme);
            Option(general, "Show public IP and country (asks cloudflare.com)", "publicIp", true, () => lookedUp = DateTime.MinValue);
            Choice(general, "Update every", "interval", 2, new[] { 1, 2, 3, 5, 10 }, v => v + " s", Restart);

            Heading("Speed widget and tray");
            var bar = Section();
            Option(bar, "Show the floating speed widget", "widget", true, Restart);
            Option(bar, "Download speed", "barDown", true);
            Option(bar, "Upload speed", "barUp", true);
            Option(bar, "Processor", "barCpu", false);
            Option(bar, "Memory", "barMemory", false);
            Option(bar, "GPU", "barGpu", false);
            Option(bar, "Free storage", "barDisk", false);
            Option(bar, "Show speeds in bits (Kb/s)", "bits", false);

            Heading("Cleaner");
            Choice(Section(), "Only remove files older than", "cleanerAge", 3, new[] { 1, 3, 7, 30 }, v => v + " days", null);
        }

        private void Heading(string text) =>
            SettingsPanel.Children.Add(new TextBlock { Text = text, Style = (Style)FindResource("Heading") });

        private StackPanel Section()
        {
            var panel = new StackPanel();
            SettingsPanel.Children.Add(new Border { Style = (Style)FindResource("Panel"), Child = panel });
            return panel;
        }

        private void Option(Panel parent, string text, string key, bool fallback, Action changed = null)
        {
            var box = new CheckBox { Content = text, IsChecked = Settings.Get(key, fallback) };
            box.Click += (s, e) => { Settings.Set(key, box.IsChecked == true); changed?.Invoke(); };
            parent.Children.Add(box);
        }

        private void Choice(Panel parent, string text, string key, int fallback, int[] values, Func<int, string> label, Action changed)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 6, 0, 0) };
            row.Children.Add(new TextBlock { Text = text, Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center });
            var combo = new ComboBox { MinWidth = 90, Cursor = System.Windows.Input.Cursors.Hand };
            foreach (var value in values) combo.Items.Add(label(value));
            combo.SelectedIndex = Math.Max(0, Array.IndexOf(values, Settings.Get(key, fallback)));
            combo.SelectionChanged += (s, e) => { Settings.Set(key, values[combo.SelectedIndex]); changed?.Invoke(); };
            row.Children.Add(combo);
            parent.Children.Add(row);
        }

        private void ApplyTheme()
        {
            bool dark = Settings.Get("dark", true);
            void Brush(string name, string hex) => Application.Current.Resources[name] = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
            Brush("Back", dark ? "#1E1F22" : "#FFFFFF");
            Brush("Surface", dark ? "#26272B" : "#F5F5F7");
            Brush("Line", dark ? "#36383D" : "#E2E2E6");
            Brush("Control", dark ? "#383A40" : "#E6E7EB");
            Brush("Text", dark ? "#F2F2F3" : "#1C1C1E");
            Brush("Dim", dark ? "#A0A3AA" : "#63666E");
            Brush("Accent", "#2F81E8");
        }

        /// <summary>Fills the window with sample values for screenshots.</summary>
        public void Sample(int tab)
        {
            Tabs.SelectedIndex = tab;
            CpuText.Text = "18%"; SetBar(CpuBar, 18);
            MemoryText.Text = "63%"; SetBar(MemoryBar, 63); MemoryNote.Text = "10.1 GB of 16.0 GB";
            DiskText.Text = "50%"; SetBar(DiskBar, 50); DiskNote.Text = "245.0 GB free";
            DownText.Text = "719 KB/s"; UpText.Text = "44 KB/s up"; TotalText.Text = "1.20 GB down since start";
            KindText.Text = "Ethernet"; DeviceText.Text = "192.168.1.20"; RouterText.Text = "192.168.1.1";
            PublicText.Text = "203.0.113.42"; CountryText.Text = "Bangladesh (BD)";
            SpeedText.Text = "↓ 201   ↑ 71 Mbps"; SpeedNote.Text = "Sample result.";
            AppList.ItemsSource = new List<AppUsage>
            {
                new AppUsage { Name = "Web browser", Bytes = 6871947674 }, new AppUsage { Name = "Code editor", Bytes = 2254857830 },
                new AppUsage { Name = "Design tool", Bytes = 1717986918 }, new AppUsage { Name = "Messages", Bytes = 536870912 },
                new AppUsage { Name = "Music", Bytes = 429496729 },
            };
            categories = new List<CleanCategory>
            {
                new CleanCategory { Title = "Your temporary files", Detail = "Leftovers from apps and installers.", Bytes = 1840000000 },
                new CleanCategory { Title = "Windows temporary files", Detail = "Only those your account may remove.", Bytes = 420000000 },
                new CleanCategory { Title = "Crash dumps", Detail = "Reports left behind by crashed apps.", Bytes = 58000000 },
            };
            ShowCategories("Sample scan result.");
            CleanButton.Visibility = Visibility.Visible;
        }

        protected override void OnClosing(CancelEventArgs e)
        {
            // Closing the window keeps NetSpeed in the tray.
            if (!Quitting) { e.Cancel = true; Hide(); }
            base.OnClosing(e);
        }
    }
}
