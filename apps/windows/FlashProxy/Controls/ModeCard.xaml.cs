using FlashProxy.Models;
using FlashProxy.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace FlashProxy.Controls;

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
        var i18n = Services.I18nCatalog.Shared;
        var isA = mode == ProxyMode.A;
        var draft = rules.Draft;
        TitleText.Text = isA ? i18n.T("mode.a.title_letter") : i18n.T("mode.b.title_letter");
        Description.Text = isA ? i18n.T("mode.a.description") : i18n.T("mode.b.description");
        Syntax.Text = isA ? i18n.T("mode.a.syntax") : i18n.T("mode.b.syntax");
        AutomationProperties.SetName(Intent, isA ? i18n.T("mode.a.switch_a11y") : i18n.T("mode.b.switch_a11y"));
        Editor.SetAccessibleName(isA ? i18n.T("a11y.rules_editor.a") : i18n.T("a11y.rules_editor.b"));
        Cors.Content = i18n.T("mode.cors_long");
        SystemProxy.Content = i18n.T("mode.system_proxy_long");
        UndoPortButton.Content = i18n.T("mode.undo_port");
        Intent.OnContent = i18n.T("mode.intent_on");
        Intent.OffContent = i18n.T("mode.intent_off");
        Cors.IsChecked = isA ? draft.Candidate.ModeA.InjectCors : draft.Candidate.ModeB.InjectCors;
        SystemProxy.Visibility = isA ? Visibility.Visible : Visibility.Collapsed;
        SystemProxy.IsChecked = draft.Candidate.ModeA.SystemProxyEnabled;
        PortPanel.Visibility = Visibility.Visible;
        PortTitle.Text = isA ? i18n.T("mode.proxy_port") : i18n.T("mode.port");
        PortHint.Text = isA ? i18n.T("mode.port_hint_a") : i18n.T("mode.port_hint_b");
        AutomationProperties.SetName(PortBox, PortTitle.Text);
        AutomationProperties.SetHelpText(PortBox, i18n.T("mode.port_help"));
        AutomationProperties.SetName(FaultText, i18n.T("mode.fault_a11y"));
        PortBox.IsEnabled = rules.IsReady;
        var portText = isA ? rules.ProxyPortText : rules.PortText;
        if (PortBox.Text != portText) PortBox.Text = portText;
        string feedback;
        if (isA)
        {
            feedback = rules.ProxyPortIssue ?? "";
            UndoPortButton.Visibility = rules.CanUndoProxyPort ? Visibility.Visible : Visibility.Collapsed;
        }
        else
        {
            feedback = rules.PortIssue ?? "";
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
        var i18n = Services.I18nCatalog.Shared;
        var isA = _mode == ProxyMode.A;
        Badge.Text = i18n.Format("mode.runtime_badge", PhaseText.Title(modes.Phase(_mode), isA ? modes.SystemProxyA : null));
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
        var listen = (isA ? modes.ListenA : modes.ListenB) ?? i18n.T("mode.listen_none");
        Address.Text = i18n.Format("mode.listen_current", listen);
        CertButton.Content = i18n.Format("mode.cert_button", PhaseText.TrustTitle(certificate));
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
