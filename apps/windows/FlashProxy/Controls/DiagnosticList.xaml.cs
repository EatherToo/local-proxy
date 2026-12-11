using FlashProxy.Models;
using Microsoft.UI.Xaml.Controls;

namespace FlashProxy.Controls;

public sealed partial class DiagnosticList : UserControl
{
    public event EventHandler<DiagnosticDto>? DiagnosticInvoked;

    public DiagnosticList()
    {
        InitializeComponent();
    }

    public IReadOnlyList<DiagnosticDto> ItemsSource
    {
        get => List.ItemsSource as IReadOnlyList<DiagnosticDto> ?? Array.Empty<DiagnosticDto>();
        set => List.ItemsSource = value;
    }

    private void List_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (List.SelectedItem is DiagnosticDto item)
        {
            DiagnosticInvoked?.Invoke(this, item);
        }
    }
}
