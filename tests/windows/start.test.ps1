# really changes the disk and the boot settings of the machine it runs on, then checks that undo takes it all back.
# only for a throwaway machine, so it refuses to run anywhere but on github's.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { 'this test changes the disk. it only runs on github'; exit 2 }
$root = Split-Path (Split-Path $PSScriptRoot)
. "$root/windows/lib.ps1"
. "$root/windows/start.ps1"
$script:passed = 0; $script:failed = 0
function Is($what, $want, $got) {
  if ("$want" -ceq "$got") { $script:passed++ } else { $script:failed++; "FAIL $what`n  want: $want`n  got:  $got" }
}
function Disk { (Get-Partition -DiskNumber 0 | Sort-Object Offset | ForEach-Object { "$($_.Guid) $($_.Offset) $($_.Size) $($_.GptType)" }) -join "`n" }
function Boot { (& bcdedit.exe /enum all | Out-String).Trim() }
$disk = Disk; $boot = Boot

# reads the start entries from the firmware itself, the way the laptop will see them
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Firmware {
  [StructLayout(LayoutKind.Sequential, Pack = 1)] struct Privilege { public int Count; public long Luid; public int Attr; }
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, int access, out IntPtr token);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValue(string host, string name, out long luid);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr t, bool off, ref Privilege p, int len, IntPtr a, IntPtr b);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern int GetFirmwareEnvironmentVariable(string name, string guid, byte[] buffer, int size);
  public static byte[] Read(string name) {
    IntPtr t; Privilege p = new Privilege(); p.Count = 1; p.Attr = 2;
    OpenProcessToken(GetCurrentProcess(), 0x28, out t);
    LookupPrivilegeValue(null, "SeSystemEnvironmentPrivilege", out p.Luid);
    AdjustTokenPrivileges(t, false, ref p, 0, IntPtr.Zero, IntPtr.Zero);
    byte[] b = new byte[4096];
    int n = GetFirmwareEnvironmentVariable(name, "{8be4df61-93ca-11d2-aa0d-00e098032b8c}", b, b.Length);
    byte[] r = new byte[n]; Array.Copy(b, r, n); return r;
  }
}
'@

Is 'nothing to undo' 'nothing to undo' (Undo-OldtopStart)
$l = New-OldtopPartition
$v = Get-Volume -DriveLetter $l
Is 'fat32, named CIDATA' 'FAT32 CIDATA' "$($v.FileSystem) $($v.FileSystemLabel)"
Is 'windows still has its drive' $true (Test-Path "$env:SystemDrive\Windows\System32\cmd.exe")
Is 'a second try is refused' 'there is already something from an earlier try. undo it first' $(try { New-OldtopPartition } catch { $_.Exception.Message })
Is 'no start without an installer' 'the installer is not on the partition' $(try { Set-OldtopNextStart $l } catch { $_.Exception.Message })

New-Item -ItemType Directory -Force "${l}:\EFI\BOOT" | Out-Null
Copy-Item "$env:SystemRoot\Boot\EFI\bootmgfw.efi" "${l}:\EFI\BOOT\BOOTX64.EFI"
Set-OldtopNextStart $l
$s = Get-OldtopState
$fw = & bcdedit.exe /enum '{fwbootmgr}' | Out-String
Is 'the next start is ours, once' $true ($fw -match "bootsequence\s+$([regex]::Escape($s.Entry))")
$entry = & bcdedit.exe /enum $s.Entry | Out-String
Is 'it points to the installer' $true ($entry -match '\\EFI\\BOOT\\BOOTX64\.EFI')
Is 'the partition has the right type' $OldtopEfiType "$((Get-Partition | Where-Object { $_.Guid -eq $s.Partition }).GptType)"
$entry; $fw
$next = [Firmware]::Read('BootNext')
Is 'the firmware has a next start' 2 $next.Length
if ($next.Length -eq 2) {
  $raw = [Firmware]::Read('Boot{0:X4}' -f [BitConverter]::ToUInt16($next, 0))
  $text = [Text.Encoding]::Unicode.GetString($raw)
  Is 'and it is ours' $true ($text.Contains('oldtop setup') -and $text.Contains('\EFI\BOOT\BOOTX64.EFI'))
  "  the entry: $([BitConverter]::ToString($raw).Replace('-', '').ToLower())"
}

Is 'undo' 'everything is back as it was' (Undo-OldtopStart)
Is 'the disk is as before' $disk (Disk)
Is 'the boot settings are as before' $boot (Boot)
Is 'nothing is left to undo' 'nothing to undo' (Undo-OldtopStart)

# stopped halfway: the partition is there, the start is not
$null = New-OldtopPartition
Is 'undo after half the work' 'everything is back as it was' (Undo-OldtopStart)
Is 'the disk is as before again' $disk (Disk)

# the real thing: ubuntu, copied and checked, ready to start
$release = Get-OldtopRelease ([IO.File]::ReadAllText("$root/scripts/lib/release.sh"))
$iso = "D:\$($release.UBUNTU_ISO)"
Get-OldtopIso $release $iso
$l = New-OldtopPartition
Copy-OldtopIso $iso "${l}:"
Is 'every file of ubuntu is right' '' (@(Get-OldtopBadFiles "${l}:" | Select-Object -First 5) -join '; ')
Set-OldtopToRam "${l}:"
Write-OldtopSeed $root "${l}:" @{ KEYBOARD = 'us'; TIMEZONE = (Get-OldtopTimeZone); BOX_NAME = 'box'; BOX_USER = 'sam'; PASSWORD_HASH = 'h'; SSH_KEY = ''; AGENTS = 'claude' }
Set-OldtopNextStart $l
Is 'the changed menu is the only difference' './boot/grub/grub.cfg is damaged' ('./' + (@(Get-OldtopBadFiles "${l}:") -join '; '))
"  $([math]::Round((Get-Volume -DriveLetter $l -ErrorAction SilentlyContinue).SizeRemaining / 1MB)) MB left on the partition"
Is 'undo with everything on it' 'everything is back as it was' (Undo-OldtopStart)
Is 'the disk is as before once more' $disk (Disk)
Is 'the time zone has a linux name' $true ((Get-OldtopTimeZone) -match '^[A-Za-z]+(/[A-Za-z_]+)*$')

# the written down partition is windows itself: must refuse
$c = Get-Partition -DriveLetter $env:SystemDrive[0]
Save-OldtopState @{ Disk = 0; WindowsPartition = $c.Guid; WindowsSize = $c.Size; Partition = $c.Guid; Entry = '' }
Is 'never removes windows' 'the partition is not the one oldtop made. nothing was removed' $(try { Undo-OldtopStart } catch { $_.Exception.Message })
Is 'and the disk is untouched' $disk (Disk)
Remove-Item $OldtopState
"start.test.ps1: $($script:passed) passed, $($script:failed) failed"
exit $(if ($script:failed) { 1 } else { 0 })
