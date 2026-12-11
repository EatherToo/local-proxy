using LocalProxy.Models;
using LocalProxy.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class RulesPage : Page
{
    private readonly ProxyMode _mode;
    private readonly LaunchAtLoginService _login = new();
    private bool _suppress;
    private string? _displayed;

    private Controls.RuleEditor Editor => Card.RuleEditor;

    public RulesPage(ProxyMode mode)
    {
        _mode = mode;
        InitializeComponent();
        TitleText.Text = mode == ProxyMode.A ? "域名转发" : "本地服务";
        SubtitleText.Text = mode == ProxyMode.A
            ? "按域名将 HTTP/HTTPS 请求转发到后端；可改代理端口并接管系统代理。"
            : "在本机端口按路径前缀转发到后端；可改监听端口。";
        LoginBox.Visibility = mode == ProxyMode.A ? Visibility.Visible : Visibility.Collapsed;
        Editor.TextChanged += (_, _) => Edit(Editor);
        Card.IntentChanged += (_, value) => _ = Toggle(value);
        if (mode == ProxyMode.A)
        {
            Card.PortChanged += (_, text) =>
            {
                if (!_suppress) App.Rules.EditProxyPort(text);
            };
            Card.PortEditFinished += (_, _) => App.Rules.FinishProxyPortEdit();
            Card.UndoPortRequested += (_, _) => App.Rules.UndoProxyPortEdit();
            Card.CertificateRequested += async (_, _) =>
            {
                var dialog = new CertificateDialog { XamlRoot = XamlRoot };
                await dialog.ShowAsync(App.Certificates);
            };
        }
        else
        {
            Card.PortChanged += (_, text) =>
            {
                if (!_suppress) App.Rules.EditPort(text);
            };
            Card.PortEditFinished += (_, _) => App.Rules.FinishPortEdit();
            Card.UndoPortRequested += (_, _) => App.Rules.UndoPortEdit();
        }
        Diagnostics.DiagnosticInvoked += (_, item) => Reveal(item);
        App.Rules.PropertyChanged += (_, _) => Bind(App.Rules);
        App.Modes.PropertyChanged += (_, _) => RenderRuntime();
        App.Certificates.PropertyChanged += (_, _) => RenderRuntime();
        Bind(App.Rules);
    }

    public void Bind(ViewModels.RulesViewModel rules)
    {
        if (_suppress) return;
        _suppress = true;
        Editor.IsEnabled = rules.IsReady;
        var cfg = rules.Draft.Candidate;
        var text = _mode == ProxyMode.A ? cfg.ModeA.RulesText : cfg.ModeB.RulesText;
        if (_displayed != text) Editor.Text = _displayed = text;
        Editor.Diagnostics = rules.Draft.Diagnostics
            .Where(item => _mode == ProxyMode.A ? item.Mode == "a" || item.Mode is null : item.Mode == "b")
            .ToList();
        Diagnostics.ItemsSource = Editor.Diagnostics;
        Preview.Render(rules.Draft.Preview, applied: !rules.Draft.Dirty);
        ApplyButton.IsEnabled = rules.CanApply;
        RestoreButton.IsEnabled = rules.CanRestore;
        SaveStatus.Text = rules.Status;
        if (_mode == ProxyMode.A)
            LoginBox.IsChecked = rules.Draft.Candidate.Platform.LaunchAtLogin;
        Card.Render(_mode, App.Modes, rules, App.Certificates.State);
        _suppress = false;
    }

    private void RenderRuntime() => Card.RenderRuntime(App.Modes, App.Certificates.State);

    public void RestoreEditorFocus() => Editor.Focus(FocusState.Programmatic);

    private void Edit(Controls.RuleEditor editor)
    {
        if (_suppress) return;
        var text = editor.Text;
        // RichEdit uses CR paragraph breaks. Programmatic TextChanged can arrive after SetText.
        if (_displayed?.ReplaceLineEndings("\n") == text) return;
        _displayed = text;
        App.Rules.EditText(_mode, text, editor.IsComposing);
    }

    private async Task Toggle(bool value)
    {
        if (App.Current is not App app)
        {
            Bind(App.Rules);
            return;
        }
        await app.RequestToggleModeAsync(_mode, value);
        Bind(App.Rules);
        RenderRuntime();
    }

    private void Reveal(DiagnosticDto item)
    {
        if (item.Line is not int line || item.Column is not int column || item.EndColumn is not int end)
            return;
        var forThisPage = _mode == ProxyMode.A ? item.Mode is "a" or null : item.Mode == "b";
        if (!forThisPage) return;
        var text = _mode == ProxyMode.A
            ? App.Rules.Draft.Candidate.ModeA.RulesText
            : App.Rules.Draft.Candidate.ModeB.RulesText;
        var span = DiagnosticRange.Span(text, line, column, end);
        Editor.RevealRange(span.Location, span.Length);
    }

    private async void Apply_Click(object sender, RoutedEventArgs e)
    {
        var rules = App.Rules;
        var submittedLocal = rules.PortText;
        var submittedProxy = rules.ProxyPortText;
        await rules.ApplyAsync();
        if (_mode == ProxyMode.A && rules.ProxyPortIssue != null && rules.ProxyPortText == submittedProxy)
            Card.FocusPort();
        else if (_mode == ProxyMode.B && rules.PortIssue != null && rules.PortText == submittedLocal)
            Card.FocusPort();
        if (rules.ConflictRemote is not { } remote) return;
        var dialog = new ConflictDialog { XamlRoot = XamlRoot };
        var choice = await dialog.ShowAsync(remote.Revision, Describe(rules.Draft.Candidate), Describe(remote));
        if (choice != ConflictAction.Cancel) rules.ResolveConflict(keepEdits: choice == ConflictAction.Reapply);
    }

    private void Restore_Click(object sender, RoutedEventArgs e) => App.Rules.RestoreDraft();

    private static string Describe(ConfigV2 cfg) =>
        $"模式 A（端口 {cfg.ModeA.ProxyPort}）\n{cfg.ModeA.RulesText}\n模式 B（端口 {cfg.ModeB.LocalPort}）\n{cfg.ModeB.RulesText}";

    private async void Login_Changed(object sender, RoutedEventArgs e)
    {
        if (_suppress || _mode != ProxyMode.A) return;
        var status = await _login.ReadStatusAsync(App.Rules.Draft.Candidate);
        _suppress = true;
        LoginBox.IsChecked = status.Requested;
        _suppress = false;
    }
}
