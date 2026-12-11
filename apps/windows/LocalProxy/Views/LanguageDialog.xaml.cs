using LocalProxy.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace LocalProxy.Views;

public sealed partial class LanguageDialog : ContentDialog
{
    public nint WindowHandle { get; set; }
    private List<PackRow> _rows = new();
    private bool _suppress;

    public LanguageDialog()
    {
        InitializeComponent();
        PrimaryButtonClick += OnPrimary;
        Reload();
    }

    private void Reload()
    {
        var i18n = I18nCatalog.Shared;
        Title = i18n.T("language.title");
        PrimaryButtonText = i18n.T("language.done");
        CloseButtonText = i18n.T("cancel");
        Subtitle.Text = i18n.T("language.subtitle");
        Hint.Text = i18n.T("language.hint");
        ImportButton.Content = i18n.T("language.import");
        _suppress = true;
        _rows = i18n.Available.Select(p => new PackRow(
            p.Locale,
            p.DisplayName,
            p.Locale,
            p.Builtin ? i18n.T("language.builtin") : i18n.T("language.imported"),
            p.Locale == i18n.Locale ? Visibility.Visible : Visibility.Collapsed
        )).ToList();
        PackList.ItemsSource = null;
        PackList.ItemsSource = _rows;
        var idx = _rows.FindIndex(r => r.Locale == i18n.Locale);
        if (idx >= 0) PackList.SelectedIndex = idx;
        _suppress = false;
    }

    private void PackList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_suppress) return;
        if (PackList.SelectedItem is PackRow row)
        {
            I18nCatalog.Shared.SetLocale(row.Locale);
            Reload();
        }
    }

    private void OnPrimary(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        if (PackList.SelectedItem is PackRow row)
        {
            I18nCatalog.Shared.SetLocale(row.Locale);
        }
    }

    private async void Import_Click(object sender, RoutedEventArgs e)
    {
        if (WindowHandle == 0) return;
        var picker = new FileOpenPicker();
        picker.FileTypeFilter.Add(".json");
        InitializeWithWindow.Initialize(picker, WindowHandle);
        var file = await picker.PickSingleFileAsync();
        if (file == null) return;
        try
        {
            var info = I18nCatalog.Shared.ImportPack(file.Path, activate: true);
            var tip = new ContentDialog
            {
                Title = I18nCatalog.Shared.Format("language.import_ok", info.DisplayName),
                Content = I18nCatalog.Shared.T("language.restart_hint"),
                CloseButtonText = I18nCatalog.Shared.T("ok"),
                XamlRoot = XamlRoot,
            };
            await tip.ShowAsync();
            Reload();
        }
        catch
        {
            var tip = new ContentDialog
            {
                Title = I18nCatalog.Shared.T("language.import_fail"),
                CloseButtonText = I18nCatalog.Shared.T("ok"),
                XamlRoot = XamlRoot,
            };
            await tip.ShowAsync();
        }
    }

    private sealed record PackRow(
        string Locale,
        string DisplayName,
        string LocaleCode,
        string Badge,
        Visibility CheckVisible);
}
