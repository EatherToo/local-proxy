using LocalProxy.Models;
using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Controls;

public sealed partial class RulePreview : UserControl
{
    private bool _applied;
    private List<RulePreviewDto> _preview = new();
    public RulePreviewDto? SelectedRule { get; private set; }
    public event EventHandler<RulePreviewDto>? ComposeRequested;

    public RulePreview()
    {
        InitializeComponent();
    }

    public void Render(IReadOnlyList<RulePreviewDto> preview, bool applied)
    {
        _applied = applied;
        _preview = preview.ToList();
        var i18n = Services.I18nCatalog.Shared;
        Caption.Text = applied ? i18n.T("preview.applied") : i18n.T("preview.draft_caption");
        List.ItemsSource = _preview.Select(item => new Row(applied ? item.EntryUrl : item.Prefix, item.BackendUrl)).ToList();
    }

    private void List_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        SelectedRule = List.SelectedIndex >= 0 && List.SelectedIndex < _preview.Count
            ? _preview[List.SelectedIndex]
            : null;
    }

    private void Compose_Click(object sender, Microsoft.UI.Xaml.RoutedEventArgs e)
    {
        if (!_applied || SelectedRule == null)
        {
            Caption.Text = Services.I18nCatalog.Shared.T("preview.need_apply");
            return;
        }
        ComposeRequested?.Invoke(this, SelectedRule);
    }

    private sealed record Row(string EntryUrl, string BackendUrl);
}
