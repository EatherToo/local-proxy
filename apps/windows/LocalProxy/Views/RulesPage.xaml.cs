using LocalProxy.Models;
using LocalProxy.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public sealed partial class RulesPage : Page
{
    private readonly LaunchAtLoginService _login = new();
    private bool _suppress;
    private string? _displayed;
    private bool _suppressGroupSelection;

    public RulesPage()
    {
        InitializeComponent();
        ApplyLocalization();
        Editor.TextChanged += (_, _) => Edit(Editor);
        Diagnostics.DiagnosticInvoked += (_, item) => Reveal(item);
        App.Rules.PropertyChanged += (_, _) => Bind(App.Rules);
        App.Modes.PropertyChanged += (_, _) => RenderRuntime();
        App.Certificates.PropertyChanged += (_, _) => RenderRuntime();
        Bind(App.Rules);
        RenderRuntime();
    }

    public void ApplyLocalization()
    {
        var i18n = I18nCatalog.Shared;
        TitleA.Text = i18n.T("mode.a.short");
        TitleB.Text = i18n.T("mode.b.short");
        SettingsA.Content = i18n.T("mode.settings");
        SettingsB.Content = i18n.T("mode.settings");
        AutomationProperties.SetName(IntentA, i18n.T("mode.a.switch_a11y"));
        AutomationProperties.SetName(IntentB, i18n.T("mode.b.switch_a11y"));
        GroupTitle.Text = i18n.T("group.title");
        AutomationProperties.SetName(GroupList, i18n.T("group.title"));
        AddGroupButton.Content = i18n.T("group.add");
        RenameGroupButton.Content = i18n.T("group.rename");
        DeleteGroupButton.Content = i18n.T("group.delete");
        PreviewExpander.Header = i18n.T("preview.header");
        LoginBox.Content = i18n.T("login.at_startup");
        RestoreButton.Content = i18n.T("save.revert");
        ApplyButton.Content = i18n.T("rules.apply");
        AutomationProperties.SetHelpText(ApplyButton, i18n.T("rules.apply_tooltip"));
    }

    public void Bind(ViewModels.RulesViewModel rules)
    {
        if (_suppress) return;
        _suppress = true;
        Editor.IsEnabled = rules.IsReady;
        var text = rules.SelectedGroup?.RulesText ?? "";
        if (_displayed != text) Editor.Text = _displayed = text;
        var gid = rules.SelectedGroupId;
        Editor.Diagnostics = rules.Draft.Diagnostics
            .Where(item => item.GroupId is null || item.GroupId == gid)
            .ToList();
        Diagnostics.ItemsSource = Editor.Diagnostics;
        Preview.Render(rules.Draft.Preview, applied: !rules.Draft.Dirty);
        ApplyButton.IsEnabled = rules.CanApply;
        RestoreButton.IsEnabled = rules.CanRestore;
        SaveStatus.Text = rules.Status;
        LoginBox.IsChecked = rules.Draft.Candidate.Platform.LaunchAtLogin;
        ReloadGroups(rules);
        DeleteGroupButton.IsEnabled = rules.Draft.Candidate.RuleGroups.Count > 1;
        _suppress = false;
        RenderRuntime();
    }

    private void ReloadGroups(ViewModels.RulesViewModel rules)
    {
        _suppressGroupSelection = true;
        GroupList.Items.Clear();
        foreach (var group in rules.Draft.Candidate.RuleGroups)
        {
            var applied = rules.AppliedConfig?.RuleGroups.FirstOrDefault(g => g.Id == group.Id)?.Enabled == true;
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            row.Children.Add(new TextBlock
            {
                Text = "●",
                Foreground = applied
                    ? (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["SystemFillColorSuccessBrush"]
                    : (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["TextFillColorTertiaryBrush"],
                VerticalAlignment = VerticalAlignment.Center,
                FontSize = 10,
            });
            row.Children.Add(new TextBlock
            {
                Text = group.Name,
                VerticalAlignment = VerticalAlignment.Center,
                Width = 70,
                TextTrimming = TextTrimming.CharacterEllipsis,
                FontSize = 12,
            });
            var toggle = new ToggleSwitch
            {
                IsOn = group.Enabled,
                OnContent = "",
                OffContent = "",
                Tag = group.Id,
                MinWidth = 0,
            };
            toggle.Toggled += GroupEnable_Toggled;
            row.Children.Add(toggle);
            row.Tag = group.Id;
            GroupList.Items.Add(row);
            if (group.Id == rules.SelectedGroupId)
                GroupList.SelectedItem = row;
        }
        _suppressGroupSelection = false;
    }

    private void GroupList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_suppressGroupSelection) return;
        if (GroupList.SelectedItem is FrameworkElement fe && fe.Tag is string id)
            App.Rules.SelectGroup(id);
    }

    private void GroupEnable_Toggled(object sender, RoutedEventArgs e)
    {
        if (_suppress || sender is not ToggleSwitch toggle || toggle.Tag is not string id) return;
        App.Rules.SetGroupEnabled(id, toggle.IsOn);
    }

    private void RenderRuntime()
    {
        _suppress = true;
        var modes = App.Modes;
        BadgeA.Text = PhaseText.Title(modes.Phase(ProxyMode.A), modes.SystemProxyA);
        BadgeB.Text = PhaseText.Title(modes.Phase(ProxyMode.B));
        FaultA.Text = modes.FaultText(ProxyMode.A) ?? "";
        FaultB.Text = modes.FaultText(ProxyMode.B) ?? "";
        IntentA.IsOn = modes.Intent(ProxyMode.A);
        IntentB.IsOn = modes.Intent(ProxyMode.B);
        IntentA.IsEnabled = !modes.IsPending(ProxyMode.A);
        IntentB.IsEnabled = !modes.IsPending(ProxyMode.B);
        _suppress = false;
    }

    public void RestoreEditorFocus() => Editor.Focus(FocusState.Programmatic);

    private void Edit(Controls.RuleEditor editor)
    {
        if (_suppress) return;
        var text = editor.Text;
        if (_displayed?.ReplaceLineEndings("\n") == text) return;
        _displayed = text;
        App.Rules.EditSelectedRules(text, editor.IsComposing);
    }

    private async void IntentA_Toggled(object sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        await Toggle(ProxyMode.A, IntentA.IsOn);
    }

    private async void IntentB_Toggled(object sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        await Toggle(ProxyMode.B, IntentB.IsOn);
    }

    private async Task Toggle(ProxyMode mode, bool value)
    {
        if (App.Current is not App app)
        {
            Bind(App.Rules);
            return;
        }
        await app.RequestToggleModeAsync(mode, value);
        Bind(App.Rules);
        RenderRuntime();
    }

    private async void SettingsA_Click(object sender, RoutedEventArgs e) =>
        await ShowSettings(ProxyMode.A);

    private async void SettingsB_Click(object sender, RoutedEventArgs e) =>
        await ShowSettings(ProxyMode.B);

    private async Task ShowSettings(ProxyMode mode, bool focusPort = false)
    {
        var dialog = new ModeSettingsDialog { XamlRoot = XamlRoot };
        await dialog.ShowAsync(mode, focusPort);
        Bind(App.Rules);
    }

    private void Reveal(DiagnosticDto item)
    {
        if (item.Line is not int line || item.Column is not int column || item.EndColumn is not int end)
            return;
        var gid = App.Rules.SelectedGroupId;
        if (item.GroupId is not null && item.GroupId != gid) return;
        var text = App.Rules.SelectedGroup?.RulesText ?? "";
        var span = DiagnosticRange.Span(text, line, column, end);
        Editor.RevealRange(span.Location, span.Length);
    }

    private async void Apply_Click(object sender, RoutedEventArgs e)
    {
        var rules = App.Rules;
        var submittedLocal = rules.PortText;
        var submittedProxy = rules.ProxyPortText;
        await rules.ApplyAsync();
        if (rules.ProxyPortIssue != null && rules.ProxyPortText == submittedProxy)
            await ShowSettings(ProxyMode.A, focusPort: true);
        else if (rules.PortIssue != null && rules.PortText == submittedLocal)
            await ShowSettings(ProxyMode.B, focusPort: true);
        if (rules.ConflictRemote is not { } remote) return;
        var dialog = new ConflictDialog { XamlRoot = XamlRoot };
        var choice = await dialog.ShowAsync(remote.Revision, Describe(rules.Draft.Candidate), Describe(remote));
        if (choice != ConflictAction.Cancel) rules.ResolveConflict(keepEdits: choice == ConflictAction.Reapply);
    }

    private void Restore_Click(object sender, RoutedEventArgs e) => App.Rules.RestoreDraft();

    private void AddGroup_Click(object sender, RoutedEventArgs e) => App.Rules.AddGroup();

    private async void RenameGroup_Click(object sender, RoutedEventArgs e)
    {
        var group = App.Rules.SelectedGroup;
        if (group == null) return;
        var box = new TextBox { Text = group.Name };
        var i18n = I18nCatalog.Shared;
        var dialog = new ContentDialog
        {
            Title = i18n.T("group.rename_prompt"),
            Content = box,
            PrimaryButtonText = i18n.T("confirm"),
            CloseButtonText = i18n.T("cancel"),
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        if (!App.Rules.RenameGroup(group.Id, box.Text))
        {
            var fail = new ContentDialog
            {
                Title = i18n.T("group.rename_fail"),
                Content = i18n.T("group.rename_fail_body"),
                CloseButtonText = i18n.T("close"),
                XamlRoot = XamlRoot,
            };
            await fail.ShowAsync();
        }
    }

    private async void DeleteGroup_Click(object sender, RoutedEventArgs e)
    {
        var group = App.Rules.SelectedGroup;
        if (group == null || App.Rules.Draft.Candidate.RuleGroups.Count <= 1) return;
        var i18n = I18nCatalog.Shared;
        var dialog = new ContentDialog
        {
            Title = i18n.Format("group.delete_confirm_title", group.Name),
            Content = i18n.T("group.delete_body"),
            PrimaryButtonText = i18n.T("delete"),
            CloseButtonText = i18n.T("cancel"),
            XamlRoot = XamlRoot,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        _ = App.Rules.DeleteGroup(group.Id);
    }

    private static string Describe(ConfigV2 cfg)
    {
        var groups = string.Join("\n---\n", cfg.RuleGroups.Select(g => $"[{g.Name}] enabled={g.Enabled}\n{g.RulesText}"));
        return $"A 端口 {cfg.ModeA.ProxyPort} / B 端口 {cfg.ModeB.LocalPort}\n{groups}";
    }

    private async void Login_Changed(object sender, RoutedEventArgs e)
    {
        if (_suppress) return;
        var status = await _login.ReadStatusAsync(App.Rules.Draft.Candidate);
        _suppress = true;
        LoginBox.IsChecked = status.Requested;
        _suppress = false;
    }
}
