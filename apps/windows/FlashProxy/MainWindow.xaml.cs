using FlashProxy.Models;
using FlashProxy.Platform;
using FlashProxy.Views;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;

namespace FlashProxy;

public sealed partial class MainWindow : Window
{
    private readonly WindowLifetimeService _lifetime = new();

    public MainWindow()
    {
        InitializeComponent();
        Title = Services.I18nCatalog.Shared.T("app.title");
        AppWindow.Resize(new Windows.Graphics.SizeInt32(1060, 720));
        AppWindow.Closing += OnClosing;
        Shell.Navigate(PageId.Rules);
    }

    public void ShowPage(PageId page) => Shell.Navigate(page);

    public void ShowAndActivate() => _lifetime.ShowAndActivate(() =>
    {
        AppWindow.Show();
        Activate();
    });

    public void ActivateExisting() => ShowAndActivate();

    public void AllowClose() => _lifetime.AllowClose = true;

    private void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (!_lifetime.ShouldHideInstead())
        {
            return;
        }
        args.Cancel = true;
        _lifetime.Hide(() => AppWindow.Hide());
    }
}
