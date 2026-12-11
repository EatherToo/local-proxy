using LocalProxy.Models;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class ShellPage : Page
{
    private readonly RulesPage _modeA = new(ProxyMode.A);
    private readonly RulesPage _modeB = new(ProxyMode.B);
    private readonly RuntimePage _runtime = new();
    private readonly LogsPage _logs = new();
    public PageId SelectedPage { get; private set; } = PageId.ModeA;

    public ShellPage()
    {
        InitializeComponent();
        Navigate(PageId.ModeA);
    }

    public void Navigate(PageId page)
    {
        SelectedPage = page;
        App.Store.Select(page);
        Host.Content = page switch
        {
            PageId.ModeB => _modeB,
            PageId.Runtime => _runtime,
            PageId.Logs => _logs,
            _ => _modeA,
        };
        Nav.SelectedItem = page switch
        {
            PageId.ModeB => ModeBItem,
            PageId.Runtime => RuntimeItem,
            PageId.Logs => LogsItem,
            _ => ModeAItem,
        };
    }

    private void Nav_ItemInvoked(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        var tag = (args.InvokedItemContainer as NavigationViewItem)?.Tag as string;
        Navigate(tag switch
        {
            "modeB" => PageId.ModeB,
            "runtime" => PageId.Runtime,
            "logs" => PageId.Logs,
            _ => PageId.ModeA,
        });
    }
}
