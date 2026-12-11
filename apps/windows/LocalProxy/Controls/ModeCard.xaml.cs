using LocalProxy.Models;
using LocalProxy.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace LocalProxy.Controls;

public sealed partial class ModeCard : Microsoft.UI.Xaml.Controls.UserControl
{
    private bool _suppress;
    private ProxyMode _mode = ProxyMode.A;

    public event EventHandler<bool>? IntentChanged;
    public event EventHandler<string>? PortChanged;
    public event EventHandler? PortEditFinished;
    public event EventHandler? UndoPortRequested;
    public event EventHandler? CertificateRequested;
    public RuleEditor RuleEditor => Editor;
    public void FocusPort() => PortBox.Focus(FocusState.Programmatic);

    public ModeCard()
    {
        InitializeComponent();
    }

    public void SetShowsEditor(bool show)
    {
        RulesSection.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        Description.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
    }

    public void Render(ProxyMode mode, ModeViewModel modes, RulesViewModel rules, CaTrustState certificate)
    {
        _mode = mode;
        _suppress = true;
        var isA = mode == ProxyMode.A;
        var draft = rules.Draft;
        TitleText.Text = isA ? "域名转发（A）" : "本地服务转发（B）";
        Description.Text = isA ? "通过本机代理，将匹配的 HTTPS 域名转发到指定后端。" :
            "通过本机 HTTP 地址访问后端，按路径前缀选择服务，无需安装证书。";
        Syntax.Text = isA ? "格式：后端地址  HTTPS 入口域名" : "格式：后端地址  本地入口（可含路径前缀）";
        AutomationProperties.SetName(Intent, TitleText.Text + "启动意图");
        Editor.SetAccessibleName(TitleText.Text + "规则编辑器");
        Cors.IsChecked = isA ? draft.Candidate.ModeA.InjectCors : draft.Candidate.ModeB.InjectCors;
        SystemProxy.Visibility = isA ? Visibility.Visible : Visibility.Collapsed;
        SystemProxy.IsChecked = draft.Candidate.ModeA.SystemProxyEnabled;
        PortPanel.Visibility = Visibility.Visible;
        PortTitle.Text = isA ? "代理监听端口" : "本地监听端口";
        PortHint.Text = isA
            ? "仅监听本机。端口范围 1024–65535，默认 10088，不得与 B 相同。"
            : "仅监听本机。端口范围 1024–65535，默认 10087，不得与 A 相同。";
        var portName = isA ? "代理监听端口" : "本地监听端口";
        AutomationProperties.SetName(PortBox, portName);
        AutomationProperties.SetHelpText(PortBox, "输入 1024 至 65535 的整数，点击应用后生效");
        PortBox.IsEnabled = rules.IsReady;
        var portText = isA ? rules.ProxyPortText : rules.PortText;
        if (PortBox.Text != portText) PortBox.Text = portText;
        string feedback;
        if (isA)
        {
            feedback = rules.ProxyPortIssue ?? (rules.CanUndoProxyPort ? "代理端口已写入草稿，应用后生效。" : "");
            UndoPortButton.Visibility = rules.CanUndoProxyPort ? Visibility.Visible : Visibility.Collapsed;
        }
        else
        {
            feedback = rules.PortIssue ?? (rules.CanUndoPort ? $"已在草稿中更新 {draft.PortAffectedLines} 行入口。" : "");
            UndoPortButton.Visibility = rules.CanUndoPort ? Visibility.Visible : Visibility.Collapsed;
        }
        PortFeedback.Text = feedback;
        PortFeedback.Visibility = feedback.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        CertButton.Visibility = isA ? Visibility.Visible : Visibility.Collapsed;
        RenderRuntime(modes, certificate);
    }

    public void RenderRuntime(ModeViewModel modes, CaTrustState certificate)
    {
        _suppress = true;
        var isA = _mode == ProxyMode.A;
        Badge.Text = "运行状态：" + PhaseText.Title(modes.Phase(_mode), isA ? modes.SystemProxyA : null);
        Intent.IsOn = modes.Intent(_mode);
        Intent.IsEnabled = !modes.IsPending(_mode) && modes.Phase(_mode) is not (RuntimePhase.Starting or RuntimePhase.Stopping);
        var fault = modes.FaultText(_mode);
        if (string.IsNullOrWhiteSpace(fault))
        {
            FaultText.Text = "";
            FaultText.Visibility = Visibility.Collapsed;
        }
        else
        {
            FaultText.Text = fault;
            FaultText.Visibility = Visibility.Visible;
        }
        Address.Text = "当前监听：" + ((isA ? modes.ListenA : modes.ListenB) ?? "暂无已报告的地址");
        CertButton.Content = "根证书 · " + PhaseText.TrustTitle(certificate);
        _suppress = false;
    }

    private void Intent_Toggled(object sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        IntentChanged?.Invoke(this, Intent.IsOn);
    }

    private void Port_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (!_suppress) PortChanged?.Invoke(this, PortBox.Text);
    }

    private void Port_LostFocus(object sender, RoutedEventArgs e)
    {
        if (!_suppress) PortEditFinished?.Invoke(this, EventArgs.Empty);
    }

    private void Port_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Enter) return;
        PortEditFinished?.Invoke(this, EventArgs.Empty);
        e.Handled = true;
    }

    private void UndoPort_Click(object sender, RoutedEventArgs e) => UndoPortRequested?.Invoke(this, EventArgs.Empty);

    private void Cert_Click(object sender, RoutedEventArgs e) => CertificateRequested?.Invoke(this, EventArgs.Empty);
}
