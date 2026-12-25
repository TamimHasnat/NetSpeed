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
        private readonly TextBlock label = new TextBlock { Foreground = Brushes.White, FontSize = 12, Text = "NetSpeed" };
        public event Action Open;

        public Widget()
        {
            WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent;
            Topmost = true; ShowInTaskbar = false; ShowActivated = false; SizeToContent = SizeToContent.WidthAndHeight;
            Cursor = Cursors.Hand;
            Content = new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(0xE6, 0x1E, 0x1F, 0x22)),
                CornerRadius = new CornerRadius(6), Padding = new Thickness(10, 4, 10, 4), Child = label
            };
            Left = Settings.Get("widgetX", (int)SystemParameters.WorkArea.Right - 210);
            Top = Settings.Get("widgetY", (int)SystemParameters.WorkArea.Bottom - 34);
            MouseLeftButtonDown += (s, e) =>
            {
                if (e.ClickCount == 2) { Open?.Invoke(); return; }
                DragMove();
                Settings.Set("widgetX", (int)Left); Settings.Set("widgetY", (int)Top);
            };
        }

        public string Text { set => label.Text = value; }
        public void Subscribe(Action open) => Open += open;
    }

    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };

            // Developer option: NetSpeed.exe --snapshot out.png [tab]  draws the window with sample values.
            if (args.Length >= 2 && args[0] == "--snapshot")
            {
                Snapshot(args[1], args.Length > 2 ? int.Parse(args[2]) : 0);
                app.Shutdown();
                return;
            }

            using (var single = new Mutex(true, "NetSpeed.SingleInstance", out bool first))
            {
                if (!first) return;
                var window = new MainWindow();
                void Open() { window.Show(); window.WindowState = WindowState.Normal; window.Activate(); }
                window.OnWidgetOpen(Open);

                void Page(int index) { window.ShowPage(index); Open(); }
                void Quit() { window.Quitting = true; app.Shutdown(); }
                var entries = new (string title, Action run)[]
                {
                    ("Open NetSpeed", () => Page(0)), ("Screen time", () => Page(1)), ("GPU", () => Page(2)),
                    ("Cleaner", () => Page(3)), ("Settings", () => Page(4)), ("Quit NetSpeed", Quit),
                };
                var menu = new Forms.ContextMenuStrip();
                var widgetMenu = new ContextMenu();
                foreach (var entry in entries)
                {
                    menu.Items.Add(entry.title, null, (s, e) => entry.run());
                    var item = new MenuItem { Header = entry.title };
                    item.Click += (s, e) => entry.run();
                    widgetMenu.Items.Add(item);
                }
                window.SetWidgetMenu(widgetMenu);
                var tray = new Forms.NotifyIcon
                {
                    Icon = Drawing.Icon.ExtractAssociatedIcon(System.Reflection.Assembly.GetExecutingAssembly().Location),
                    ContextMenuStrip = menu, Visible = true, Text = "NetSpeed"
                };
                tray.DoubleClick += (s, e) => Open();
                var tooltip = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
                tooltip.Tick += (s, e) => tray.Text = window.Tooltip.Length > 63 ? window.Tooltip.Substring(0, 63) : window.Tooltip;
                tooltip.Start();

                window.Start();
                Open();
                app.Exit += (s, e) => { window.Save(); tray.Dispose(); };
                app.Run();
            }
        }

        private static void Snapshot(string path, int tab)
        {
            var window = new MainWindow { WindowStartupLocation = WindowStartupLocation.Manual, Left = 0, Top = 0 };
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
