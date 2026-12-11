using LocalProxy.Models;
using Xunit;

namespace LocalProxy.Tests;

public class NavigationPageTests
{
    [Fact]
    public void PageIdSplitsModeAAndModeB()
    {
        Assert.Equal(new[] { PageId.ModeA, PageId.ModeB, PageId.Runtime, PageId.Logs },
            Enum.GetValues<PageId>());
        Assert.Equal(PageId.ModeA, new UiState().Page);
    }
}
