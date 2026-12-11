using System.Xml.Linq;
using Xunit;

namespace LocalProxy.Tests;

// Portable XAML structure checks; they do not exercise WinUI layout or input on Windows.
public class RulesLayoutTests
{
    [Fact]
    public void SingleModeCardScrollsButManualApplyStaysOutsideScrollViewer()
    {
        var page = Load("RulesPage");
        var apply = page.Descendants().Single(e => (string?)e.Attribute("Click") == "Apply_Click");
        Assert.DoesNotContain(apply.Ancestors(), e => e.Name.LocalName == "ScrollViewer");
        var scroll = page.Descendants().Single(e => e.Name.LocalName == "ScrollViewer");
        Assert.Equal(1, scroll.Descendants().Count(e => e.Name.LocalName == "ModeCard"));
        Assert.Contains(Load("ModeCard").Descendants(), e => e.Name.LocalName == "RuleEditor");
    }

    [Fact]
    public void ShellNavigationListsModeAAndModeBPages()
    {
        var shell = Load("ShellPage");
        var tags = shell.Descendants()
            .Where(e => e.Name.LocalName == "NavigationViewItem")
            .Select(e => (string?)e.Attribute("Tag"))
            .ToList();
        Assert.Equal(new[] { "modeA", "modeB", "runtime", "logs" }, tags);
        Assert.DoesNotContain("rules", tags);
    }

    [Fact]
    public void LoopbackAddressIncludesAnEditableRawPortAndAccessibleLabel()
    {
        var card = Load("ModeCard");
        var port = card.Descendants().Single(e => e.Name.LocalName == "TextBox" && e.Attribute("TextChanged") != null);
        Assert.Contains("端口", (string?)port.Attribute("AutomationProperties.Name"));
        Assert.Contains(port.Parent!.Elements(), e => ((string?)e.Attribute("Text"))?.Contains("127.0.0.1") == true);
    }

    private static XDocument Load(string name)
    {
        using var stream = typeof(RulesLayoutTests).Assembly.GetManifestResourceStream(name + ".xaml");
        return XDocument.Load(stream!);
    }
}
