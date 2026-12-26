# runs in windows powershell 5.1 and in powershell 7, also on linux and macos. changes nothing.
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
. "$root/windows/lib.ps1"
$script:passed = 0; $script:failed = 0
function Is($what, $want, $got) {
  if ("$want" -ceq "$got") { $script:passed++ } else { $script:failed++; "FAIL $what`n  want: $want`n  got:  $got" }
}

# made with openssl passwd -6
Is 'password hash' '$6$saltstring$svn8UoSVapNtMuq1ukKS4tPQd8iKwSMHWjl/O817G3uBnIFNjnQJuesI68u4OTLiBFdcbYEdFCoEOfaS35inz1' ([OldtopCrypt]::Hash('Hello world!', 'saltstring'))
Is 'password hash, 9 letters' '$6$abcdefghij./0123$VBqW6T1vJWX5dXE/TFBI5g8W64AsdDDajYvDUDF00/pXOaoWGyC/2YNldyPjfmjTWmvnSj2YlFR.0C8kPcIV81' ([OldtopCrypt]::Hash('pass word', 'abcdefghij./0123'))
Is 'password hash, 1 letters' '$6$a$AvQLBHPFSbE4d9QOBrglBdXuv.jRoEFLHgWJlsZ6XhNHrxkMbotj9kAr0GGhdZ5XM6DM29/LJ9jZin3Aj8Tph0' ([OldtopCrypt]::Hash('x', 'a'))
Is 'password hash, 71 letters' '$6$0123456789abcdef$u5nV56oFSOXvEsV/WTi7OFB1FVbwP6CxGtsqgir0ZOszhfil9ub37BLm7YhNa8taGE/Xr.yUtv/s4gcDfJ/Z80' ([OldtopCrypt]::Hash((('p' * 70) + 'q'), '0123456789abcdef'))
Is 'password hash, 8 letters' '$6$saltsalt$7z2d9Cz49XJzXX8bRRt8f7Z1BP6Z1pph3lVhYaSz/r5Upp1ENQD784nvkwuVVJiNgkJz9aUUHN.juLlbKzpd60' ([OldtopCrypt]::Hash((-join [char[]]@(1087,1072,1088,1086,1083,1100,32,8364)), 'saltsalt'))
Is 'salts differ' $true ([OldtopCrypt]::NewSalt() -cne [OldtopCrypt]::NewSalt())
Is 'salt letters' $true ([OldtopCrypt]::NewSalt() -cmatch '^[./0-9A-Za-z]{16}$')

$template = [IO.File]::ReadAllText("$root/scripts/lib/user-data.yaml")
$values = @{ KEYBOARD = 'us'; TIMEZONE = 'Europe/Berlin'; BOX_NAME = 'box'; BOX_USER = 'sam'; PASSWORD_HASH = '$6$a$b'; SSH_KEYS = @('ssh-ed25519 AAAA "x" \y') }
$data = Get-OldtopUserData $template $values
Is 'every value is filled in' $false ($data -match '@[A-Z_]+@')
Is 'quotes and backslashes' $true $data.Contains('authorized-keys: ["ssh-ed25519 AAAA \"x\" \\y"]')
Is 'no windows line ends' $false $data.Contains("`r")
if ($env:OLDTOP_USER_DATA) { Is 'same file as the bash scripts write' ([IO.File]::ReadAllText($env:OLDTOP_USER_DATA)) $data }
$values.SSH_KEYS = @()
Is 'no ssh key' $true (Get-OldtopUserData $template $values).Contains('authorized-keys: []')
$values.Remove('BOX_USER')
Is 'a missing value stops it' 'no value for BOX_USER' $(try { Get-OldtopUserData $template $values } catch { $_.Exception.Message })

function Laptop([hashtable]$change = @{}) {
  $f = @{ Admin = $true; Firmware = 'UEFI'; Processor = 9; Memory = 7.7GB; OnBattery = $false; DiskStyle = 'GPT'; DiskBus = 'NVMe'
    Free = 100GB; CanShrink = 50GB; Encrypted = 'no' }
  foreach ($k in $change.Keys) { $f[$k] = $change[$k] }
  @(Get-OldtopProblems $f) -join '; '
}
Is 'a normal laptop' '' (Laptop)
Is 'sata is fine' '' (Laptop @{ DiskBus = 'SATA' })
foreach ($c in @(
    @{ Processor = 12 }, @{ Firmware = 'Legacy' }, @{ Firmware = '' }, @{ DiskStyle = 'MBR' }, @{ DiskBus = 'USB' }, @{ DiskBus = '' }, @{ DiskBus = 'RAID' },
    @{ Memory = 4GB }, @{ Free = 8GB }, @{ OnBattery = $true }, @{ CanShrink = 3GB }, @{ CanShrink = -1 }, @{ Encrypted = 'yes' }, @{ Encrypted = 'unknown' }, @{ Admin = $false })) {
  Is "refuses $($c.Keys) = $($c.Values)" $true ((Laptop $c) -ne '')
}
Is 'refuses when it knows nothing' $true (@(Get-OldtopProblems @{}).Count -gt 4)

$r = Get-OldtopRelease ([IO.File]::ReadAllText("$root/scripts/lib/release.sh"))
Is 'ubuntu address' $true ($r.UBUNTU_URLS -match "^https://releases\.ubuntu\.com/[0-9.]+/$([regex]::Escape($r.UBUNTU_ISO)) https://\S+\.iso$")

