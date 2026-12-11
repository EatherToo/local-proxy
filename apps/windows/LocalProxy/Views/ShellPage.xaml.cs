using LocalProxy.Models;
using LocalProxy.Services;
using Microsoft.UI.Xaml.Controls;
using WinRT.Interop;

namespace LocalProxy.Views;

public sealed partial class ShellPage : Page
{
    private readonly RulesPage _rules = new();
    private readonly RuntimePage _runtime = new();
    private readonly LogsPage _logs = new();
    public PageId SelectedPage { get; private set; } = PageId.Rules;

    public ShellPage()
    {
        InitializeComponent();
        ApplyLocalization();
        Navigate(PageId.Rules);
    }

    public void ApplyLocalization()
    {
        var i18n = I18nCatalog.Shared;
        Nav.PaneTitle = i18n.T("app.title");
        RulesItem.Content = i18n.T("nav.rules");
        RuntimeItem.Content = i18n.T("nav.runtime");
        LogsItem.Content = i18n.T("nav.logs");
        LanguageItem.Content = i18n.T("nav.language");
        HelpItem.Content = i18n.T("help.nav");
        _rules.ApplyLocalization();
    }

    public void Navigate(PageId page)
    {
        SelectedPage = page;
        App.Store.Select(page);
        Host.Content = page switch
        {
            PageId.Runtime => _runtime,
            PageId.Logs => _logs,
            _ => _rules,
        };
        Nav.SelectedItem = page switch
        {
            PageId.Runtime => RuntimeItem,
            PageId.Logs => LogsItem,
            _ => RulesItem,
        };
    }

    private async void Nav_ItemInvoked(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        var tag = (args.InvokedItemContainer as NavigationViewItem)?.Tag as string;
        if (tag == "help")
        {
            var help = new RulesHelpDialog { XamlRoot = XamlRoot };
            await help.ShowAsync();
            return;
        }
        if (tag == "language" || args.IsSettingsInvoked)
        {
            var dialog = new LanguageDialog { XamlRoot = XamlRoot };
            if (App.Current is App app && app.WindowHandle is { } hwnd)
            {
                dialog.WindowHandle = hwnd;
            }
            await dialog.ShowAsync();
            ApplyLocalization();
            return;
        }
        Navigate(tag switch
        {
            "runtime" => PageId.Runtime,
            "logs" => PageId.Logs,
            _ => PageId.Rules,
        });
    }
}
