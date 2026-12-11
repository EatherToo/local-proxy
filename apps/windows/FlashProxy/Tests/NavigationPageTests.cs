using FlashProxy.Models;
using Xunit;

namespace FlashProxy.Tests;

public class NavigationPageTests
{
    [Fact]
    public void PageIdIsRulesRuntimeLogs()
    {
        Assert.Equal(new[] { PageId.Rules, PageId.Runtime, PageId.Logs },
            Enum.GetValues<PageId>());
        Assert.Equal(PageId.Rules, new UiState().Page);
    }
}
