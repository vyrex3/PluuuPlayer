# Bedient eine laufende App über die Bedienungshilfen von Windows, ohne Maus:
#   bedienen.ps1 'click:Filme' 'set:Passwort=test' 'pick:Liste=Eintrag' 'key:Space' 'scroll:40' 'wait:500' 'list' 'shot:C:\bild.png'
# Bedient nur die selbst gebaute Fassung aus Windows\App\bin, nie die installierte App.
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Steps)
$ErrorActionPreference = 'Stop'
$OutputEncoding = [Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class Win {
  public delegate bool Found(IntPtr window, IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumWindows(Found found, IntPtr data);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int length);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr target, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  public struct Rect { public int Left, Top, Right, Bottom; }
  public static IntPtr Find(uint process, string title) {
    IntPtr result = IntPtr.Zero;
    EnumWindows((window, data) => {
      uint owner; GetWindowThreadProcessId(window, out owner);
      var text = new StringBuilder(300); GetWindowText(window, text, 300);
      if (owner != process || !IsWindowVisible(window) || text.ToString() != title) return true;
      result = window; return false;
    }, IntPtr.Zero);
    return result;
  }
}
"@
[void][Win]::SetProcessDpiAwarenessContext([IntPtr](-4))
$app = Get-Process PluuuPlayer -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*\Windows\App\bin\*' } | Select-Object -First 1
if (-not $app) { throw 'Die selbst gebaute App läuft nicht.' }

$Element = [System.Windows.Automation.AutomationElement]
$Below = [System.Windows.Automation.TreeScope]::Descendants
function Get-Window([string]$title) { [Win]::Find($app.Id, $title) }
# Der Player besteht aus zwei Fenstern, die Bedienung liegt im zweiten.
function Get-Front { $h = Get-Window 'Pluuu Player Bedienung'; if ($h -eq [IntPtr]::Zero) { Get-Window 'Pluuu Player' } else { $h } }
function New-Rule($property, $value) { New-Object System.Windows.Automation.PropertyCondition($property, $value) }
function Get-Pattern($item, $kind) { $found = $null; if ($item.TryGetCurrentPattern($kind::Pattern, [ref]$found)) { $found } }
function Find-Item([string]$name) {
    for ($i = 0; $i -lt 40; $i++) {
        foreach ($title in 'Pluuu Player Bedienung', 'Pluuu Player') {
            $h = Get-Window $title
            if ($h -eq [IntPtr]::Zero) { continue }
            # Der letzte Treffer, der kein reiner Text ist: So gewinnt ein Knopf gegen die Überschrift mit demselben Namen.
            # Baut sich die Seite gerade um, meldet Windows manchmal einen Fehler statt der Liste. Dann gleich noch einmal.
            $all = try { @($Element::FromHandle($h).FindAll($Below, (New-Rule $Element::NameProperty $name)) | Where-Object { $_.Current.ControlType.ProgrammaticName -ne 'ControlType.Text' }) } catch { @() }
            if ($all.Count) { return $all[-1] }
        }
        Start-Sleep -Milliseconds 250
    }
    throw "Nicht gefunden: $name"
}

# Geht Element für Element vor. Langsamer, aber ein einzelnes kaputtes Element verdeckt dann nicht alle anderen.
function Get-Everything($root) {
    $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
    # Woran es liegt, zeigt der Weg vom Fenster bis zur Stelle, samt den Namen der Klassen.
    function Write-Trouble([string]$what, $item, $trouble) {
        # Ist das Element inzwischen weg, lässt sich auch sein Weg nicht mehr lesen. Der Hinweis darf die Prüfung nie abbrechen.
        $way = try { for ($i = 0; $item -and $i -lt 9; $i++) { "$($item.Current.ClassName) '$($item.Current.Name)' $($item.Current.BoundingRectangle)"; $item = $walker.GetParent($item) } } catch { 'schon weg' }
        Write-Host "HINWEIS nicht lesbar $what`: $($way -join ' < ') [$($trouble.Exception.GetBaseException().Message)]"
    }
    $open = New-Object System.Collections.Stack; $open.Push($root)
    while ($open.Count) {
        $item = $open.Pop()
        try { $child = $walker.GetFirstChild($item) } catch { Write-Trouble 'unter' $item $_; continue }
        while ($child) {
            $child; $open.Push($child)
            try { $child = $walker.GetNextSibling($child) } catch { Write-Trouble 'nach' $child $_; $child = $null }
        }
    }
}

# Nur das eigene Fenster, nie was sonst auf dem Bildschirm ist
function Get-Picture($h, $r) {
    $picture = New-Object Drawing.Bitmap ($r.Right - $r.Left), ($r.Bottom - $r.Top)
    $canvas = [Drawing.Graphics]::FromImage($picture); $target = $canvas.GetHdc()
    [void][Win]::PrintWindow($h, $target, 2)
    $canvas.ReleaseHdc($target); $canvas.Dispose(); $picture
}
function Save-Window([string]$file, [bool]$withControls = $true) {
    $h = Get-Window 'Pluuu Player'; $r = New-Object Win+Rect; [void][Win]::GetWindowRect($h, [ref]$r)
    $picture = Get-Picture $h $r
    # Die Bedienung des Players liegt in einem eigenen, durchsichtigen Fenster darüber. Durchsichtiges kommt dort schwarz an.
    $over = Get-Window 'Pluuu Player Bedienung'
    if ($withControls -and $over -ne [IntPtr]::Zero) {
        $o = New-Object Win+Rect; [void][Win]::GetWindowRect($over, [ref]$o)
        $controls = Get-Picture $over $o; $controls.MakeTransparent([Drawing.Color]::Black)
        $canvas = [Drawing.Graphics]::FromImage($picture); $canvas.DrawImage($controls, $o.Left - $r.Left, $o.Top - $r.Top); $canvas.Dispose(); $controls.Dispose()
    }
    $picture.Save($file); $picture.Dispose()
}

foreach ($step in $Steps) {
    $verb, $value = $step -split ':', 2
    switch ($verb) {
        'click' {
            $item = Find-Item $value
            if ($p = Get-Pattern $item ([System.Windows.Automation.InvokePattern])) { $p.Invoke() }
            elseif ($p = Get-Pattern $item ([System.Windows.Automation.TogglePattern])) { $p.Toggle() }
            else { throw "Lässt sich nicht drücken: $value" }
        }
        'tempo' {
            # tempo:Filme drückt den Knopf und zeigt, wie lange die Oberfläche danach hing. Gesucht wird vorher, denn auch das Suchen hält die App auf.
            $button = Get-Pattern (Find-Item $value) ([System.Windows.Automation.InvokePattern])
            Start-Sleep -Milliseconds 700
            $from = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            $button.Invoke()
            Start-Sleep -Milliseconds 2300
            $stalls = @(Get-Content "$env:PLUUU_DATEN\haenger.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match '^(\d{13}) (\d+)$' -and [long]$Matches[1] - [int]$Matches[2] -ge $from - 40 } | ForEach-Object { [int]($_ -split ' ')[1] })
            $sum = $stalls | Measure-Object -Sum -Maximum
            [pscustomobject]@{ Seite = $value; Laengster = [int]$sum.Maximum; Summe = [int]$sum.Sum }
        }
        'set' { $name, $text = $value -split '=', 2; (Get-Pattern (Find-Item $name) ([System.Windows.Automation.ValuePattern])).SetValue($text) }
        'pick' {
            $name, $choice = $value -split '=', 2
            $list = Find-Item $name
            (Get-Pattern $list ([System.Windows.Automation.ExpandCollapsePattern])).Expand()
            Start-Sleep -Milliseconds 600
            $rule = New-Object System.Windows.Automation.AndCondition((New-Rule $Element::NameProperty $choice), (New-Rule $Element::ControlTypeProperty ([System.Windows.Automation.ControlType]::ListItem)))
            $entry = $list.FindFirst($Below, $rule)
            if (-not $entry) { throw "Eintrag fehlt: $choice" }
            (Get-Pattern $entry ([System.Windows.Automation.SelectionItemPattern])).Select()
        }
        'key' {
            $h = Get-Front; $key = [int][System.Windows.Forms.Keys]$value
            [void][Win]::PostMessage($h, 0x100, [IntPtr]$key, [IntPtr]1); [void][Win]::PostMessage($h, 0x101, [IntPtr]$key, [IntPtr]0xC0000001L)
        }
        'scroll' {
            # scroll:40 schiebt die Seite auf 40 Prozent ihrer Höhe.
            $rule = New-Rule $Element::IsScrollPatternAvailableProperty $true
            $page = $Element::FromHandle((Get-Front)).FindAll($Below, $rule) | ForEach-Object { Get-Pattern $_ ([System.Windows.Automation.ScrollPattern]) } |
                Where-Object { $_.Current.VerticallyScrollable } | Sort-Object { $_.Current.VerticalViewSize } | Select-Object -First 1
            if (-not $page) { throw 'Nichts zum Verschieben gefunden.' }
            $page.SetScrollPercent(-1, [double]$value)
        }
        'maus' {
            # maus:0.6,0.86 schiebt den Mauszeiger über das Fenster, als Anteil von Breite und Höhe. Nur in der Cloud, am eigenen PC würde es stören.
            if (-not $env:GITHUB_ACTIONS) { throw 'Die Maus bewegt sich nur in der Cloud.' }
            $x, $y = $value -split ',' | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) }
            $r = New-Object Win+Rect; [void][Win]::GetWindowRect((Get-Window 'Pluuu Player'), [ref]$r)
            foreach ($part in 0.02, 0.01, 0) { [void][Win]::SetCursorPos($r.Left + ($r.Right - $r.Left) * ($x - $part), $r.Top + ($r.Bottom - $r.Top) * $y); Start-Sleep -Milliseconds 120 }
        }
        'wait' { Start-Sleep -Milliseconds ([int]$value) }
        { $_ -in 'list', 'alle' } {
            # „alle“ nennt auch, was gerade aus dem Bild geschoben ist.
            foreach ($title in 'Pluuu Player Bedienung', 'Pluuu Player') {
                $h = Get-Window $title
                if ($h -eq [IntPtr]::Zero) { continue }
                $root = $Element::FromHandle($h)
                $found = try { $root.FindAll($Below, [System.Windows.Automation.Condition]::TrueCondition) } catch { Get-Everything $root }
                $found | Where-Object { $_.Current.Name -and ($verb -eq 'alle' -or -not $_.Current.IsOffscreen) } |
                    ForEach-Object { "$($_.Current.ControlType.ProgrammaticName -replace 'ControlType.', '') | $($_.Current.Name)" }
            }
        }
        'shot' { Save-Window $value }
        'film' {
            # film:C:\ordner=3 nimmt drei Sekunden lang so viele Bilder auf, wie der Rechner schafft.
            $folder, $seconds = $value -split '=', 2
            [void](New-Item -ItemType Directory -Force $folder)
            $clock = [Diagnostics.Stopwatch]::StartNew(); $number = 0
            while ($clock.Elapsed.TotalSeconds -lt [double]$seconds) {
                Save-Window (Join-Path $folder ('{0:0000}.png' -f $number++)) $false
                $rest = $number * 1000 / 15 - $clock.ElapsedMilliseconds
                if ($rest -gt 0) { Start-Sleep -Milliseconds $rest }
            }
            "$number Bilder in $([math]::Round($clock.Elapsed.TotalSeconds, 1)) s"
        }
        default { throw "Unbekannter Schritt: $step" }
    }
}
