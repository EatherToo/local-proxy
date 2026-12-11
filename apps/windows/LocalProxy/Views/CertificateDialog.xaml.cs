using LocalProxy.Models;
using LocalProxy.Platform;
using LocalProxy.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace LocalProxy.Views;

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
        var title = PhaseText.TrustTitle(_model.State);
        StateText.Text = title;
        SubjectText.Text = string.IsNullOrWhiteSpace(_model.Subject) ? "—" : _model.Subject!;
        FingerprintText.Text = string.IsNullOrEmpty(_model.Fingerprint) ? "尚未生成" : _model.Fingerprint;
        OperationText.Text = _model.OperationPhase switch
        {
            "running" => "正在处理…",
            "failed" => string.IsNullOrWhiteSpace(_model.ReasonCode) ? "操作失败" : _model.ReasonCode!,
            _ => "",
        };
        HintText.Text = "生成后可安装到本机信任库，或导出公钥给浏览器手动导入。";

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
        OperationText.Text = "指纹已复制";
    }

    private void Generate_Click(object sender, RoutedEventArgs e)
    {
        OperationText.Text = "请在本机完成生成流程";
        Render();
    }

    private void Install_Click(object sender, RoutedEventArgs e)
    {
        if (_model == null || string.IsNullOrEmpty(_model.Fingerprint))
        {
            OperationText.Text = "无法确认";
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
            OperationText.Text = "尚未导出公钥";
            return;
        }
        _ = ClipboardService.CopyTextAsync(_model.ExportedPem);
        OperationText.Text = "公钥已复制，请保存为 PEM 文件";
    }
}
