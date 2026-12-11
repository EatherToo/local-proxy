using LocalProxy.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class LogsPage : Page
{
    public LogsPage()
    {
        InitializeComponent();
        var i18n = Services.I18nCatalog.Shared;
        PageTitle.Text = i18n.T("logs.title");
        PageSubtitle.Text = i18n.T("logs.page_subtitle");
        FollowBox.Content = i18n.T("logs.follow");
        ClearButton.Content = i18n.T("logs.clear");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(LogList, i18n.T("logs.title"));
        App.Logs.PropertyChanged += (_, _) => Bind(App.Logs);
        Bind(App.Logs);
    }

    public void Bind(LogsViewModel logs)
    {
        var i18n = Services.I18nCatalog.Shared;
        FollowBox.IsChecked = logs.IsFollowing;
        Pending.Text = logs.Stale
            ? i18n.T("connection.stale")
            : logs.PendingNew > 0 ? $"{logs.PendingNew} {i18n.T("logs.pending")}" : "";
        LogList.ItemsSource = null;
        LogList.ItemsSource = logs.Records;
        if (logs.IsFollowing)
        {
            ScrollToLatest();
        }
    }

    public void ScrollToLatest()
    {
        if (LogList.Items.Count > 0)
        {
            LogList.ScrollIntoView(LogList.Items[^1]);
        }
    }

    private void Follow_Changed(object sender, RoutedEventArgs e)
    {
        App.Logs.IsFollowing = FollowBox.IsChecked == true;
    }

    private async void Clear_Click(object sender, RoutedEventArgs e)
    {
        // Clearing waits for a successful command. There is no queue on this page until the session is attached.
        await Task.CompletedTask;
    }
}
