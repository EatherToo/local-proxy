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
        Caption.Text = applied ? "预览（已应用）" : "预览（草稿，不生成可访问 URL）";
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
            Caption.Text = "草稿须先应用，再按已保存的规则生成 URL";
            return;
        }
        ComposeRequested?.Invoke(this, SelectedRule);
    }

    private sealed record Row(string EntryUrl, string BackendUrl);
}
