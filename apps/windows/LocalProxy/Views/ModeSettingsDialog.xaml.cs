using LocalProxy.Models;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class ModeSettingsDialog : ContentDialog
{
    private ProxyMode _mode;
    private bool _suppress;

    public ModeSettingsDialog()
    {
        InitializeComponent();
    }

    public async Task ShowAsync(ProxyMode mode, bool focusPort = false)
    {
        _mode = mode;
        Title = mode == ProxyMode.A ? "域名转发设置" : "本地服务转发设置";
        PortTitle.Text = mode == ProxyMode.A ? "代理监听端口" : "本地监听端口";
        SystemProxy.Visibility = mode == ProxyMode.A ? Visibility.Visible : Visibility.Collapsed;
        CertButton.Visibility = mode == ProxyMode.A ? Visibility.Visible : Visibility.Collapsed;
        Bind();
        App.Rules.PropertyChanged += OnRulesChanged;
        try
        {
            if (focusPort)
            {
                Opened += FocusOnOpen;
            }
            await ShowAsync();
            FinishPort();
        }
        finally
        {
            Opened -= FocusOnOpen;
            App.Rules.PropertyChanged -= OnRulesChanged;
        }
    }

    private void FocusOnOpen(ContentDialog sender, ContentDialogOpenedEventArgs args) =>
        PortBox.Focus(FocusState.Programmatic);

    public void FocusPort() => PortBox.Focus(FocusState.Programmatic);

    private void OnRulesChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e) => Bind();

    private void Bind()
    {
        _suppress = true;
        var rules = App.Rules;
        PortBox.Text = _mode == ProxyMode.A ? rules.ProxyPortText : rules.PortText;
        Cors.IsChecked = _mode == ProxyMode.A
            ? rules.Draft.Candidate.ModeA.InjectCors
            : rules.Draft.Candidate.ModeB.InjectCors;
        if (_mode == ProxyMode.A)
        {
            SystemProxy.IsChecked = rules.Draft.Candidate.ModeA.SystemProxyEnabled;
            CertButton.Content = "根证书 · " + PhaseText.TrustTitle(App.Certificates.State);
            var issue = rules.ProxyPortIssue;
            PortFeedback.Text = issue ?? "";
            PortFeedback.Visibility = string.IsNullOrEmpty(issue) ? Visibility.Collapsed : Visibility.Visible;
        }
        else
        {
            var issue = rules.PortIssue;
            PortFeedback.Text = issue ?? "";
            PortFeedback.Visibility = string.IsNullOrEmpty(issue) ? Visibility.Collapsed : Visibility.Visible;
        }
        _suppress = false;
    }

    private void Port_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (_suppress) return;
        if (_mode == ProxyMode.A) App.Rules.EditProxyPort(PortBox.Text);
        else App.Rules.EditPort(PortBox.Text);
    }

    private void Port_LostFocus(object sender, RoutedEventArgs e) => FinishPort();

    private void FinishPort()
    {
        if (_mode == ProxyMode.A) App.Rules.FinishProxyPortEdit();
        else App.Rules.FinishPortEdit();
        Bind();
    }

    private void Cors_Changed(object sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        App.Rules.SetCors(_mode, Cors.IsChecked == true);
    }

    private void SystemProxy_Changed(object sender, RoutedEventArgs e)
    {
        if (_suppress || _mode != ProxyMode.A) return;
        App.Rules.SetSystemProxy(SystemProxy.IsChecked == true);
    }

    private async void Cert_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new CertificateDialog { XamlRoot = XamlRoot };
        await dialog.ShowAsync(App.Certificates);
        Bind();
    }
}