Is 'bitlocker off or paused' 'no' (Get-OldtopEncryption @{ ProtectionStatus = 0 })
Is 'bitlocker on' 'yes' (Get-OldtopEncryption @{ ProtectionStatus = 1 })
Is 'bitlocker state not known' 'unknown' (Get-OldtopEncryption @{ ProtectionStatus = 2 })
Is 'no bitlocker on this windows' 'no' (Get-OldtopEncryption $null)

function Bad($name, $value) { @(Test-OldtopAnswer $name $value).Count -gt 0 }
foreach ($c in @(@('BOX_NAME', 'oldtop'), @('BOX_USER', 'sam'), @('AGENTS', 'claude codex'), @('KEYBOARD', 'us'), @('WIFI_SSID', 'my net'), @('WIFI_SSID', ''),
    @('WIFI_PASSWORD', ''), @('WIFI_PASSWORD', 'password'), @('PASSWORD', '12345678'))) { Is "accepts $c" $false (Bad $c[0] $c[1]) }
foreach ($c in @(@('BOX_NAME', '-x'), @('BOX_NAME', 'Box'), @('BOX_USER', 'agent'), @('BOX_USER', 'Sam'), @('BOX_USER', "a`nb"), @('BOX_USER', "sam`n"), @('AGENTS', ''), @('AGENTS', '../x'),
    @('KEYBOARD', 'US'), @('WIFI_SSID', ('x' * 33)), @('WIFI_PASSWORD', 'short'), @('PASSWORD', 'short'))) { Is "refuses $c" $true (Bad $c[0] $c[1]) }

# our files on the partition
$t = Join-Path ([IO.Path]::GetTempPath()) "oldtop-test-$PID"
Write-OldtopSeed $root $t @{ KEYBOARD = 'us'; TIMEZONE = 'Etc/UTC'; BOX_NAME = 'box'; BOX_USER = 'sam'; PASSWORD_HASH = 'h'; SSH_KEY = ''; AGENTS = 'claude'; WIFI_SSID = 'net'; WIFI_PASSWORD = 'pa"ss word'; WIFI_HIDDEN = 'no' }
Is 'wifi file' "net`npa""ss word`nno`n" ([IO.File]::ReadAllText("$t/private/wifi/1.net"))
Is 'says there is no key' "BOX_NAME=box`nBOX_USER=sam`nAGENTS=claude`nSSH_KEY=none`n" ([IO.File]::ReadAllText("$t/private/box.conf"))
Is 'the scripts are there' $true (Test-Path "$t/oldtop/scripts/box/agents/claude.sh")
Is 'and none has windows line ends' 0 @(Get-ChildItem -Recurse -File "$t/oldtop" | Where-Object { [IO.File]::ReadAllText($_.FullName).Contains("`r") }).Count
if ($env:OLDTOP_SEED) {
  $list = { param($d) (Get-ChildItem -Recurse -File $d | ForEach-Object { $_.FullName.Substring($d.Length).Replace('\', '/') + ' ' + (Get-FileHash $_.FullName).Hash } | Sort-Object) -join "`n" }
  Write-OldtopSeed $root "$t-2" @{ KEYBOARD = 'us'; TIMEZONE = 'Europe/Berlin'; BOX_NAME = 'box'; BOX_USER = 'sam'; PASSWORD_HASH = '$6$a$b'; SSH_KEY = 'ssh-ed25519 AAAA test'; AGENTS = 'claude'; WIFI_SSID = 'net'; WIFI_PASSWORD = 'password1'; WIFI_HIDDEN = 'no' }
  Is 'same files as the bash scripts write' (& $list (Resolve-Path $env:OLDTOP_SEED).Path) (& $list (Resolve-Path "$t-2").Path)
}
New-Item -ItemType Directory -Force "$t/boot/grub" | Out-Null
[IO.File]::WriteAllText("$t/boot/grub/grub.cfg", "menuentry x {`n`tlinux`t/casper/vmlinuz  ---`n}`n")
Set-OldtopToRam $t
Is 'the installer runs from memory' "menuentry x {`n`tlinux`t/casper/vmlinuz toram nopersistent  ---`n}`n" ([IO.File]::ReadAllText("$t/boot/grub/grub.cfg"))
1..60 | ForEach-Object { "$('0' * 32)  ./nope$_" } | Set-Content "$t/md5sum.txt"
Is 'missing files are noticed' 60 @(Get-OldtopBadFiles $t).Count
Set-Content "$t/md5sum.txt" ''
Is 'an empty list is not trusted' 1 @(Get-OldtopBadFiles $t).Count
Remove-Item -Recurse -Force $t, "$t-2" -ErrorAction SilentlyContinue

if ($env:OS -eq 'Windows_NT') {
  $facts = Get-OldtopFacts
  foreach ($k in 'Admin', 'Firmware', 'Processor', 'Memory', 'OnBattery', 'DiskStyle', 'DiskBus', 'DiskSize', 'Free', 'CanShrink', 'Encrypted') { "  $k = $($facts[$k])" }
  Is 'reads the memory' $true ($facts.Memory -gt 1GB)
  Is 'reads the disk' $true ($facts.DiskSize -gt 10GB)
}
"lib.test.ps1: $($script:passed) passed, $($script:failed) failed"
exit $(if ($script:failed) { 1 } else { 0 })
