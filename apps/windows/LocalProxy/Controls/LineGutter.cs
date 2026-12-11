using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace LocalProxy.Controls;

public sealed class LineGutter : Canvas
{
    public LineGutter()
    {
        Width = 48;
        IsHitTestVisible = false;
    }

    public void SetCount(int lines) => UpdateLayoutMetrics(lines, 20, 0);

    public void UpdateLayoutMetrics(int visibleLines, double lineHeight, double scrollOffset)
    {
        Children.Clear();
        var count = Math.Max(visibleLines, 1);
        var height = lineHeight <= 0 ? 20 : lineHeight;
        for (var i = 1; i <= count; i++)
        {
            var block = new TextBlock
            {
                Text = i.ToString(),
                FontFamily = new FontFamily("Consolas"),
                FontSize = 14,
                Opacity = 0.65,
            };
            SetTop(block, (i - 1) * height - scrollOffset);
            SetLeft(block, 8);
            Children.Add(block);
        }
        Height = count * height;
    }

    public int? HitTestDiagnostic(double y, double lineHeight)
    {
        if (lineHeight <= 0 || y < 0) return null;
        var line = (int)(y / lineHeight) + 1;
        return line >= 1 && line <= Children.Count ? line : null;
    }
}
