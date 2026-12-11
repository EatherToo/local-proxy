using System.Runtime.InteropServices;
using FlashProxy.Models;

namespace FlashProxy.Platform;

/// <summary>Notification area icon. Tooltips use the kernel phase, never an optimistic running label.</summary>
public sealed class TrayIconService : IDisposable
{
    private const int NIM_ADD = 0x00000000;
    private const int NIM_MODIFY = 0x00000001;
    private const int NIM_DELETE = 0x00000002;
    private const int NIF_MESSAGE = 0x00000001;
    private const int NIF_ICON = 0x00000002;
    private const int NIF_TIP = 0x00000004;
    private const int WM_LBUTTONUP = 0x0202;
    private const int WM_RBUTTONUP = 0x0205;
    private const int WM_COMMAND = 0x0111;
    private const int WM_USER = 0x0400;
    private const int GWLP_WNDPROC = -4;
    private const int MF_STRING = 0x00000000;
    private const int MF_GRAYED = 0x00000001;
    private const int MF_CHECKED = 0x00000008;
    private const int MF_SEPARATOR = 0x00000800;
    private const int TPM_RIGHTBUTTON = 0x0002;
    private const int IDI_APPLICATION = 32512;
    private const int IMAGE_ICON = 1;
    private const int LR_LOADFROMFILE = 0x00000010;
    private const int LR_DEFAULTSIZE = 0x00000040;
    private const int ID_OPEN = 1;
    private const int ID_COPY_SHELL = 2;
    private const int ID_SYSTEM_PROXY = 3;
    private const int ID_MODE_A = 4;
    private const int ID_MODE_B = 5;
    private const int ID_QUIT = 6;
    private const uint CallbackMessage = WM_USER + 1;

    public event EventHandler? OpenRequested;
    public event EventHandler? CopyShellRequested;
    public event EventHandler? ToggleSystemProxyRequested;
    public event EventHandler<ProxyMode>? ToggleModeRequested;
    public event EventHandler? QuitRequested;

    private IntPtr _hwnd;
    private IntPtr _icon;
    private WndProc? _proc;
    private uint _taskbarCreated;
    private bool _added;
    private RuntimePhase _phaseA = RuntimePhase.Unknown;
    private RuntimePhase _phaseB = RuntimePhase.Unknown;
    private SystemProxyState _proxy = SystemProxyState.Unknown;
    private ushort? _shellPort;
    private bool _systemProxyBusy;

