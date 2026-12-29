# Zeigt aus dem Speicherabbild der laufenden App, wer Ansichten festhält. Aufruf: halter.ps1 -Id 1234 -Types DetailPage,PlayerView
param([Parameter(Mandatory)][int]$Id, [Parameter(Mandatory)][string[]]$Types, [int]$Each = 2)
$tool = "$env:USERPROFILE\.dotnet\tools\dotnet-dump.exe"
if (-not (Test-Path $tool)) { dotnet tool install --global dotnet-dump 2>&1 | Out-Null }
$dump = "$env:TEMP\pluuu-$Id.dmp"
& $tool collect -p $Id -o $dump --type Heap | Out-Null
foreach ($type in $Types) {
    $table = & $tool analyze $dump -c "dumpheap -type $type" -c 'exit' | Where-Object { $_ -match "^\s*([0-9a-f]+)\s+\d+\s+[\d,]+\s+PluuuPlayer\.\w+\.$type\s*$" } | Select-Object -First 1
    if (-not $table) { "Keine Ansicht $type im Speicher"; continue }
    $mt = [regex]::Match($table, '[0-9a-f]{8,}').Value
    $all = @(& $tool analyze $dump -c "dumpheap -mt $mt" -c 'exit' | Where-Object { $_ -match "^\s*([0-9a-f]{8,})\s+$mt" } | ForEach-Object { [regex]::Match($_, '[0-9a-f]{8,}').Value })
    foreach ($address in $all | Select-Object -First $Each) {
        "`n===== $type $address, eine von $($all.Count)"
        # Lange Ketten gleicher Typen auf eine Zeile kürzen. Wichtig sind Anfang und Ende.
        $last = ''; $same = 0; $lines = @()
        foreach ($line in & $tool analyze $dump -c "gcroot $address" -c 'exit' | Select-Object -Skip 3) {
            $name = if ($line -match '->\s+[0-9a-f]+\s+(.+?)\s*$') { $Matches[1] } else { $line.Trim() }
            if (-not $name) { continue }
            if ($name -eq $last) { $same++; continue }
            if ($same) { $lines[-1] += "  (x$($same + 1))" }
            $lines += $name; $last = $name; $same = 0
        }
        $lines | Select-Object -First 110 | ForEach-Object { '  ' + $_.Substring(0, [math]::Min($_.Length, 190)) }
    }
}
Remove-Item $dump -ErrorAction SilentlyContinue
