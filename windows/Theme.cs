using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;

namespace NetSpeed
{
    /// <summary>Light and dark colours, following Windows unless you choose otherwise.</summary>
    internal static class Theme
    {
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
        public static bool Dark { get; private set; }

        private static bool SystemIsDark()
        {
            using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
                return key?.GetValue("AppsUseLightTheme") is int light && light == 0;
        }

        /// <summary>Appearance: 0 follows Windows, 1 light, 2 dark.</summary>
        public static void Apply(bool? force = null)
        {
            int mode = Settings.Get("appearance", 0);
            Dark = force ?? (mode == 2 || (mode == 0 && SystemIsDark()));
            void Brush(string name, string dark, string light) =>
                Application.Current.Resources[name] = new SolidColorBrush((Color)ColorConverter.ConvertFromString(Dark ? dark : light));
            Brush("Back", "#1C1D20", "#F4F5F7");
            Brush("Surface", "#25272B", "#FFFFFF");
            Brush("Line", "#33363C", "#E3E5EA");
            Brush("Control", "#383B42", "#E9EBEF");
            Brush("Off", "#55585F", "#C5C8CF");
            Brush("Text", "#F3F4F5", "#1B1C1F");
            Brush("Dim", "#A4A8B0", "#5F636B");
            Brush("Accent", "#2F81E8", "#1D6FD8");
            foreach (Window window in Application.Current.Windows) TitleBar(window);
        }

        /// <summary>Makes the window's title bar match.</summary>
        public static void TitleBar(Window window)
        {
            var handle = new WindowInteropHelper(window).Handle;
            if (handle == IntPtr.Zero) return;
            int on = Dark ? 1 : 0;
            DwmSetWindowAttribute(handle, 20, ref on, sizeof(int));
        }

        /// <summary>A small question or notice in the app's own style, instead of the Windows message box.</summary>
        public static bool Ask(Window owner, string message, string confirm, bool cancel = true)
        {
            var dialog = new Window
            {
                Title = "NetSpeed", Owner = owner, Width = 400, SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize,
                WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false, FontFamily = new FontFamily("Segoe UI"), FontSize = 13
            };
            dialog.SetResourceReference(Control.BackgroundProperty, "Back");
            dialog.SetResourceReference(Control.ForegroundProperty, "Text");
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 18, 0, 0) };
            if (cancel) buttons.Children.Add(new Button { Content = "Cancel", IsCancel = true, IsDefault = true, Margin = new Thickness(0, 0, 8, 0) });
            var yes = new Button { Content = confirm, Style = (Style)Application.Current.FindResource("Primary") };
            yes.Click += (s, e) => dialog.DialogResult = true;
            buttons.Children.Add(yes);
            var panel = new StackPanel { Margin = new Thickness(20) };
            panel.Children.Add(new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap });
            panel.Children.Add(buttons);
            dialog.Content = panel;
            dialog.KeyDown += (s, e) => { if (e.Key == Key.Escape) dialog.Close(); };
            dialog.SourceInitialized += (s, e) => TitleBar(dialog);
            return dialog.ShowDialog() == true;
        }
    }
}
