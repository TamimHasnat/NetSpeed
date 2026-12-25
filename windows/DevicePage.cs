using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Forms = System.Windows.Forms;

namespace NetSpeed
{
    /// <summary>The "This PC" page.</summary>
    public partial class MainWindow
    {
        private Device device = new Device();
        private bool readingDevice, showSerial;
        private List<(string name, string format, long free, long total)> volumes = new List<(string, string, long, long)>();

        private async void ReadDevice()
        {
            if (readingDevice || device.Detailed) return;
            readingDevice = true;
            var target = device;
            await System.Threading.Tasks.Task.Run(() => target.ReadDetails());
            readingDevice = false;
            ShowDevice();
        }

        private void ShowDevice()
        {
            Tabs.Tag = device.Name;
            if (Tabs.SelectedIndex != 1) return;
            DevicePanel.Children.Clear();

            // Screenshots take no live readings, so they show sample ones.
            double cpu = sampling ? 18 : readings.Cpu, total = sampling ? 16d * (1L << 30) : readings.MemoryTotal;
            double used = sampling ? 10.1 * (1L << 30) : readings.MemoryUsed, gpuLoad = sampling ? 12 : gpu.Usage;
            double gpuMemory = sampling ? 1.4 * (1L << 30) : gpu.Memory;

            var header = new StackPanel();
            header.Children.Add(new TextBlock { Text = device.Name, FontSize = 22, FontWeight = FontWeights.SemiBold });
            header.Children.Add(Note(device.Summary));
            header.Children.Add(Note(device.OsName + ", up " + device.Uptime));
            DevicePanel.Children.Add(Card(header));

            var processor = new StackPanel();
            var efficiency = device.Cores.Where(c => c.Efficiency).ToList();
            var performance = device.Cores.Where(c => !c.Efficiency).ToList();
            if (performance.Count > 0) CoreBars(processor, performance, efficiency.Count > 0 ? "performance threads" : "logical processors");
            if (efficiency.Count > 0) CoreBars(processor, efficiency, "efficiency threads");
            Row(processor, "Chip", device.Chip);
            Row(processor, "Total load", cpu.ToString("0") + "%");
            Heading(DevicePanel, "Processor, " + device.Cores.Count + " logical processors");
            DevicePanel.Children.Add(Card(processor));

            var memory = new StackPanel();
            var status = new Native.MemoryStatus { Length = (uint)System.Runtime.InteropServices.Marshal.SizeOf(typeof(Native.MemoryStatus)) };
            Native.GlobalMemoryStatusEx(ref status);
            Row(memory, "Installed", device.Installed > 0 ? Format.Gigabytes(device.Installed) : "-");
            Row(memory, "Type", device.MemoryType);
            Row(memory, "Usable", Format.Gigabytes(total));
            Row(memory, "In use", Format.Gigabytes(used));
            Row(memory, "Available", Format.Gigabytes(Math.Max(0, total - used)));
            Row(memory, "Committed", Format.Gigabytes(status.TotalPageFile - status.AvailPageFile) + " of " + Format.Gigabytes(status.TotalPageFile));

            var graphics = new StackPanel();
            Row(graphics, "GPU", sampling ? "Example graphics card" : gpu.Name);
            Row(graphics, "Driver", device.Driver);
            Row(graphics, "Load", gpuLoad.ToString("0") + "%");
            Row(graphics, "Memory in use", Format.Gigabytes(gpuMemory));
            var screens = sampling ? new string[] { "2560 x 1440 at 165 Hz" }
                : Forms.Screen.AllScreens.Select(s => s.Bounds.Width + " x " + s.Bounds.Height
                    + (s.Primary && device.RefreshRate > 0 ? " at " + device.RefreshRate + " Hz" : "")).ToArray();
            for (int i = 0; i < screens.Length; i++) Row(graphics, "Display " + (i + 1), screens[i]);

            var columns = new Grid();
            foreach (var width in new[] { new GridLength(1, GridUnitType.Star), new GridLength(12), new GridLength(1, GridUnitType.Star) })
                columns.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
            var left = new StackPanel();
            Heading(left, "Memory");
            left.Children.Add(Card(memory));
            var right = new StackPanel();
            Heading(right, "Graphics");
            right.Children.Add(Card(graphics));
            Grid.SetColumn(right, 2);
            columns.Children.Add(left);
            columns.Children.Add(right);
            DevicePanel.Children.Add(columns);

            var storage = new StackPanel();
            foreach (var volume in volumes)
            {
                Row(storage, volume.name + ", " + volume.format, Format.Size(volume.free) + " free of " + Format.Size(volume.total));
                var bar = new ProgressBar { Margin = new Thickness(0, 0, 0, 10) };
                SetBar(bar, 100 * (1 - (double)volume.free / volume.total));
                storage.Children.Add(bar);
            }
            Heading(DevicePanel, "Storage");
            DevicePanel.Children.Add(Card(storage));

            var power = sampling ? null : Forms.SystemInformation.PowerStatus;
            if (power != null && (power.BatteryChargeStatus & Forms.BatteryChargeStatus.NoSystemBattery) == 0)
            {
                var battery = new StackPanel();
                Row(battery, "Charge", power.BatteryLifePercent <= 1 ? (power.BatteryLifePercent * 100).ToString("0") + "%" : "-");
                Row(battery, "Power", power.PowerLineStatus == Forms.PowerLineStatus.Online ? "Plugged in" : "On battery");
                Heading(DevicePanel, "Battery");
                DevicePanel.Children.Add(Card(battery));
            }

            var identity = new StackPanel();
            Row(identity, "Computer name", device.Name);
            Row(identity, "Manufacturer", device.Maker.Length > 0 ? device.Maker : "-");
            Row(identity, "Model", device.Model);
            Row(identity, "Motherboard", device.Board);
            Row(identity, "BIOS version", device.Bios);
            Row(identity, "Serial number", showSerial ? device.Serial : "Hidden");
            Row(identity, "System", device.OsName);
            var toggle = new Button { Content = showSerial ? "Hide serial number" : "Show serial number", HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 8, 0, 0) };
            toggle.Click += (s, e) => { showSerial = !showSerial; ShowDevice(); };
            identity.Children.Add(toggle);
            Heading(DevicePanel, "Identity");
            DevicePanel.Children.Add(Card(identity));
        }

