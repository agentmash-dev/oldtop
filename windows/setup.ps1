# sets this laptop up as an oldtop box, without a usb stick. run it on the laptop, in powershell as administrator:
#   powershell -ExecutionPolicy Bypass -File windows\setup.ps1
# a person runs this. it asks for passwords. windows and all files stay until you pick the disk in the installer.
# take it back before that:  powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Undo
param([switch]$Undo)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. "$PSScriptRoot\lib.ps1"
. "$PSScriptRoot\start.ps1"
$repo = Split-Path $PSScriptRoot

function Stop-Setup($why) { Write-Host "stopped: $why" -ForegroundColor Red; exit 1 }
function Read-Secret($text) {
  $s = Read-Host $text -AsSecureString
  $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
}
function Read-Answer($name, $text, $default = '', [switch]$Secret) {
  while ($true) {
    $v = if ($Secret) { Read-Secret $text } else { (Read-Host $(if ($default) { "$text [$default]" } else { $text })).Trim() }
    if (-not $v -and $default) { $v = $default }
    $bad = @(Test-OldtopAnswer $name $v)
    if (-not $bad.Count) { return $v }
    Write-Host "  $($bad[0])"
  }
}

# agents may read this script and explain it, but a person has to run it
foreach ($v in 'CLAUDECODE', 'CODEX_SANDBOX', 'CODEX_THREAD_ID', 'CODEX_CI', 'GEMINI_CLI', 'CURSOR_AGENT', 'OPENCODE') {
  if ([Environment]::GetEnvironmentVariable($v)) { Stop-Setup 'this step is for a person. open your own powershell and run it there' }
}
if ([Console]::IsInputRedirected) { Stop-Setup 'this step needs a person at a real terminal' }

if ($Undo) {
  Undo-OldtopStart
  foreach ($f in Get-Item "$env:ProgramData\oldtop\*.iso*" -ErrorAction SilentlyContinue) { Write-Host "the download is still here, delete it if you don't need it: $($f.FullName)" }
  exit 0
}

$facts = Get-OldtopFacts
Write-Host "this laptop: $($facts.Model), disk $($facts.Disk), $([math]::Round($facts.DiskSize / 1GB)) GB"
$problems = @(Get-OldtopProblems $facts)
if ($problems.Count) { $problems | ForEach-Object { Write-Host "no   $_" }; Stop-Setup 'nothing was changed' }
if (Get-OldtopState) { Stop-Setup 'there is something from an earlier try. run this with -Undo first' }

Write-Host @'

this turns the laptop into a small linux machine for coding agents.
- now: ubuntu is downloaded and put on a small partition. windows and your files stay
- after the restart: the installer shows your disks. the disk you pick there is erased, with windows on it
- back up everything you want to keep, now
- do not use a laptop with a swollen or damaged battery

'@
if ((Read-Host 'type yes if your files are backed up and the battery looks fine') -cne 'yes') { Stop-Setup 'nothing was changed' }

$a = @{}
$a.BOX_NAME = Read-Answer BOX_NAME 'name of the box on your network' 'oldtop'
$a.BOX_USER = Read-Answer BOX_USER 'your username on it'
while ($true) {
  $pw = Read-Answer PASSWORD 'make up a password for it (8 or more characters)' -Secret
  if ($pw -ceq (Read-Secret 'type it again')) { break }
  Write-Host '  they do not match'
}
$a.PASSWORD_HASH = [OldtopCrypt]::Hash($pw, [OldtopCrypt]::NewSalt()); $pw = $null
$a.AGENTS = Read-Answer AGENTS 'agents to run: claude, codex, or both with a space between' 'claude'
$a.WIFI_SSID = Read-Answer WIFI_SSID 'wifi name (enter for a network cable)'
$a.WIFI_HIDDEN = 'no'
if ($a.WIFI_SSID) {
  $a.WIFI_PASSWORD = Read-Answer WIFI_PASSWORD 'wifi password (enter if it has none)' -Secret
  if ((Read-Host 'is that network hidden? yes/no [no]') -eq 'yes') { $a.WIFI_HIDDEN = 'yes' }
}
$a.KEYBOARD = Read-Answer KEYBOARD 'keyboard of this laptop, like us, gb, de, fr' 'us'
$a.TIMEZONE = Get-OldtopTimeZone
$a.SSH_KEY = ''
$key = (Read-Host 'public ssh key of another computer, if you have one (enter to skip)').Trim()
if ($key) {
  if ($key -cnotmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp\d+|sk-\S+) [A-Za-z0-9+/=]+( [^\x00-\x1f]*)?\z') { Stop-Setup 'that is not a public ssh key. nothing was changed' }
  $a.SSH_KEY = $key
}

$release = Get-OldtopRelease ([IO.File]::ReadAllText("$repo\scripts\lib\release.sh"))
$out = "$env:ProgramData\oldtop"
New-Item -ItemType Directory -Force $out | Out-Null
$iso = "$out\$($release.UBUNTU_ISO)"
try { Get-OldtopIso $release $iso } catch { Stop-Setup "$($_.Exception.Message). nothing was changed" }

try {
  Write-Host 'making a 4 GB partition'
  $letter = New-OldtopPartition
  Write-Host 'copying the installer. this takes a few minutes'
  Copy-OldtopIso $iso "${letter}:"
  Write-Host 'checking every file'
  $bad = @(Get-OldtopBadFiles "${letter}:")
  if ($bad.Count) { throw "the copy is not right: $($bad[0])" }
  Set-OldtopToRam "${letter}:"
  Write-OldtopSeed $repo "${letter}:" $a
  Set-OldtopNextStart $letter
} catch {
  $why = $_.Exception.Message
  Write-Host 'that did not work. taking it back'
  try { Write-Host (Undo-OldtopStart) } catch { Write-Host "could not take everything back: $($_.Exception.Message)" }
  Stop-Setup $why
}

Write-Host @"

ready. the next start goes to the installer, once.
- it takes a few minutes until you see something
- it stops at the disk screen. pick the laptop's own disk: $($facts.Disk), $([math]::Round($facts.DiskSize / 1GB)) GB
- "continue" after the summary erases that disk. until then you can switch the laptop off, and windows starts again
- changed your mind? run this again with -Undo
"@
if ((Read-Host 'type restart to restart now, or press enter to do it later') -ceq 'restart') { Restart-Computer -Force }
