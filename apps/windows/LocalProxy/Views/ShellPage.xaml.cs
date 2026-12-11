using LocalProxy.Models;
using Microsoft.UI.Xaml.Controls;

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
        Navigate(PageId.Rules);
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

    private void Nav_ItemInvoked(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        var tag = (args.InvokedItemContainer as NavigationViewItem)?.Tag as string;
        Navigate(tag switch
        {
            "runtime" => PageId.Runtime,
            "logs" => PageId.Logs,
            _ => PageId.Rules,
        });
    }
}
