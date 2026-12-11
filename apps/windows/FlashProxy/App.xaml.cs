using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using FlashProxy.Models;
using FlashProxy.Platform;
using FlashProxy.Services;
using FlashProxy.ViewModels;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace FlashProxy;

public partial class App : Application
{
    private MainWindow? _window;
    private readonly SingleInstanceService _single = new();
    private readonly TrayIconService _tray = new();
    private SessionDescriptor? _session;
    private ControlClient? _ruleClient;
    private ControlCommandTransport? _commands;
    private CommandQueue? _commandQueue;
    private DispatcherQueue? _ui;

    public static AppStore Store { get; } = new();
    public static ModeViewModel Modes { get; } = new();
    public static RulesViewModel Rules { get; } = new();
    public static RuntimeViewModel Runtime { get; } = new();
    public static LogsViewModel Logs { get; } = new();
    public static CertificateViewModel Certificates { get; } = new();
    public static new App? Current => Application.Current as App;
    public nint WindowHandle { get; private set; }

    public App()
    {
        I18nCatalog.Shared.Bootstrap();
        InitializeComponent();
        UnhandledException += (_, args) => args.Handled = true;
    }

    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        _ui = DispatcherQueue.GetForCurrentThread();
        _single.Post = action => _ui.TryEnqueue(() => action());
        if (await _single.AcquireOrActivateAsync().ConfigureAwait(true) == InstanceDisposition.ActivatedExisting)
        {
            Exit();
            return;
        }
        _single.Activated += (_, _) => _window?.ShowAndActivate();
        _window = new MainWindow();
        WindowHandle = WinRT.Interop.WindowNative.GetWindowHandle(_window);
        _window.Activate();
        _tray.OpenRequested += (_, _) => Post(() => _window?.ShowAndActivate());
        _tray.CopyShellRequested += (_, _) => Post(CopyShellCommand);
        _tray.ToggleSystemProxyRequested += (_, _) => Post(() => _ = ToggleSystemProxyAsync());
        _tray.ToggleModeRequested += (_, mode) => Post(() => _ = ToggleModeAsync(mode));
        _tray.QuitRequested += (_, _) => Post(() => _ = RequestQuitAsync());
        _tray.Install();
        Store.StateChanged += RefreshTray;
        Rules.PropertyChanged += (_, _) => RefreshTray(Store.State);
        _ = ConnectAsync();
    }

    private void Post(Action action)
    {
        if (_ui == null || !_ui.TryEnqueue(() => action()))
            action();
    }

    private void RefreshTray(UiState state)
    {
        var shell = ProxyShellCommand.ResolvePort(state.ListenA, Rules.AppliedProxyPort);
        var busy = state.SystemProxyA is SystemProxyState.Applying or SystemProxyState.Restoring;
        _tray.Update(state.PhaseA, state.PhaseB, state.SystemProxyA, shell, busy);
    }

    private void CopyShellCommand()
    {
        var port = ProxyShellCommand.ResolvePort(Store.State.ListenA, Rules.AppliedProxyPort);
        if (port is not ushort value) return;
        _ = ClipboardService.CopyTextAsync(ProxyShellCommand.Format(value));
    }

    private async Task ToggleSystemProxyAsync()
    {
        if (_ruleClient == null || _commands == null || _commandQueue == null) return;
        var proxy = Store.State.SystemProxyA;
        if (proxy is SystemProxyState.Applying or SystemProxyState.Restoring) return;
        var enable = proxy != SystemProxyState.On;
        try
        {
            var service = new RuleConfigService(_ruleClient);
            var saved = await service.ReadAsync().ConfigureAwait(true);
            var candidate = saved.Copy();
            candidate.ModeA.SystemProxyEnabled = enable;
            var hash = Convert.ToHexString(SHA256.HashData(
                Encoding.UTF8.GetBytes(JsonSerializer.Serialize(candidate, ControlJson.Options))));
            var outcome = await _commandQueue.ExecuteAsync(
                new Command(CommandKind.ApplyConfig, hash, saved.Revision,
                    IdempotencyKey: Guid.NewGuid().ToString("D"), Candidate: candidate)).ConfigureAwait(true);
            if (outcome.Saved is { } applied)
                Rules.IncorporateApplied(applied);
            else if (outcome.Kind is not OutcomeKind.Succeeded)
                _window?.ShowAndActivate();
        }
        catch
        {
            _window?.ShowAndActivate();
        }
    }

    public Task RequestToggleModeAsync(ProxyMode mode, bool enabled) => ToggleModeAsync(mode, enabled);

    private async Task ToggleModeAsync(ProxyMode mode, bool? forceEnabled = null)
    {
        if (_commandQueue == null) return;
        var desired = forceEnabled ?? !Modes.Intent(mode);
        var revision = Math.Max(Store.State.Revision, Rules.Draft.BaseRevision);
        var outcome = await Modes.SetEnabledAsync(mode, desired, revision, _commandQueue).ConfigureAwait(true);
        try
        {
            if (_session != null)
            {
                using var client = new ControlClient(_session.Host, _session.Port, _session.Token);
                var snapshot = await client.SendAsync<StateSnapshot>(HttpMethod.Get, "/v1/state").ConfigureAwait(true);
                Modes.ApplySnapshot(snapshot);
                Runtime.ApplySnapshot(snapshot);
                Store.ApplyRuntime(snapshot);
            }
        }
        catch
        {
            // Keep the command outcome / local last_error.
        }
        if ((outcome.Kind is OutcomeKind.Failed or OutcomeKind.Conflict) && outcome.Code is not ("" or "busy"))
        {
            var label = mode == ProxyMode.A ? I18nCatalog.Shared.T("mode.a.short") : I18nCatalog.Shared.T("mode.b.short");
            var detail = Modes.LastError(mode);
            var text = PhaseText.Error(
                string.IsNullOrEmpty(detail?.Code) ? outcome.Code : detail!.Code,
                string.IsNullOrEmpty(detail?.Message) ? outcome.Message : detail!.Message);
            var key = desired ? "mode.start_failed" : "mode.stop_failed";
            Store.SetNotice(I18nCatalog.Shared.Format(key, label, text));
            _window?.ShowAndActivate();
            _window?.ShowPage(PageId.Rules);
        }
        else if (outcome.Kind == OutcomeKind.PendingConfirmation)
        {
            var label = mode == ProxyMode.A ? I18nCatalog.Shared.T("mode.a.short") : I18nCatalog.Shared.T("mode.b.short");
            Store.SetNotice(I18nCatalog.Shared.Format("mode.pending_confirm", label));
            _window?.ShowAndActivate();
        }
    }

    public async Task<bool> RequestQuitAsync()
    {
        if (_session != null)
        {
            try
            {
                using var client = new ControlClient(_session.Host, _session.Port, _session.Token);
                await client.SendAsync<JsonElement>(
                    HttpMethod.Post,
                    "/v1/app/quit",
                    new Dictionary<string, string>(),
                    Guid.NewGuid().ToString("D")).ConfigureAwait(true);
            }
            catch
            {
                _window?.ShowAndActivate();
                return false;
            }
        }
        _window?.AllowClose();
        _ruleClient?.Dispose();
        _tray.Dispose();
        _single.Dispose();
        Exit();
        return true;
    }

    private async Task ConnectAsync()
    {
        var ui = UiDispatcher.ForCurrentThread();
        Store.SetConnection(ConnectionPhase.Discovering, false);
        var discovery = new DiscoveryService();
        var launcher = new KernelLauncher(discovery);
        try
        {
            await launcher.EnsureStartedAsync().ConfigureAwait(true);
        }
        catch
        {
            ui.TryPost(() => Store.SetConnection(ConnectionPhase.Unavailable, false));
            return;
        }
        var session = new SessionCoordinator(discovery)
        {
            OnEvent = envelope =>
            {
                ui.TryPost(() => ApplyEvent(envelope));
                return Task.CompletedTask;
            },
        };
        await session.ConnectAsync().ConfigureAwait(false);
        ui.TryPost(() =>
        {
            var stale = session.Status.Phase is ConnectionPhase.Reconnecting or ConnectionPhase.Unavailable;
            Store.SetConnection(session.Status.Phase, stale);
            if (stale)
            {
                Runtime.MarkStale();
            }
            if (session.LatestState == null || _window == null)
            {
                return;
            }
            if (session.ConnectedSession is { } connected && session.LatestConfig is { } loaded)
            {
                _session = connected;
                _ruleClient = new ControlClient(connected.Host, connected.Port, connected.Token);
                _commands = new ControlCommandTransport(_ruleClient);
                _commandQueue = new CommandQueue(_commands);
                Rules.Initialize(loaded.Config, new RuleConfigService(_ruleClient));
            }
            Store.DispatchRuntime(session.LatestState);
            Modes.ApplySnapshot(session.LatestState);
            Runtime.ApplySnapshot(session.LatestState);
            Certificates.Apply(session.LatestState.Certificate);
            RefreshTray(Store.State);
            _window.Title = string.IsNullOrEmpty(session.LatestState.Kernel.Version)
                ? I18nCatalog.Shared.T("app.title")
                : I18nCatalog.Shared.T("app.title") + " " + session.LatestState.Kernel.Version;
        });
    }

    private static void ApplyEvent(EventEnvelope envelope)
    {
        switch (envelope.KnownType)
        {
            case KnownEventType.ResyncRequired:
                Runtime.MarkStale();
                Store.SetConnection(ConnectionPhase.Reconnecting, true);
                break;
            case KnownEventType.StateChanged:
                if (Read<StateSnapshot>(envelope, "state") is { } snapshot)
                {
                    Store.DispatchRuntime(snapshot);
                    Modes.ApplySnapshot(snapshot);
                    Runtime.ApplySnapshot(snapshot);
                    Certificates.Apply(snapshot.Certificate);
                }
                break;
            case KnownEventType.RequestUpdated:
                if (Read<RequestMeta>(envelope, "request") is { } request)
                {
                    Runtime.UpdateRequest(request);
                }
                break;
            case KnownEventType.LogAppended:
                if (Read<LogRecord>(envelope, "log") is { } record)
                {
                    Logs.Append(record);
                }
                break;
            case KnownEventType.LogsCleared:
                Logs.Cleared(envelope.ConfigRevision);
                break;
            case KnownEventType.CertificateChanged:
                if (Read<CertificateStatus>(envelope, "status") is { } status)
                {
                    Certificates.Apply(status);
                }
                break;
        }
    }

    private static T? Read<T>(EventEnvelope envelope, string nested) where T : class
    {
        var data = envelope.Data;
        if (data.ValueKind != JsonValueKind.Object)
        {
            return null;
        }
        if (data.TryGetProperty(nested, out var child) && child.ValueKind == JsonValueKind.Object)
        {
            return child.Deserialize<T>(ControlJson.Options);
        }
        return data.Deserialize<T>(ControlJson.Options);
    }
}
