using FlashProxy.Models;
using FlashProxy.Platform;
using FlashProxy.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace FlashProxy.Views;

public sealed partial class CertificateDialog : ContentDialog
{
    private CertificateViewModel? _model;

    public CertificateDialog()
    {
        InitializeComponent();
    }

    public async Task ShowAsync(CertificateViewModel model)
    {
        if (XamlRoot == null)
        {
            throw new InvalidOperationException("xaml_root");
        }
        _model = model;
        Render();
        await ((ContentDialog)this).ShowAsync();
    }

    private void Render()
    {
        if (_model == null) return;
        var i18n = Services.I18nCatalog.Shared;
        Title = i18n.T("cert.panel");
        PrimaryButtonText = i18n.T("cert.done");
        var title = PhaseText.TrustTitle(_model.State);
        StateText.Text = title;
        SubjectText.Text = string.IsNullOrWhiteSpace(_model.Subject) ? "—" : _model.Subject!;
        FingerprintText.Text = string.IsNullOrEmpty(_model.Fingerprint) ? i18n.T("cert.state.not_created") : _model.Fingerprint;
        OperationText.Text = _model.OperationPhase switch
        {
            "running" => i18n.T("cert.processing"),
            "failed" => string.IsNullOrWhiteSpace(_model.ReasonCode) ? i18n.T("error.operation_failed") : _model.ReasonCode!,
            _ => "",
        };
        HintText.Text = i18n.T("cert.hint");
        GenerateButton.Content = i18n.T("cert.generate");
        ExportButton.Content = i18n.T("cert.export");
        UninstallButton.Content = i18n.T("cert.uninstall");
        InstallButton.Content = i18n.T("cert.install");

        var created = !string.IsNullOrEmpty(_model.Fingerprint) ||
                      _model.State is CaTrustState.Untrusted or CaTrustState.Trusted;
        InstallButton.IsEnabled = created && _model.State != CaTrustState.Trusted;
        UninstallButton.IsEnabled = created && _model.State == CaTrustState.Trusted;
        ExportButton.IsEnabled = created;
        GenerateButton.IsEnabled = true;

        ApplyTrustChrome(_model.State);
    }

    private void ApplyTrustChrome(CaTrustState state)
    {
        var cautionBg = (Brush)Application.Current.Resources["SystemFillColorCautionBackgroundBrush"];
        var cautionFg = (Brush)Application.Current.Resources["SystemFillColorCautionBrush"];
        var successBg = (Brush)Application.Current.Resources["SystemFillColorSuccessBackgroundBrush"];
        var successFg = (Brush)Application.Current.Resources["SystemFillColorSuccessBrush"];
        var criticalBg = (Brush)Application.Current.Resources["SystemFillColorCriticalBackgroundBrush"];
        var criticalFg = (Brush)Application.Current.Resources["SystemFillColorCriticalBrush"];
        var subtleBg = (Brush)Application.Current.Resources["SubtleFillColorSecondaryBrush"];
        var subtleFg = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"];

        switch (state)
        {
            case CaTrustState.Trusted:
                HeroBadge.Background = successBg;
                HeroIcon.Foreground = successFg;
                HeroIcon.Glyph = "\uE73E";
                StatusPill.Background = successBg;
                StateText.Foreground = successFg;
                break;
            case CaTrustState.Error:
                HeroBadge.Background = criticalBg;
                HeroIcon.Foreground = criticalFg;
                HeroIcon.Glyph = "\uE783";
                StatusPill.Background = criticalBg;
                StateText.Foreground = criticalFg;
                break;
            case CaTrustState.NotCreated:
                HeroBadge.Background = subtleBg;
                HeroIcon.Foreground = subtleFg;
                HeroIcon.Glyph = "\uE72E";
                StatusPill.Background = subtleBg;
                StateText.Foreground = subtleFg;
                break;
            default:
                HeroBadge.Background = cautionBg;
                HeroIcon.Foreground = cautionFg;
                HeroIcon.Glyph = "\uE7BA";
                StatusPill.Background = cautionBg;
                StateText.Foreground = cautionFg;
                break;
        }
    }

    private void Copy_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(_model?.Fingerprint)) return;
        _ = ClipboardService.CopyTextAsync(_model.Fingerprint);
        OperationText.Text = Services.I18nCatalog.Shared.T("cert.copied");
    }

    private void Generate_Click(object sender, RoutedEventArgs e)
    {
        OperationText.Text = Services.I18nCatalog.Shared.T("cert.manual_flow");
        Render();
    }

    private void Install_Click(object sender, RoutedEventArgs e)
    {
        if (_model == null || string.IsNullOrEmpty(_model.Fingerprint))
        {
            OperationText.Text = Services.I18nCatalog.Shared.T("cert.state.unknown");
            return;
        }
        _model.NoteOperation("running");
        Render();
    }

    private void Uninstall_Click(object sender, RoutedEventArgs e)
    {
        Render();
    }

    private void Export_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(_model?.ExportedPem))
        {
            OperationText.Text = Services.I18nCatalog.Shared.T("cert.export_pending");
            return;
        }
        _ = ClipboardService.CopyTextAsync(_model.ExportedPem);
        OperationText.Text = Services.I18nCatalog.Shared.T("cert.export_copied");
    }
}
