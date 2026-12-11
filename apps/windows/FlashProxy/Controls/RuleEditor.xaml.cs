using FlashProxy.Models;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace FlashProxy.Controls;

public sealed partial class RuleEditor : UserControl
{
    private bool _suppress;
    private List<DiagnosticDto> _diagnostics = new();

    public event EventHandler? TextChanged;
    public bool IsComposing { get; set; }
    public void SetAccessibleName(string name) => AutomationProperties.SetName(Editor, name);

    public RuleEditor()
    {
        InitializeComponent();
        RefreshGutter();
    }

    public string Text
    {
        get
        {
            // Read LF paragraphs including the control's mandatory EOP, then remove only that EOP.
            Editor.Document.GetText(TextGetOptions.UseLf | TextGetOptions.AllowFinalEop, out var value);
            return value.EndsWith('\n') ? value[..^1] : value;
        }
        set
        {
            var next = value ?? "";
            if (Text == next.ReplaceLineEndings("\n"))
            {
                RefreshGutter();
                return;
            }
            _suppress = true;
            Editor.Document.SetText(TextSetOptions.None, next);
            _suppress = false;
            RefreshGutter();
        }
    }

    public List<DiagnosticDto> Diagnostics
    {
        get => _diagnostics;
        set
        {
            _diagnostics = value ?? new List<DiagnosticDto>();
        }
    }

    public void RevealRange(int location, int length)
    {
        var end = location + Math.Max(length, 0);
        Editor.Document.Selection.SetRange(location, end);
        Editor.Focus(FocusState.Programmatic);
    }

    private void Editor_TextChanged(object sender, RoutedEventArgs e)
    {
        RefreshGutter();
        if (_suppress) return;
        TextChanged?.Invoke(this, EventArgs.Empty);
    }

    private void RefreshGutter()
    {
        var text = Text;
        var count = string.IsNullOrEmpty(text) ? 1 : text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n').Length;
        Gutter.UpdateLayoutMetrics(count, 20, 0);
    }
}
