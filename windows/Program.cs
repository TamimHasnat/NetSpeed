using System;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace NetSpeed
{
    /// <summary>A small always-on-top strip: Windows has no room for text in the tray, so this is the "menu bar".</summary>
    internal sealed class Widget : Window
    {
        private readonly TextBlock label = new TextBlock { FontSize = 12, Text = "NetSpeed" };
        private double homeX, homeY;   // where you put it; it moves off that spot only when it wouldn't fit on screen
        public event Action Open;

        public Widget()
        {
            Title = "NetSpeed widget"; ResizeMode = ResizeMode.NoResize;
            System.Windows.Automation.AutomationProperties.SetAutomationId(label, "WidgetText");
            WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent;
            Topmost = true; ShowInTaskbar = false; ShowActivated = false; SizeToContent = SizeToContent.WidthAndHeight;
            Cursor = Cursors.Hand;
            label.SetResourceReference(TextBlock.ForegroundProperty, "Text");
            var face = new Border { CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 4, 10, 4), BorderThickness = new Thickness(1), Child = label };
            face.SetResourceReference(Border.BackgroundProperty, "Surface");
            face.SetResourceReference(Border.BorderBrushProperty, "Line");
            Content = face;
            Left = homeX = Settings.Get("widgetX", (int)SystemParameters.WorkArea.Right - 210);
            Top = homeY = Settings.Get("widgetY", (int)SystemParameters.WorkArea.Bottom - 34);
            SizeChanged += (s, e) => Fit();
            MouseLeftButtonDown += (s, e) =>
            {
                if (e.ClickCount == 2) { Open?.Invoke(); return; }
                DragMove();
                homeX = Left; homeY = Top;
                Settings.Set("widgetX", (int)Left); Settings.Set("widgetY", (int)Top);
                Fit();
            };
        }

        public string Text { set => label.Text = value; }
        public void Subscribe(Action open) => Open += open;

        /// <summary>The widget grows as readings are added or get longer, so pull it back from the screen's edges.</summary>
        private void Fit()
        {
            var target = PresentationSource.FromVisual(this)?.CompositionTarget;
            if (target == null || ActualWidth <= 0) return;
            var pixel = target.TransformToDevice.Transform(new Point(homeX, homeY));
            var screen = Forms.Screen.FromPoint(new Drawing.Point((int)pixel.X + 1, (int)pixel.Y + 1));
            // Stay above the taskbar, unless you dragged the widget onto it.
            var area = pixel.Y < screen.WorkingArea.Bottom ? screen.WorkingArea : screen.Bounds;
            var start = target.TransformFromDevice.Transform(new Point(area.Left, area.Top));
            var end = target.TransformFromDevice.Transform(new Point(area.Right, area.Bottom));
            Left = Math.Max(start.X, Math.Min(homeX, end.X - ActualWidth));
            Top = Math.Max(start.Y, Math.Min(homeY, end.Y - ActualHeight));
        }
    }

    /// <summary>Problems are noted in %AppData%\NetSpeed\error.log instead of closing the app.</summary>
    internal static class Log
    {
        public static void Write(Exception error)
        {
            try
            {
                var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NetSpeed");
                Directory.CreateDirectory(folder);
                var file = Path.Combine(folder, "error.log");
                if (File.Exists(file) && new FileInfo(file).Length > 200000) File.Delete(file);
                File.AppendAllText(file, DateTime.Now.ToString("s") + " " + error + Environment.NewLine);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    internal static class Program
    {
        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);

        [STAThread]
        private static void Main(string[] args)
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            // Without this, work awaited before app.Run() resumes on a background thread, and touching the window from
            // there ends the app.
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(Dispatcher.CurrentDispatcher));
            app.DispatcherUnhandledException += (s, e) => { Log.Write(e.Exception); e.Handled = true; };
            app.Resources.MergedDictionaries.Add((ResourceDictionary)Application.LoadComponent(new Uri("/NetSpeed;component/Theme.xaml", UriKind.Relative)));
            Theme.Apply();

            // Developer option: NetSpeed.exe --snapshot out.png [tab] [light|dark]  draws the window with sample values.
            if (args.Length >= 2 && args[0] == "--snapshot")
            {
                Snapshot(args[1], args.Length > 2 ? int.Parse(args[2]) : 0, args.Length > 3 && args[3] == "light");
                app.Shutdown();
                return;
            }

            // Developer option used by the build's test: install an update from a local zip.
            if (args.Length == 2 && args[0] == "--apply-update") { Updater.Apply(File.ReadAllBytes(args[1])); return; }

            using (var single = new Mutex(true, "NetSpeed.SingleInstance", out bool first))
            {
                // Just after an update the previous copy may still be closing, so wait for it.
                if (!first && args.Length == 1 && args[0] == "--updated")
                {
                    try { first = single.WaitOne(15000); }
                    catch (AbandonedMutexException) { first = true; }
                }
                if (!first) return;
                Updater.Tidy();
                var window = new MainWindow();
                void Open() { window.Show(); window.WindowState = WindowState.Normal; window.Activate(); }
                window.OnWidgetOpen(Open);

                void Page(int index) { window.ShowPage(index); Open(); }
                void Quit() { window.Quitting = true; app.Shutdown(); }
                var entries = new (string title, Action run)[]
                {
                    ("Open NetSpeed", () => Page(0)), ("This PC", () => Page(1)), ("Screen time", () => Page(2)), ("GPU", () => Page(3)),
                    ("Cleaner", () => Page(4)), ("Settings", () => Page(5)),
                    ("Check for updates", async () => await window.CheckForUpdates(true)), ("Quit NetSpeed", Quit),
                };
                ContextMenu BuildMenu()
                {
                    var menu = new ContextMenu();
                    foreach (var entry in entries)
                    {
                        var item = new MenuItem { Header = entry.title };
                        item.Click += (s, e) => entry.run();
                        menu.Items.Add(item);
                    }
                    return menu;
                }
                var trayMenu = BuildMenu();
                var widgetMenu = BuildMenu();
                window.SetWidgetMenu(widgetMenu);
                var tray = new Forms.NotifyIcon
                {
                    Icon = Drawing.Icon.ExtractAssociatedIcon(System.Reflection.Assembly.GetExecutingAssembly().Location),
                    Visible = true, Text = "NetSpeed"
                };
                tray.MouseUp += (s, e) =>
                {
                    if (e.Button == Forms.MouseButtons.Left) { Open(); return; }
                    if (e.Button != Forms.MouseButtons.Right) return;
                    trayMenu.Placement = System.Windows.Controls.Primitives.PlacementMode.MousePoint;
                    trayMenu.IsOpen = true;
                    // Bring the menu to the front, so it closes when you click elsewhere.
                    if (PresentationSource.FromVisual(trayMenu) is System.Windows.Interop.HwndSource source) SetForegroundWindow(source.Handle);
                };
                var tooltip = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
                tooltip.Tick += (s, e) => tray.Text = window.Tooltip.Length > 63 ? window.Tooltip.Substring(0, 63) : window.Tooltip;
                tooltip.Start();

                // Closing the window only hides it, so say where the app went, once.
                window.HiddenToTray += () =>
                {
                    if (Settings.Get("trayHint", false)) return;
                    Settings.Set("trayHint", true);
                    tray.ShowBalloonTip(6000, "NetSpeed is still running", "Click its tray icon to open it again, or right-click to quit.", Forms.ToolTipIcon.Info);
                };

                window.RestartRequested += Quit;
                // Look for a newer build shortly after starting, then a few times a day.
                var updates = new DispatcherTimer { Interval = TimeSpan.FromSeconds(15) };
                updates.Tick += async (s, e) =>
                {
                    updates.Interval = TimeSpan.FromHours(6);
                    if (Settings.Get("autoUpdate", true)) await window.CheckForUpdates(false);
                };
                updates.Start();

                Open();
                window.Start();
                app.Exit += (s, e) => { window.Save(); tray.Dispose(); };
                app.Run();
            }
        }

        private static void Snapshot(string path, int tab, bool light)
        {
            var window = new MainWindow { WindowStartupLocation = WindowStartupLocation.Manual, Left = 0, Top = 0 };
            Theme.Apply(!light);
            if (tab == 1) window.Height = 1300;   // the whole This PC page in one picture
            window.Sample(tab);
            window.Show();
            window.UpdateLayout();
            // Let layout and rendering finish before taking the picture.
            var frame = new DispatcherFrame();
            var wait = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            wait.Tick += (s, e) => { wait.Stop(); frame.Continue = false; };
            wait.Start();
            Dispatcher.PushFrame(frame);

            var root = (FrameworkElement)window.Content;
            double width = root.ActualWidth + 28, height = root.ActualHeight + 28;
            var picture = new DrawingVisual();
            using (var context = picture.RenderOpen())
            {
                context.DrawRectangle(window.Background, null, new Rect(0, 0, width, height));
                context.DrawRectangle(new VisualBrush(root), null, new Rect(14, 14, root.ActualWidth, root.ActualHeight));
            }
            var bitmap = new RenderTargetBitmap((int)(width * 2), (int)(height * 2), 192, 192, PixelFormats.Pbgra32);
            bitmap.Render(picture);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(bitmap));
            using (var file = File.Create(path)) png.Save(file);
            window.Quitting = true;
            window.Close();
        }
    }
}