        private TextBlock Note(string text) =>
            new TextBlock { Text = text, Style = (Style)FindResource("Muted"), TextWrapping = TextWrapping.Wrap };

        private Border Card(UIElement child) => new Border { Style = (Style)FindResource("Panel"), Child = child };

        private void Heading(Panel parent, string text) =>
            parent.Children.Add(new TextBlock { Text = text, Style = (Style)FindResource("Heading") });

        private void Row(Panel parent, string label, string value)
        {
            var row = new DockPanel { Margin = new Thickness(0, 3, 0, 3) };
            var shown = new TextBlock { Text = value, HorizontalAlignment = HorizontalAlignment.Right, TextTrimming = TextTrimming.CharacterEllipsis, ToolTip = value };
            var name = Note(label);
            name.Margin = new Thickness(0, 0, 12, 0);
            DockPanel.SetDock(name, Dock.Left);
            row.Children.Add(name);
            row.Children.Add(shown);
            parent.Children.Add(row);
        }

        private void CoreBars(Panel parent, List<Device.Core> cores, string title)
        {
            parent.Children.Add(Note(cores.Count + " " + title));
            var bars = new WrapPanel { Margin = new Thickness(0, 6, 0, 8) };
            foreach (var core in cores)
            {
                double load = core.Id < device.Loads.Length ? device.Loads[core.Id] : 0;
                var fill = new Border { CornerRadius = new CornerRadius(3), Height = Math.Max(2, 44 * load / 100), VerticalAlignment = VerticalAlignment.Bottom };
                if (load >= 90) fill.Background = new SolidColorBrush(Color.FromRgb(0xE5, 0x48, 0x4D));
                else if (load >= 75) fill.Background = new SolidColorBrush(Color.FromRgb(0xE6, 0x8C, 0x00));
                else fill.SetResourceReference(Border.BackgroundProperty, "Accent");
                var track = new Border { CornerRadius = new CornerRadius(3), Height = 44, Child = fill };
                track.SetResourceReference(Border.BackgroundProperty, "Control");
                var column = new StackPanel { Width = 30, Margin = new Thickness(0, 0, 6, 4) };
                column.Children.Add(track);
                column.Children.Add(new TextBlock { Text = load.ToString("0"), FontSize = 9, HorizontalAlignment = HorizontalAlignment.Center });
                bars.Children.Add(column);
            }
            parent.Children.Add(bars);
        }
    }
}
