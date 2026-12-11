using Windows.ApplicationModel.DataTransfer;

namespace LocalProxy.Platform;

public static class ClipboardService
{
    public static void SetText(string text)
    {
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);
    }

    public static Task CopyTextAsync(string text)
    {
        try
        {
            SetText(text);
            return Task.CompletedTask;
        }
        catch (Exception ex)
        {
            return Task.FromException(ex);
        }
    }
}
