using Microsoft.UI.Xaml.Controls;

namespace LocalProxy.Views;

public enum ConflictAction
{
    Cancel,
    LoadRemote,
    Reapply,
}

public sealed partial class ConflictDialog : ContentDialog
{
    public ConflictDialog()
    {
        InitializeComponent();
    }

    public async Task<ConflictAction> ShowAsync(ulong baseRevision, string local, string remote)
    {
        var i18n = Services.I18nCatalog.Shared;
        Title = i18n.T("conflict.title");
        PrimaryButtonText = i18n.T("conflict.load_remote");
        SecondaryButtonText = i18n.T("conflict.keep_local");
        CloseButtonText = i18n.T("cancel");
        LocalText.Text = i18n.T("conflict.local") + "\n" + local;
        RemoteText.Text = i18n.T("conflict.remote") + $"  revision {baseRevision}\n" + remote;
        var result = await ((ContentDialog)this).ShowAsync();
        return result switch
        {
            ContentDialogResult.Primary => ConflictAction.LoadRemote,
            ContentDialogResult.Secondary => ConflictAction.Reapply,
            _ => ConflictAction.Cancel,
        };
    }
}
