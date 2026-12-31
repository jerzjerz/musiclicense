# Pin selected desktop icons to the top of the first column.
#   -List : print every icon position, change nothing
#   (none): move pinned icons to their slots; icons in the way go to free slots
# Only icon positions change. Files are never touched.
param([switch]$List)
$ErrorActionPreference = 'Stop'

# Top to bottom. Matched on the parsing name, so labels and UI language do not matter.
$desktop = [Environment]::GetFolderPath('Desktop')
$untitled = -join [char[]](0x65E0, 0x6807, 0x9898)   # kept as code points: file stays ASCII
$pins = @(
    '::{645FF040-5081-101B-9F08-00AA002F954E}',      # Recycle Bin
    "$desktop\$untitled.txt",
    "$desktop\materials",
    "$desktop\music"
)

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public struct PT { public int X, Y; }

[ComImport, Guid("6d5140c1-7436-11ce-8034-00aa006009fa"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISvc { void QueryService(ref Guid sid, ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object o); }

[ComImport, Guid("000214E2-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IBrowser {
    void a1(); void a2(); void a3(); void a4(); void a5(); void a6(); void a7(); void a8(); void a9(); void a10(); void a11(); void a12();
    void QueryActiveShellView([MarshalAs(UnmanagedType.IUnknown)] out object v);
}

[ComImport, Guid("cde725b0-ccc9-4519-917e-325d72fab4ce"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IFolderView {
    void GetCurrentViewMode(out uint m);
    void SetCurrentViewMode(uint m);
    void GetFolder(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object o);
    void Item(int i, out IntPtr pidl);
    void ItemCount(uint flags, out int n);
    void Items(uint flags, ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object o);
    void GetSelectionMarkedItem(out int i);
    void GetFocusedItem(out int i);
    void GetItemPosition(IntPtr pidl, out PT p);
    void GetSpacing(out PT p);
    void GetDefaultSpacing(out PT p);
    [PreserveSig] int GetAutoArrange();
    void SelectItem(int i, uint flags);
    void SelectAndPositionItems(uint n, [MarshalAs(UnmanagedType.LPArray)] IntPtr[] pidls, [MarshalAs(UnmanagedType.LPArray)] PT[] pts, uint flags);
}

public class Icon { public string Path; public int X, Y; }

public static class Desk {
    [DllImport("shell32.dll")] static extern int SHGetNameFromIDList(IntPtr pidl, uint sigdn, out IntPtr name);
    [DllImport("shell32.dll")] static extern IntPtr ILCombine(IntPtr a, IntPtr b);
    [DllImport("shell32.dll")] static extern int SHGetSpecialFolderLocation(IntPtr h, int csidl, out IntPtr pidl);

    static IFolderView View() {
        dynamic sw = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("9BA05972-F6A8-11CF-A442-00A0C90A8F39")));
        object loc = 0, root = Type.Missing; int hwnd = 0;
        object disp = sw.FindWindowSW(ref loc, ref root, 8, ref hwnd, 1);
        Guid sid = new Guid("4C96BE40-915C-11CF-99D3-00AA004AE837"), iid = new Guid("000214E2-0000-0000-C000-000000000046");
        object b, v;
        ((ISvc)disp).QueryService(ref sid, ref iid, out b);
        ((IBrowser)b).QueryActiveShellView(out v);
        return (IFolderView)v;
    }
    static string Name(IntPtr child) {
        IntPtr root, full, s;
        SHGetSpecialFolderLocation(IntPtr.Zero, 0, out root);
        full = ILCombine(root, child);
        try {
            if (SHGetNameFromIDList(full, 0x80028000, out s) != 0) return "";
            string r = Marshal.PtrToStringUni(s); Marshal.FreeCoTaskMem(s); return r;
        } finally { Marshal.FreeCoTaskMem(full); Marshal.FreeCoTaskMem(root); }
    }
    public static int[] Spacing() { PT p; View().GetSpacing(out p); return new int[] { p.X, p.Y }; }
    public static bool AutoArrange() { return View().GetAutoArrange() == 0; }
    public static List<Icon> Read() {
        var f = View(); int n; f.ItemCount(2, out n);
        var r = new List<Icon>();
        for (int i = 0; i < n; i++) {
            IntPtr p; PT pt; f.Item(i, out p); f.GetItemPosition(p, out pt);
            r.Add(new Icon { Path = Name(p), X = pt.X, Y = pt.Y }); Marshal.FreeCoTaskMem(p);
        }
        return r;
    }
    public static void Move(string path, int x, int y) {
        var f = View(); int n; f.ItemCount(2, out n);
        for (int i = 0; i < n; i++) {
            IntPtr p; f.Item(i, out p);
            try {
                if (string.Equals(Name(p), path, StringComparison.OrdinalIgnoreCase)) {
                    f.SelectAndPositionItems(1, new[] { p }, new[] { new PT { X = x, Y = y } }, 0x80); // SVSI_POSITIONITEM
                    return;
                }
            } finally { Marshal.FreeCoTaskMem(p); }
        }
    }
}
'@ -ReferencedAssemblies 'Microsoft.CSharp', 'System.Core'

$icons = [Desk]::Read()
$sp = [Desk]::Spacing()
if ($List) {
    "spacing=$($sp -join 'x') autoArrange=$([Desk]::AutoArrange())"
    $icons | Sort-Object X, Y | Format-Table X, Y, Path -AutoSize | Out-String -Width 200
    return
}
if ([Desk]::AutoArrange()) { throw 'Auto arrange is on. Turn it off first: right-click desktop > View.' }

$x0 = 32; $y0 = 2                                    # first cell of the grid
$present = @($pins | Where-Object { $icons.Path -contains $_ })
$slot = @{}
for ($i = 0; $i -lt $pins.Count; $i++) { $slot[$pins[$i]] = "$x0,$($y0 + $i * $sp[1])" }
$pinCells = @($slot.Values)
$maxY = ($icons | Measure-Object Y -Maximum).Maximum
$moved = 0

foreach ($pin in $present) {
    $icons = [Desk]::Read()
    $me = $icons | Where-Object { $_.Path -eq $pin }
    $target = $slot[$pin]
    if ("$($me.X),$($me.Y)" -eq $target) { continue }
    $used = @($icons | ForEach-Object { "$($_.X),$($_.Y)" })
    # Clear the slot first. The blocker goes to the first free cell outside the pinned ones.
    foreach ($b in @($icons | Where-Object { "$($_.X),$($_.Y)" -eq $target })) {
        $free = $null
        for ($x = $x0; -not $free; $x += $sp[0]) {
            for ($y = $y0; $y -le $maxY; $y += $sp[1]) {
                if ($used -notcontains "$x,$y" -and $pinCells -notcontains "$x,$y") { $free = @($x, $y); break }
            }
            if ($x -gt 10000) { throw 'No free cell found.' }
        }
        [Desk]::Move($b.Path, $free[0], $free[1]); $used += "$($free[0]),$($free[1])"; $moved++
    }
    $t = $target -split ','
    [Desk]::Move($pin, [int]$t[0], [int]$t[1]); $moved++
}

$icons = [Desk]::Read()
$bad = @($present | Where-Object { $p = $_; $i = $icons | Where-Object { $_.Path -eq $p }; "$($i.X),$($i.Y)" -ne $slot[$p] })
"moved=$moved pinned=$($present.Count - $bad.Count)/$($pins.Count)"
if ($bad) { "NOT IN PLACE: $($bad -join '; ')"; exit 1 }
