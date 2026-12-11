using LocalProxy.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class LogsPage : Page
{
    public LogsPage()
    {
        InitializeComponent();
        App.Logs.PropertyChanged += (_, _) => Bind(App.Logs);
        Bind(App.Logs);
    }

    public void Bind(LogsViewModel logs)
    {
        FollowBox.IsChecked = logs.IsFollowing;
        Pending.Text = logs.Stale ? "连接中断，运行状态待确认" : logs.PendingNew > 0 ? $"{logs.PendingNew} 条新日志" : "";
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
