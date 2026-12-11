using System.Globalization;
using System.Text.Json;

namespace LocalProxy.Services;

/// <summary>Pluggable UI language packs (shared JSON with macOS).</summary>
public sealed class I18nCatalog
{
    public static I18nCatalog Shared { get; } = new();

    public sealed record PackInfo(string Locale, string DisplayName, bool Builtin);

    private readonly object _gate = new();
    private readonly Dictionary<string, LanguagePack> _packs = new(StringComparer.OrdinalIgnoreCase);
    private string _active = "zh-CN";
    private string _fallback = "en";

    public string Locale
    {
        get { lock (_gate) return _active; }
    }

    public IReadOnlyList<PackInfo> Available
    {
        get
        {
            lock (_gate)
            {
                return _packs.Values
                    .OrderBy(p => p.Locale, StringComparer.Ordinal)
                    .Select(p => new PackInfo(p.Locale, p.DisplayName, p.Builtin))
                    .ToList();
            }
        }
    }

    public string Bootstrap()
    {
        lock (_gate)
        {
            _packs.Clear();
            foreach (var pack in LoadBuiltin())
            {
                _packs[pack.Locale] = pack;
            }
            foreach (var pack in LoadImported())
            {
                _packs[pack.Locale] = pack;
            }
            var prefs = ReadPrefs();
            string resolved;
            if (!string.IsNullOrWhiteSpace(prefs.UiLocale) && _packs.ContainsKey(prefs.UiLocale!))
            {
                resolved = prefs.UiLocale!;
            }
            else
            {
                resolved = ResolveSystemLocale(_packs.Keys.ToList());
                prefs.UiLocale = resolved;
                WritePrefs(prefs);
            }
            _active = resolved;
            _fallback = _packs.ContainsKey("en") ? "en" : (_packs.ContainsKey("zh-CN") ? "zh-CN" : resolved);
            return resolved;
        }
    }

    public string T(string key)
    {
        EnsureBootstrapped();
        lock (_gate)
        {
            if (_packs.TryGetValue(_active, out var primary) && primary.Strings.TryGetValue(key, out var hit))
            {
                return hit;
            }
            if (_packs.TryGetValue(_fallback, out var fallback) && fallback.Strings.TryGetValue(key, out var fb))
            {
                return fb;
            }
            return key;
        }
    }

    private void EnsureBootstrapped()
    {
        lock (_gate)
        {
            if (_packs.Count > 0) return;
        }
        Bootstrap();
    }

    public string Format(string key, params object[] args)
    {
        var template = ToDotNetFormat(T(key));
        try { return string.Format(CultureInfo.GetCultureInfo(Locale), template, args); }
        catch { return string.Format(CultureInfo.InvariantCulture, template, args); }
    }

    /// <summary>Convert shared printf-style packs (%@, %d) to .NET {n} placeholders.</summary>
    internal static string ToDotNetFormat(string template)
    {
        var sb = new System.Text.StringBuilder(template.Length + 8);
        var index = 0;
        for (var i = 0; i < template.Length; i++)
        {
            var c = template[i];
            if (c == '%' && i + 1 < template.Length)
            {
                var next = template[i + 1];
                if (next is '@' or 'd' or 's' or 'i' or 'f' or 'u')
                {
                    sb.Append('{').Append(index++).Append('}');
                    i++;
                    continue;
                }
                if (next == '%')
                {
                    sb.Append('%');
                    i++;
                    continue;
                }
            }
            if (c == '{') sb.Append("{{");
            else if (c == '}') sb.Append("}}");
            else sb.Append(c);
        }
        return sb.ToString();
    }

    public bool SetLocale(string locale)
    {
        lock (_gate)
        {
            if (!_packs.ContainsKey(locale)) return false;
            _active = locale;
        }
        var prefs = ReadPrefs();
        prefs.UiLocale = locale;
        WritePrefs(prefs);
        return true;
    }

