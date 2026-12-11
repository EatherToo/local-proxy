using LocalProxy.Models;
using LocalProxy.Services;

namespace LocalProxy.ViewModels;

public sealed class CertificateViewModel : Observable
{
    public CaTrustState State { get; private set; } = CaTrustState.NotCreated;
    public string? Fingerprint { get; private set; }
    public string? Subject { get; private set; }
    public string? NotAfter { get; private set; }
    public string? ReasonCode { get; private set; }
    public string? OperationPhase { get; private set; }
    public string? ExportedPem { get; private set; }
    public bool IsTrusted => PhaseText.IsTrusted(State);

    public void Apply(CertificateStatus status)
    {
        State = PhaseText.ParseTrust(status.State);
        Fingerprint = status.FingerprintSha256;
        Subject = status.Subject;
        NotAfter = status.NotAfter;
        ReasonCode = status.ReasonCode;
        Raise(nameof(State));
    }

    public void NoteOperation(string phase)
    {
        OperationPhase = phase;
        Raise(nameof(OperationPhase));
    }

    public async Task<CommandOutcome> InstallAsync(CommandQueue queue, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrEmpty(Fingerprint))
        {
            return new CommandOutcome(OutcomeKind.Failed, 0, "", "certificate_changed", "");
        }
        OperationPhase = "running";
        return await queue.ExecuteAsync(
            new Command(CommandKind.Certificate, "install:" + Fingerprint, Action: "install", Fingerprint: Fingerprint),
            cancellationToken).ConfigureAwait(false);
    }

    public async Task<CommandOutcome> UninstallAsync(CommandQueue queue, CancellationToken cancellationToken = default)
    {
        OperationPhase = "running";
        return await queue.ExecuteAsync(
            new Command(CommandKind.Certificate, "uninstall:" + (Fingerprint ?? ""), Action: "uninstall", Fingerprint: Fingerprint ?? ""),
            cancellationToken).ConfigureAwait(false);
    }

    public void RememberExport(string pem)
    {
        ExportedPem = pem;
        Raise(nameof(ExportedPem));
    }
}
