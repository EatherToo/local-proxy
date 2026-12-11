namespace FlashProxy.Platform;

/// <summary>Closing the window hides it. Quit is a separate command.</summary>
public sealed class WindowLifetimeService
{
    public bool AllowClose { get; set; }

    public bool ShouldHideInstead() => !AllowClose;

    public void Hide(Action hideWindow)
    {
        if (ShouldHideInstead())
        {
            hideWindow();
        }
    }

    public void ShowAndActivate(Action showWindow) => showWindow();

    public Task<bool> BeginQuitAsync(Func<Task<bool>> quit) => quit();
}
