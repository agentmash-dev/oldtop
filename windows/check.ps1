# can this laptop be set up without a usb stick? only looks, changes nothing.
# run it on the laptop, in powershell as administrator:
#   powershell -ExecutionPolicy Bypass -File windows\check.ps1
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\lib.ps1"
$f = Get-OldtopFacts
"laptop: $($f.Model), $([math]::Round($f.Memory / 1GB, 1)) GB of memory"
"disk:   $($f.Disk), $([math]::Round($f.DiskSize / 1GB)) GB"
''
$problems = @(Get-OldtopProblems $f)
foreach ($p in $problems) { "no   $p" }
if ($problems.Count -eq 0) { 'ok   this laptop looks fine for a setup without a usb stick'; exit 0 }
exit 1
