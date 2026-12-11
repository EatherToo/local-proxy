using FlashProxy.Models;
using FlashProxy.ViewModels;
using Microsoft.UI.Xaml.Controls;

namespace FlashProxy.Views;

public sealed partial class RuntimePage : Page
{
    public RuntimePage()
    {
        InitializeComponent();
        var i18n = Services.I18nCatalog.Shared;
        PageTitle.Text = i18n.T("runtime.title");
        PageSubtitle.Text = i18n.T("runtime.page_subtitle");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Requests, i18n.T("runtime.recent_requests"));
        App.Runtime.PropertyChanged += (_, _) => Bind(App.Runtime);
        Bind(App.Runtime);
    }

    public void Bind(RuntimeViewModel runtime)
    {
        var i18n = Services.I18nCatalog.Shared;
        var stale = runtime.Stale ? (" · " + i18n.T("connection.stale")) : "";
        Summary.Text =
            i18n.Format("runtime.summary_a", PhaseText.Title(runtime.PhaseA, runtime.SystemProxyA), runtime.ListenA ?? "-") + "\n" +
            i18n.Format("runtime.summary_b", PhaseText.Title(runtime.PhaseB), runtime.ListenB ?? "-") + "\n" +
            i18n.Format("runtime.summary_counters", runtime.ActiveConnections, runtime.TotalRequests) + stale;
        Requests.ItemsSource = null;
        Requests.ItemsSource = runtime.Requests;
    }
}