    public PackInfo ImportPack(string path, bool activate = true)
    {
        var json = File.ReadAllText(path);
        var pack = DecodePack(json, builtin: false);
        var dir = PacksDirectory();
        Directory.CreateDirectory(dir);
        var dest = Path.Combine(dir, pack.Locale + ".json");
        File.WriteAllText(dest, json);
        lock (_gate) { _packs[pack.Locale] = pack; }
        if (activate) SetLocale(pack.Locale);
        return new PackInfo(pack.Locale, pack.DisplayName, false);
    }

    public static string ResolveSystemLocale(IReadOnlyList<string> available)
    {
        foreach (var raw in CultureInfo.CurrentUICulture.Name is { Length: > 0 } n
                     ? new[] { n, CultureInfo.CurrentUICulture.TwoLetterISOLanguageName }
                     : Array.Empty<string>())
        {
            var lower = raw.ToLowerInvariant();
            if (lower.StartsWith("zh") && available.Contains("zh-CN")) return "zh-CN";
            if (lower.StartsWith("en") && available.Contains("en")) return "en";
            var hit = available.FirstOrDefault(a => a.Equals(raw, StringComparison.OrdinalIgnoreCase));
            if (hit != null) return hit;
        }
        if (available.Contains("en")) return "en";
        if (available.Contains("zh-CN")) return "zh-CN";
        return available.OrderBy(x => x).FirstOrDefault() ?? "en";
    }

    private static IEnumerable<LanguagePack> LoadBuiltin()
    {
        var baseDir = AppContext.BaseDirectory;
        foreach (var name in new[] { "zh-CN", "en" })
        {
            var path = Path.Combine(baseDir, "i18n", name + ".json");
            if (!File.Exists(path))
            {
                path = Path.Combine(baseDir, "Resources", "i18n", name + ".json");
            }
            if (!File.Exists(path)) continue;
            yield return DecodePack(File.ReadAllText(path), builtin: true);
        }
    }

    private static IEnumerable<LanguagePack> LoadImported()
    {
        var dir = PacksDirectory();
        if (!Directory.Exists(dir)) yield break;
        foreach (var file in Directory.EnumerateFiles(dir, "*.json"))
        {
            LanguagePack? pack = null;
            try { pack = DecodePack(File.ReadAllText(file), builtin: false); }
            catch { /* skip bad pack */ }
            if (pack != null) yield return pack;
        }
    }

    private static LanguagePack DecodePack(string json, bool builtin)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        var locale = root.GetProperty("locale").GetString()
            ?? throw new InvalidDataException("locale");
        var display = root.TryGetProperty("display_name", out var dn) ? dn.GetString() : locale;
        var strings = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var prop in root.GetProperty("strings").EnumerateObject())
        {
            if (prop.Value.ValueKind == JsonValueKind.String)
            {
                strings[prop.Name] = prop.Value.GetString() ?? "";
            }
        }
        if (strings.Count == 0) throw new InvalidDataException("empty strings");
        return new LanguagePack(locale, string.IsNullOrWhiteSpace(display) ? locale : display!, 1, strings, builtin);
    }

    private static string SupportRoot() =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LocalProxy");

    private static string PacksDirectory() => Path.Combine(SupportRoot(), "i18n", "packs");

    private static string PrefsPath() => Path.Combine(SupportRoot(), "prefs.json");

    private sealed class PrefsFile
    {
        public string? UiLocale { get; set; }
    }

    private static PrefsFile ReadPrefs()
    {
        try
        {
            var path = PrefsPath();
            if (!File.Exists(path)) return new PrefsFile();
            using var doc = JsonDocument.Parse(File.ReadAllText(path));
            var locale = doc.RootElement.TryGetProperty("ui_locale", out var v) ? v.GetString() : null;
            return new PrefsFile { UiLocale = locale };
        }
        catch { return new PrefsFile(); }
    }

    private static void WritePrefs(PrefsFile prefs)
    {
        Directory.CreateDirectory(SupportRoot());
        var json = JsonSerializer.Serialize(new Dictionary<string, string?> { ["ui_locale"] = prefs.UiLocale },
            new JsonSerializerOptions { WriteIndented = true });
        File.WriteAllText(PrefsPath(), json);
    }

    private sealed record LanguagePack(
        string Locale,
        string DisplayName,
        int Version,
        Dictionary<string, string> Strings,
        bool Builtin);
}