    public void Install()
    {
        _proc = WindowProc;
        _taskbarCreated = RegisterWindowMessage("TaskbarCreated");
        _hwnd = CreateWindowEx(0, "STATIC", "FlashProxy.Tray", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (_hwnd == IntPtr.Zero)
        {
            return;
        }
        SetWindowLongPtr(_hwnd, GWLP_WNDPROC, Marshal.GetFunctionPointerForDelegate(_proc));
        // Prefer the PE ApplicationIcon; fall back to the shared FlashProxy.ico next to the exe.
        _icon = LoadIcon(GetModuleHandle(null), new IntPtr(IDI_APPLICATION));
        if (_icon == IntPtr.Zero)
        {
            var icoPath = Path.Combine(AppContext.BaseDirectory, "FlashProxy.ico");
            if (!File.Exists(icoPath))
            {
                icoPath = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "packaging", "windows", "FlashProxy.ico"));
            }
            if (File.Exists(icoPath))
            {
                _icon = LoadImage(IntPtr.Zero, icoPath, IMAGE_ICON, 0, 0, LR_LOADFROMFILE | LR_DEFAULTSIZE);
            }
        }
        if (_icon == IntPtr.Zero)
        {
            _icon = LoadIcon(IntPtr.Zero, new IntPtr(IDI_APPLICATION));
        }
        AddOrModify(NIM_ADD);
    }

    private void AddOrModify(int message)
    {
        var data = CreateData("Flash Proxy");
        data.hIcon = _icon;
        _added = Shell_NotifyIcon(message, ref data) || _added;
    }

    public void Update(RuntimePhase phaseA, RuntimePhase phaseB, SystemProxyState proxy, ushort? shellPort = null, bool systemProxyBusy = false)
    {
        _phaseA = phaseA;
        _phaseB = phaseB;
        _proxy = proxy;
        _shellPort = shellPort;
        _systemProxyBusy = systemProxyBusy;
        if (!_added) return;
        var tip = TrimTip($"A {PhaseText.Title(phaseA, proxy)}  B {PhaseText.Title(phaseB)}");
        var data = CreateData(tip);
        data.hIcon = _icon;
        Shell_NotifyIcon(NIM_MODIFY, ref data);
    }

    public void Dispose()
    {
        if (_added)
        {
            var data = CreateData("");
            Shell_NotifyIcon(NIM_DELETE, ref data);
            _added = false;
        }
        if (_hwnd != IntPtr.Zero)
        {
            DestroyWindow(_hwnd);
            _hwnd = IntPtr.Zero;
        }
    }

    private NOTIFYICONDATA CreateData(string tip)
    {
        return new NOTIFYICONDATA
        {
            cbSize = Marshal.SizeOf<NOTIFYICONDATA>(),
            hWnd = _hwnd,
            uID = 1,
            uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP,
            uCallbackMessage = CallbackMessage,
            szTip = tip,
        };
    }

    private IntPtr WindowProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam)
    {
        if (_taskbarCreated != 0 && msg == _taskbarCreated)
        {
            AddOrModify(NIM_ADD);
            return IntPtr.Zero;
        }
        if (msg == CallbackMessage)
        {
            var mouse = lParam.ToInt32();
            if (mouse == WM_LBUTTONUP)
            {
                OpenRequested?.Invoke(this, EventArgs.Empty);
            }
            else if (mouse == WM_RBUTTONUP)
            {
                ShowMenu();
            }
            return IntPtr.Zero;
        }
        if (msg == WM_COMMAND)
        {
            switch (wParam.ToInt32() & 0xFFFF)
            {
                case ID_OPEN:
                    OpenRequested?.Invoke(this, EventArgs.Empty);
                    break;
                case ID_COPY_SHELL:
                    CopyShellRequested?.Invoke(this, EventArgs.Empty);
                    break;
                case ID_SYSTEM_PROXY:
                    ToggleSystemProxyRequested?.Invoke(this, EventArgs.Empty);
                    break;
                case ID_MODE_A:
                    ToggleModeRequested?.Invoke(this, ProxyMode.A);
                    break;
                case ID_MODE_B:
                    ToggleModeRequested?.Invoke(this, ProxyMode.B);
                    break;
                case ID_QUIT:
                    QuitRequested?.Invoke(this, EventArgs.Empty);
                    break;
            }
            return IntPtr.Zero;
        }
        return DefWindowProc(hwnd, msg, wParam, lParam);
    }

    private void ShowMenu()
    {
        var menu = CreatePopupMenu();
        foreach (var item in TrayMenuModel.Build(_phaseA, _phaseB, _proxy, _shellPort, _systemProxyBusy))
        {
            if (item.Separator)
            {
                AppendMenu(menu, MF_SEPARATOR, 0, string.Empty);
                continue;
            }
            var flags = (uint)MF_STRING;
            if (!item.Enabled) flags |= MF_GRAYED;
            if (item.Checked) flags |= MF_CHECKED;
            AppendMenu(menu, flags, (nuint)IdFor(item.Id), item.Title);
        }
        GetCursorPos(out var point);
        SetForegroundWindow(_hwnd);
        TrackPopupMenu(menu, TPM_RIGHTBUTTON, point.X, point.Y, 0, _hwnd, IntPtr.Zero);
        DestroyMenu(menu);
    }

    private static int IdFor(string id) => id switch
    {
        TrayMenuModel.IdOpen => ID_OPEN,
        TrayMenuModel.IdCopyShell => ID_COPY_SHELL,
        TrayMenuModel.IdSystemProxy => ID_SYSTEM_PROXY,
        TrayMenuModel.IdModeA => ID_MODE_A,
        TrayMenuModel.IdModeB => ID_MODE_B,
        TrayMenuModel.IdQuit => ID_QUIT,
        _ => 0,
    };

    private static string TrimTip(string tip) => tip.Length <= 127 ? tip : tip[..127];

    private delegate IntPtr WndProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NOTIFYICONDATA
    {
        public int cbSize;
        public IntPtr hWnd;
        public uint uID;
        public uint uFlags;
        public uint uCallbackMessage;
        public IntPtr hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szTip;
        public int dwState;
        public int dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
        public string szInfo;
        public uint uTimeoutOrVersion;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
        public string szInfoTitle;
        public int dwInfoFlags;
        public Guid guidItem;
        public IntPtr hBalloonIcon;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern bool Shell_NotifyIcon(int message, ref NOTIFYICONDATA data);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr CreateWindowEx(int exStyle, string className, string windowName, int style, int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);

    [DllImport("user32.dll")]
    private static extern bool DestroyWindow(IntPtr hwnd);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", CharSet = CharSet.Unicode)]
    private static extern IntPtr SetWindowLongPtr(IntPtr hwnd, int index, IntPtr value);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr DefWindowProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr LoadIcon(IntPtr instance, IntPtr iconName);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr LoadImage(IntPtr instance, string name, int type, int cx, int cy, int flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetModuleHandle(string? moduleName);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint RegisterWindowMessage(string message);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr CreatePopupMenu();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool AppendMenu(IntPtr menu, uint flags, nuint id, string text);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT point);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    private static extern bool TrackPopupMenu(IntPtr menu, uint flags, int x, int y, int reserved, IntPtr hwnd, IntPtr rect);

    [DllImport("user32.dll")]
    private static extern bool DestroyMenu(IntPtr menu);
}
