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
        LocalText.Text = "本地草稿\n" + local;
        RemoteText.Text = $"已保存版本  revision {baseRevision}\n" + remote;
        var result = await ((ContentDialog)this).ShowAsync();
        return result switch
        {
            ContentDialogResult.Primary => ConflictAction.LoadRemote,
            ContentDialogResult.Secondary => ConflictAction.Reapply,
            _ => ConflictAction.Cancel,
        };
    }
}
