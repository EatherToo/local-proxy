using FlashProxy.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace FlashProxy.Views;

public sealed partial class RulesHelpDialog : ContentDialog
{
    public RulesHelpDialog()
    {
        InitializeComponent();
        Reload();
    }

    private void Reload()
    {
        var i18n = I18nCatalog.Shared;
        Title = i18n.T("help.title");
        PrimaryButtonText = i18n.T("help.done");
        Sections.Children.Clear();
        Sections.Children.Add(MakeIntro(i18n.T("help.subtitle")));
        AddCard(i18n.T("help.section.overview"), i18n.T("help.overview.body"));
        AddCard(i18n.T("help.section.format"), i18n.T("help.format.body"));
        AddCard(i18n.T("help.section.mode_a"), i18n.T("help.mode_a.body"), i18n.T("help.mode_a.example"));
        AddCard(i18n.T("help.section.mode_b"), i18n.T("help.mode_b.body"), i18n.T("help.mode_b.example"));
        AddCard(i18n.T("help.section.tips"), i18n.T("help.tips.body"));
    }

    private static TextBlock MakeIntro(string text) => new()
    {
        Text = text,
        TextWrapping = TextWrapping.Wrap,
        Opacity = 0.75,
        Margin = new Thickness(0, 0, 0, 4),
    };

    private void AddCard(string title, string body, string? example = null)
    {
        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(new TextBlock { Text = title, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        panel.Children.Add(new TextBlock { Text = body, TextWrapping = TextWrapping.Wrap, Opacity = 0.85 });
        if (!string.IsNullOrWhiteSpace(example))
        {
            panel.Children.Add(new Border
            {
                Background = (Brush)Application.Current.Resources["SubtleFillColorSecondaryBrush"],
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(10, 8, 10, 8),
                Child = new TextBlock
                {
                    Text = example,
                    FontFamily = new FontFamily("Consolas"),
                    FontSize = 12,
                    TextWrapping = TextWrapping.Wrap,
                    IsTextSelectionEnabled = true,
                },
            });
        }
        Sections.Children.Add(new Border
        {
            BorderBrush = (Brush)Application.Current.Resources["CardStrokeColorDefaultBrush"],
            BorderThickness = new Thickness(1),
            Background = (Brush)Application.Current.Resources["CardBackgroundFillColorDefaultBrush"],
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(12),
            Child = panel,
        });
    }
}
