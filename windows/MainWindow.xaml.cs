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
        private ScreenTime screen = new ScreenTime();
        private (string kind, string device, string router) network = ("-", "-", "-");
        private CancellationTokenSource speedTest;
        private List<CleanCategory> categories = new List<CleanCategory>();
        private DateTime lookedUp = DateTime.MinValue;
        private bool busy;
        public bool Quitting;
        public string Tooltip = "NetSpeed";
        public event Action HiddenToTray;
        public event Action RestartRequested;
        private bool updating;
        private int declined;
        private Task gpuTask = Task.CompletedTask;

        public MainWindow()
        {
            InitializeComponent();
            Theme.Apply();
            SourceInitialized += (sender, args) => Theme.TitleBar(this);
            Microsoft.Win32.SystemEvents.UserPreferenceChanged += (sender, args) => Dispatcher.BeginInvoke(new Action(() => Theme.Apply()));
            BuildSettings();
            device.ReadCores();
            Tabs.Tag = device.Name;
            timer.Tick += async (s, e) => await Tick();
            // Fill the page as soon as the window appears, without waiting for the next update.
            IsVisibleChanged += async (s, e) => { appsNeeded = IsVisible; if (IsVisible && timer.IsEnabled) await Tick(); };
        }

        internal void SetWidgetMenu(ContextMenu menu) => widget.ContextMenu = menu;
        internal void ShowPage(int index) => Tabs.SelectedIndex = index;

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
            try
            {
                if (Settings.Get("screenTime", true)) screen.Record(Math.Max(1, Settings.Get("interval", 2)) * 2 + 5);
                bool bits = Settings.Get("bits", false), wanted = IsAppsNeeded;
                // The first GPU reading can take seconds, so it runs on its own and never holds up the rest.
                if ((IsVisible || Settings.Get("barGpu", false)) && gpuTask.IsCompleted) gpuTask = Task.Run(() => gpu.Tick());
                var apps = await Task.Run(() =>
                {
                    readings.Tick();
                    if (!wanted) return null;
                    device.ReadLoads();
                    volumes = Device.Volumes();
                    network = Readings.LocalNetwork();
                    return Readings.Apps();
                });
                gpuHistory.Enqueue(gpu.Usage); gpuHistory.Dequeue();
                Show(apps, bits);
            }
            catch (Exception error) { Log.Write(error); LoadingText.Text = "Some readings failed. NetSpeed will try again."; LoadingText.Visibility = Visibility.Visible; }
            finally { busy = false; }
            if (IsVisible && (DateTime.Now - lookedUp).TotalMinutes > 10) await LookUp();
        }

        private volatile bool appsNeeded;
        private bool IsAppsNeeded => appsNeeded;

        private void Show(List<AppUsage> apps, bool bits)
        {
            double memory = readings.MemoryTotal > 0 ? 100 * readings.MemoryUsed / readings.MemoryTotal : 0;
            double disk = readings.DiskTotal > 0 ? 100 * (1 - readings.DiskFree / readings.DiskTotal) : 0;
            string down = Format.Speed(readings.Download, bits), up = Format.Speed(readings.Upload, bits);

            ShowWidget(bits);
            Tooltip = "Down " + down + ", up " + up;

            if (!IsVisible) return;
            CpuText.Text = readings.Cpu.ToString("0") + "%"; SetBar(CpuBar, readings.Cpu);
            MemoryText.Text = memory.ToString("0") + "%"; SetBar(MemoryBar, memory);
            MemoryNote.Text = Format.Gigabytes(readings.MemoryUsed) + " of " + Format.Gigabytes(readings.MemoryTotal);
            DiskText.Text = disk.ToString("0") + "%"; SetBar(DiskBar, disk);
            DiskNote.Text = Format.Size(readings.DiskFree) + " free";
            DownText.Text = down; UpText.Text = up + " up";
            TotalText.Text = Format.Size(readings.TotalDownload) + " down since start";
            KindText.Text = network.kind; DeviceText.Text = network.device; RouterText.Text = network.router;
            if (apps != null)
            {
                int selected = (AppList.SelectedItem as AppUsage)?.Id ?? -1;
                AppList.ItemsSource = apps;
                AppList.SelectedItem = apps.FirstOrDefault(a => a.Id == selected);
                NoAppsText.Visibility = apps.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
                NoAppsText.Text = "No open apps to show.";
                LoadingText.Visibility = Visibility.Collapsed;
            }
            GpuName.Text = gpu.Name;
            GpuText.Text = gpu.Usage.ToString("0") + "%"; SetBar(GpuBar, gpu.Usage);
            GpuMemoryText.Text = Format.Gigabytes(gpu.Memory);
            DrawChart();
            ShowScreenTime();
            ShowDevice();
        }

        private void ShowWidget(bool bits)
        {
            double memory = readings.MemoryTotal > 0 ? 100 * readings.MemoryUsed / readings.MemoryTotal : 0;
            var parts = new List<string>();
            if (Settings.Get("barDown", true)) parts.Add("↓ " + Format.Speed(readings.Download, bits));
            if (Settings.Get("barUp", true)) parts.Add("↑ " + Format.Speed(readings.Upload, bits));
            if (Settings.Get("barCpu", false)) parts.Add("CPU " + readings.Cpu.ToString("0") + "%");
            if (Settings.Get("barMemory", false)) parts.Add("MEM " + memory.ToString("0") + "%");
            if (Settings.Get("barGpu", false)) parts.Add("GPU " + gpu.Usage.ToString("0") + "%");
            if (Settings.Get("barDisk", false)) parts.Add("Free " + Format.Size(readings.DiskFree));
            // More than three readings go on two lines, so the widget stays small and all of them show.
            int first = parts.Count > 3 ? (parts.Count + 1) / 2 : parts.Count;
            var text = string.Join("   ", parts.Take(first));
            if (first < parts.Count) text += Environment.NewLine + string.Join("   ", parts.Skip(first));
            widget.Text = parts.Count > 0 ? text : "NetSpeed";
        }

        private void ShowScreenTime()
        {
            var today = screen.Today;
            var top = today.Apps.Where(a => a.Value >= 60).OrderByDescending(a => a.Value).Take(7).ToList();
            TodayText.Text = ScreenTime.Duration(today.Total);
            TopText.Text = top.Count > 0 ? top[0].Key : "-";
            StretchText.Text = ScreenTime.Duration(today.Longest);
            DrawBars(HourBars, today.Hours, 3600, Enumerable.Range(0, 24).Select(h => h % 3 == 0 ? h.ToString() : "").ToArray());
            var dates = Enumerable.Range(0, 7).Select(i => DateTime.Now.AddDays(i - 6)).ToList();
            var totals = dates.Select(d => screen.On(d).Total).ToArray();
            DrawBars(WeekBars, totals, Math.Max(3600, totals.Max()), dates.Select((d, i) => i == 6 ? "Today" : d.ToString("ddd")).ToArray());

            ScreenApps.Children.Clear();
            if (top.Count == 0)
                ScreenApps.Children.Add(new TextBlock { Text = "Screen time is counted while NetSpeed is running.", Style = (Style)FindResource("Muted") });
            foreach (var app in top)
            {
                var row = new Grid { Margin = new Thickness(0, 4, 0, 4) };
                foreach (var width in new[] { new GridLength(150), new GridLength(1, GridUnitType.Star), new GridLength(64) })
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
                var name = new TextBlock { Text = app.Key, TextTrimming = TextTrimming.CharacterEllipsis };
                var bar = new ProgressBar { Maximum = top[0].Value, Value = app.Value, Margin = new Thickness(8, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
                var time = new TextBlock { Text = ScreenTime.Duration(app.Value), HorizontalAlignment = HorizontalAlignment.Right };
                Grid.SetColumn(bar, 1); Grid.SetColumn(time, 2);
                row.Children.Add(name); row.Children.Add(bar); row.Children.Add(time);
                ScreenApps.Children.Add(row);
            }
        }

        private static void DrawBars(Grid host, double[] values, double ceiling, string[] labels)
        {
            host.Children.Clear();
            host.ColumnDefinitions.Clear();
            double room = host.Height - 18;
            for (int i = 0; i < values.Length; i++)
            {
                host.ColumnDefinitions.Add(new ColumnDefinition());
                var column = new DockPanel { Margin = new Thickness(2, 0, 2, 0), ToolTip = ScreenTime.Duration(values[i]), LastChildFill = false };
                var label = new TextBlock { Text = labels[i], FontSize = 9, Height = 14, HorizontalAlignment = HorizontalAlignment.Center };
                var bar = new Border { CornerRadius = new CornerRadius(3), Height = Math.Max(3, room * Math.Min(1, values[i] / ceiling)) };
                bar.SetResourceReference(Border.BackgroundProperty, values[i] > 0 ? "Accent" : "Control");
                DockPanel.SetDock(label, Dock.Bottom); DockPanel.SetDock(bar, Dock.Bottom);
                column.Children.Add(label); column.Children.Add(bar);
                Grid.SetColumn(column, i);
                host.Children.Add(column);
            }
        }

        private void OnErase(object sender, RoutedEventArgs e)
        {
            if (!Theme.Ask(this, "Delete all screen time history? This can't be undone.", "Delete")) return;
            screen.Erase();
            ShowScreenTime();
        }

        private void OnPage(object sender, SelectionChangedEventArgs e)
        {
            if (e.OriginalSource != Tabs) return;
            if (Tabs.SelectedIndex == 1 && IsLoaded && !sampling) { ReadDevice(); ShowDevice(); }
            if (Tabs.SelectedIndex == 4 && categories.Count == 0 && ScanButton.IsEnabled && IsLoaded && !sampling) OnScan(this, null);
        }

        private bool sampling;
        internal void Save() => screen.Save();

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
            PublicText.Text = "Looking up...";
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
            ClearButton.Visibility = Visibility.Collapsed;
            try
            {
                var result = await Readings.SpeedTest(text => SpeedNote.Text = text, speedTest.Token);
                SpeedText.Text = "↓ " + result.down.ToString("0") + "   ↑ " + result.up.ToString("0") + " Mbps";
                SpeedNote.Text = "Tested " + DateTime.Now.ToShortTimeString() + " against Cloudflare.";
                ClearButton.Visibility = Visibility.Visible;
            }
            catch (OperationCanceledException) { SpeedNote.Text = "Cancelled."; }
            catch (Exception) { SpeedNote.Text = "Speed test failed. Check your connection and try again."; ClearButton.Visibility = Visibility.Visible; }
            speedTest = null;
            SpeedButton.Content = "Start test";
        }

        private void OnClearSpeed(object sender, RoutedEventArgs e)
        {
            SpeedText.Text = "-";
            SpeedNote.Text = SpeedHint;
            ClearButton.Visibility = Visibility.Collapsed;
        }

        private const string SpeedHint = "Takes about 16 seconds and can transfer hundreds of MB.";

        private void OnAppSelected(object sender, SelectionChangedEventArgs e) =>
            CloseButton.IsEnabled = EndButton.IsEnabled = AppList.SelectedItem != null;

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
            if (!Theme.Ask(this, "End " + process.ProcessName + "? Unsaved changes will be lost.", "End task")) return;
            try { process.Kill(); } catch (Exception) { Theme.Ask(this, "Windows didn't allow ending that app.", "OK", false); }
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
            if (!Theme.Ask(this, "Move " + Format.Size(total) + " of temporary files to the Recycle Bin?", "Move to Recycle Bin")) return;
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

        // ---- Updates ----

        /// <summary>"asked" means you chose to check, so "up to date" and problems are reported too.</summary>
        internal async Task CheckForUpdates(bool asked)
        {
            if (updating) return;
            updating = true;
            bool agreed = false;
            try
            {
                var latest = await Updater.Latest();
                if (latest.build <= Updater.Build) { if (asked) Tell("NetSpeed is up to date. You have version 1.0." + Updater.Build + "."); return; }
                if (!asked && latest.build == declined) return;
                Show(); Activate();
                agreed = Theme.Ask(this, "NetSpeed 1.0." + latest.build + " is available. NetSpeed will restart.", "Update");
                if (!agreed) { declined = latest.build; return; }
                await Updater.Install(latest.fingerprint);
                RestartRequested?.Invoke();
            }
            catch (Exception error)
            {
                // A check you didn't ask for stays quiet: being offline is not a problem worth noting.
                if (!asked && !agreed) return;
                Log.Write(error);
                Tell("Couldn't update NetSpeed. Check your connection, or download it again from GitHub.");
            }
            finally { updating = false; }
        }

        private void Tell(string text) { Show(); Activate(); Theme.Ask(this, text, "OK", false); }

        // ---- Settings ----

        private void BuildSettings()
        {
            SettingsLeft.Children.Clear();
            SettingsRight.Children.Clear();
            var general = Section(SettingsLeft, "General");
            var start = new CheckBox { Content = "Start with Windows", IsChecked = Settings.StartWithWindows };
            start.Click += (s, e) => Settings.StartWithWindows = start.IsChecked == true;
            general.Children.Add(start);
            Choice(general, "Appearance", "appearance", 0, new[] { 0, 1, 2 }, v => v == 0 ? "Match Windows" : v == 1 ? "Light" : "Dark", () => Theme.Apply());
            Choice(general, "Update every", "interval", 2, new[] { 1, 2, 3, 5, 10 }, v => v + " s", Restart);

            var privacy = Section(SettingsLeft, "Cleaner and privacy");
            Choice(privacy, "Only remove files older than", "cleanerAge", 3, new[] { 1, 3, 7, 30 }, v => v + " days", null);
            Option(privacy, "Count screen time (stays on this PC)", "screenTime", true);
            Option(privacy, "Show public IP and country (asks cloudflare.com)", "publicIp", true, () => lookedUp = DateTime.MinValue);

            var updates = Section(SettingsLeft, "Updates");
            Option(updates, "Check for updates automatically", "autoUpdate", true);
            var check = new Button { Content = "Check now (version 1.0." + Updater.Build + ")", HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 4, 0, 4) };
            check.Click += async (s, e) => await CheckForUpdates(true);
            updates.Children.Add(check);

            var bar = Section(SettingsRight, "Speed widget");
            Option(bar, "Show the floating speed widget", "widget", true, Restart);
            Action redraw = () => ShowWidget(Settings.Get("bits", false));   // show a change at once
            Option(bar, "Download speed", "barDown", true, redraw);
            Option(bar, "Upload speed", "barUp", true, redraw);
            Option(bar, "Processor", "barCpu", false, redraw);
            Option(bar, "Memory", "barMemory", false, redraw);
            Option(bar, "GPU", "barGpu", false, redraw);
            Option(bar, "Free storage", "barDisk", false, redraw);
            Option(bar, "Show speeds in bits (Kb/s)", "bits", false, redraw);
        }

        private StackPanel Section(Panel column, string title)
        {
            column.Children.Add(new TextBlock { Text = title, Style = (Style)FindResource("Heading") });
            var panel = new StackPanel();
            column.Children.Add(new Border { Style = (Style)FindResource("Panel"), Child = panel });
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
            var row = new DockPanel { Margin = new Thickness(0, 4, 0, 4) };
            var combo = new ComboBox { Width = 140 };
            foreach (var value in values) combo.Items.Add(label(value));
            combo.SelectedIndex = Math.Max(0, Array.IndexOf(values, Settings.Get(key, fallback)));
            combo.SelectionChanged += (s, e) => { Settings.Set(key, values[combo.SelectedIndex]); changed?.Invoke(); };
            DockPanel.SetDock(combo, Dock.Right);
            row.Children.Add(combo);
            row.Children.Add(new TextBlock { Text = text, VerticalAlignment = VerticalAlignment.Center });
            parent.Children.Add(row);
        }

        /// <summary>Fills the window with sample values for screenshots.</summary>
        public void Sample(int tab)
        {
            sampling = true;
            screen = new ScreenTime(false);
            var samples = new[] { ("Web browser", 9800.0), ("Code editor", 4300.0), ("Mail", 2100.0), ("Notes", 1500.0), ("Music", 900.0) };
            for (int i = 0; i < samples.Length; i++)
            {
                double left = samples[i].Item2;
                for (int hour = 9 + i; left > 0; hour++) { var part = Math.Min(1700, left); screen.Add(part, samples[i].Item1, DateTime.Today.AddHours(hour % 24)); left -= part; }
                screen.EndStretch();
            }
            var week = new[] { 21000.0, 17500, 25200, 9000, 6300, 19800 };
            for (int back = 1; back <= week.Length; back++) screen.Add(week[back - 1], "Web browser", DateTime.Today.AddDays(-back).AddHours(12));
            ShowScreenTime();
            // A made-up machine, so screenshots carry no name or serial number.
            device = new Device
            {
                Name = "My PC", Maker = "Custom", Model = "desktop", Chip = "8-core processor", OsName = "Windows 11 Pro (build 26100)",
                MemoryType = "DDR5, 5600 MT/s", Installed = 16UL << 30, Board = "Example board", Bios = "1.0", Driver = "32.0",
                Booted = DateTime.Now.AddHours(-30), Detailed = true,
                Cores = Enumerable.Range(0, 16).Select(i => new Device.Core { Id = i, Efficiency = i >= 12 }).ToList(),
                Loads = Enumerable.Range(0, 16).Select(i => i >= 12 ? 46d + i % 4 * 7 : 8d + i * 13 % 40).ToArray(),
            };
            volumes = new List<(string, string, long, long)>
            {
                ("Windows (C:)", "NTFS", 263_000_000_000, 512_000_000_000), ("Data (D:)", "NTFS", 1_310_000_000_000, 2_000_000_000_000),
            };
            Tabs.Tag = device.Name;
            Tabs.SelectedIndex = tab;
            ShowDevice();
            CpuText.Text = "18%"; SetBar(CpuBar, 18);
            MemoryText.Text = "63%"; SetBar(MemoryBar, 63); MemoryNote.Text = "10.1 GB of 16.0 GB";
            DiskText.Text = "50%"; SetBar(DiskBar, 50); DiskNote.Text = "245.0 GB free";
            DownText.Text = "719 KB/s"; UpText.Text = "44 KB/s up"; TotalText.Text = "1.20 GB down since start";
            KindText.Text = "Ethernet"; DeviceText.Text = "192.168.1.20"; RouterText.Text = "192.168.1.1";
            PublicText.Text = "203.0.113.42"; CountryText.Text = "Bangladesh (BD)";
            SpeedText.Text = "↓ 201   ↑ 71 Mbps"; SpeedNote.Text = "Sample result."; ClearButton.Visibility = Visibility.Visible;
            LoadingText.Visibility = NoAppsText.Visibility = Visibility.Collapsed;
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
            int[] counts = { 1284, 312, 96 };
            for (int i = 0; i < categories.Count; i++)
                for (int n = 0; n < counts[i]; n++) categories[i].Files.Add("");
            ShowCategories("Sample scan result.");
            CleanButton.Visibility = Visibility.Visible;
        }

        protected override void OnClosing(CancelEventArgs e)
        {
            // Closing the window keeps NetSpeed in the tray.
            if (!Quitting) { e.Cancel = true; Hide(); HiddenToTray?.Invoke(); }
            base.OnClosing(e);
        }
    }
}
