using LocalProxy.Models;
using LocalProxy.ViewModels;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class RuntimePage : Page
{
    public RuntimePage()
    {
        InitializeComponent();
        App.Runtime.PropertyChanged += (_, _) => Bind(App.Runtime);
        Bind(App.Runtime);
    }

    public void Bind(RuntimeViewModel runtime)
    {
        var stale = runtime.Stale ? " · 连接中断，运行状态待确认" : "";
        Summary.Text = $"域名转发（A）　{PhaseText.Title(runtime.PhaseA, runtime.SystemProxyA)}  {runtime.ListenA ?? "-"}\n" +
                       $"本地服务转发（B）　{PhaseText.Title(runtime.PhaseB)}  {runtime.ListenB ?? "-"}\n" +
                       $"活动连接 {runtime.ActiveConnections}   总请求 {runtime.TotalRequests}{stale}";
        Requests.ItemsSource = null;
        Requests.ItemsSource = runtime.Requests;
    }
}
