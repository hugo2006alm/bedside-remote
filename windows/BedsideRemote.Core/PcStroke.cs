using System.Collections.Frozen;
using System.Text.Json;

namespace BedsideRemote.Core;

/// <summary>A bounded, single physical stroke. No scan codes, holds, repeats or macros cross the wire.</summary>
public readonly record struct PcKey(ushort VirtualKey, bool Extended = false);

public sealed record PcStroke(PcKey Key, IReadOnlyList<PcKey> Modifiers)
{
    private static readonly (string Name, PcKey Key)[] ModifierKeys =
        [("ctrl", new(0x11)), ("alt", new(0x12)), ("shift", new(0x10)), ("win", new(0x5B, true))];
    private static readonly FrozenDictionary<string, PcKey> Keys = MakeKeys();

    public static PcStroke Parse(JsonElement payload)
    {
        Protocol.Fields(payload, "key", "modifiers");
        if (!Keys.TryGetValue(Protocol.Text(payload, "key", 16), out var key)) throw new FormatException("Unrecognized PC key.");
        var mods = payload.GetProperty("modifiers");
        if (mods.ValueKind != JsonValueKind.Array || mods.GetArrayLength() > ModifierKeys.Length) throw new FormatException("Invalid modifier list.");
        var requested = new HashSet<string>(StringComparer.Ordinal);
        foreach (var item in mods.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String || item.GetString() is not { } name ||
                !ModifierKeys.Any(m => m.Name == name) || !requested.Add(name)) throw new FormatException("Invalid or repeated modifier.");
        }
        return new PcStroke(key, ModifierKeys.Where(m => requested.Contains(m.Name)).Select(m => m.Key).ToArray());
    }

    private static FrozenDictionary<string, PcKey> MakeKeys()
    {
        var keys = new Dictionary<string, PcKey>(StringComparer.Ordinal)
        {
            ["backspace"] = new(0x08),
            ["tab"] = new(0x09),
            ["enter"] = new(0x0D),
            ["pause"] = new(0x13),
            ["capsLock"] = new(0x14),
            ["escape"] = new(0x1B),
            ["space"] = new(0x20),
            ["pageUp"] = new(0x21, true),
            ["pageDown"] = new(0x22, true),
            ["end"] = new(0x23, true),
            ["lineHome"] = new(0x24, true),
            ["left"] = new(0x25, true),
            ["up"] = new(0x26, true),
            ["right"] = new(0x27, true),
            ["down"] = new(0x28, true),
            ["printScreen"] = new(0x2C, true),
            ["insert"] = new(0x2D, true),
            ["delete"] = new(0x2E, true),
            ["start"] = new(0x5B, true),
            ["menu"] = new(0x5D, true),
            ["numLock"] = new(0x90, true),
            ["scrollLock"] = new(0x91),
            ["numMultiply"] = new(0x6A),
            ["numAdd"] = new(0x6B),
            ["numSubtract"] = new(0x6D),
            ["numDecimal"] = new(0x6E),
            ["numDivide"] = new(0x6F, true),
            ["numEnter"] = new(0x0D, true),
            ["semicolon"] = new(0xBA),
            ["equals"] = new(0xBB),
            ["comma"] = new(0xBC),
            ["minus"] = new(0xBD),
            ["period"] = new(0xBE),
            ["slash"] = new(0xBF),
            ["grave"] = new(0xC0),
            ["bracketLeft"] = new(0xDB),
            ["backslash"] = new(0xDC),
            ["bracketRight"] = new(0xDD),
            ["quote"] = new(0xDE),
            ["intlBackslash"] = new(0xE2)
        };
        for (char c = 'a'; c <= 'z'; c++) keys.Add(c.ToString(), new(char.ToUpperInvariant(c)));
        for (int i = 0; i <= 9; i++)
        {
            keys.Add(((char)('0' + i)).ToString(), new((ushort)(0x30 + i)));
            keys.Add(FormattableString.Invariant($"num{i}"), new((ushort)(0x60 + i)));
        }
        for (int i = 1; i <= 24; i++) keys.Add(FormattableString.Invariant($"f{i}"), new((ushort)(0x6F + i)));
        return keys.ToFrozenDictionary(StringComparer.Ordinal);
    }
}
