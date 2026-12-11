using System.Xml.Linq;
using Xunit;

namespace LocalProxy.Tests;

// Portable XAML structure checks; they do not exercise WinUI layout or input on Windows.
public class RulesLayoutTests
{
    [Fact]
    public void CompactToolbarAndNarrowSidebarLeaveApplyOutsideScroll()
    {
        var page = Load("RulesPage");
        var apply = page.Descendants().Single(e => (string?)e.Attribute("Click") == "Apply_Click");
        Assert.DoesNotContain(apply.Ancestors(), e => e.Name.LocalName == "ScrollViewer");
        Assert.Contains(page.Descendants(), e => (string?)e.Attribute("x:Name") == "ModeToolbar");
        Assert.Contains(page.Descendants(), e => (string?)e.Attribute("x:Name") == "IntentA");
        Assert.Contains(page.Descendants(), e => (string?)e.Attribute("x:Name") == "IntentB");
        Assert.Contains(page.Descendants(), e => (string?)e.Attribute("x:Name") == "SettingsA");
        Assert.DoesNotContain(page.Descendants(), e => e.Name.LocalName == "ModeCard");
        var sidebarCol = page.Descendants()
            .Where(e => e.Name.LocalName == "ColumnDefinition")
            .Select(e => (string?)e.Attribute("Width"))
            .FirstOrDefault(w => w == "140");
        Assert.Equal("140", sidebarCol);
        Assert.Contains(page.Descendants(), e => e.Name.LocalName == "RuleEditor");
        Assert.NotNull(Load("ModeSettingsDialog"));
    }

    [Fact]
    public void ShellNavigationListsRulesRuntimeLogs()
    {
        var shell = Load("ShellPage");
        var tags = shell.Descendants()
            .Where(e => e.Name.LocalName == "NavigationViewItem")
            .Select(e => (string?)e.Attribute("Tag"))
            .ToList();
        Assert.Equal(new[] { "rules", "runtime", "logs" }, tags);
        Assert.DoesNotContain("modeA", tags);
        Assert.DoesNotContain("modeB", tags);
    }

    [Fact]
    public void ModeSettingsDialogHasPortAndCors()
    {
        var dialog = Load("ModeSettingsDialog");
        Assert.Contains(dialog.Descendants(), e => (string?)e.Attribute("x:Name") == "PortBox");
        Assert.Contains(dialog.Descendants(), e => (string?)e.Attribute("x:Name") == "Cors");
        Assert.Contains(dialog.Descendants(), e => (string?)e.Attribute("x:Name") == "SystemProxy");
        Assert.Contains(dialog.Descendants(), e => (string?)e.Attribute("x:Name") == "CertButton");
    }

    private static XDocument Load(string name)
    {
        using var stream = typeof(RulesLayoutTests).Assembly.GetManifestResourceStream(name + ".xaml");
        return XDocument.Load(stream!);
    }
}
