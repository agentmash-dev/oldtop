# the part that changes something: a small partition for the installer, and a one-time start from it.
# every change is written down first, so Undo-OldtopStart can take it back. windows stays as it is until
# the person picks a disk in the installer. if the installer does not start, windows starts again next time.
# needs lib.ps1. plain ascii only.

$OldtopState = "$env:ProgramData\oldtop\start.json"
$OldtopLabel = 'CIDATA'
$OldtopEfiType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'

function Save-OldtopState([hashtable]$State) {
  New-Item -ItemType Directory -Force (Split-Path $OldtopState) | Out-Null
  $State | ConvertTo-Json | Set-Content -Encoding ASCII $OldtopState
}

function Get-OldtopState {
  if (-not (Test-Path $OldtopState)) { return $null }
  $o = Get-Content -Raw $OldtopState | ConvertFrom-Json
  $s = @{}
  foreach ($p in $o.PSObject.Properties) { $s[$p.Name] = $p.Value }
  $s
}

function Invoke-OldtopBcd {
  # bcdedit talks in the language of windows, so only its exit code and ids are used
  $out = & bcdedit.exe @args 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { throw "bcdedit $($args -join ' ') failed: $out" }
  $out
}

# makes the partition behind windows and returns its drive letter
function New-OldtopPartition {
  if (Get-OldtopState) { throw 'there is already something from an earlier try. undo it first' }
  if (@(Get-Volume | Where-Object { $_.FileSystemLabel -eq $OldtopLabel }).Count) { throw "a drive named $OldtopLabel is already here. pull the usb stick or rename it" }
  $c = Get-Partition -DriveLetter $env:SystemDrive[0]
  $new = [long][math]::Floor(($c.Size - $OldtopPartitionSize) / 1MB) * 1MB
  if ($new -lt ($c | Get-PartitionSupportedSize).SizeMin) { throw 'windows can not give away enough space' }
  $state = @{ Disk = $c.DiskNumber; WindowsPartition = $c.Guid; WindowsSize = $c.Size; Partition = ''; Entry = '' }
  Save-OldtopState $state
  $c | Resize-Partition -Size $new
  $p = New-Partition -DiskNumber $c.DiskNumber -Offset ($c.Offset + $new) -Size $OldtopPartitionSize -AssignDriveLetter
  $state.Partition = $p.Guid
  Save-OldtopState $state
  $p | Format-Volume -FileSystem FAT32 -NewFileSystemLabel $OldtopLabel -Confirm:$false | Out-Null
  $letter = ($p | Get-Partition).DriveLetter
  if (-not $letter) { throw 'windows gave the new partition no letter' }
  "$letter"
}

# the next start, and only that one, goes to the partition
function Set-OldtopNextStart([string]$Letter) {
  $state = Get-OldtopState
  if (-not $state -or -not $state.Partition) { throw 'there is no partition from oldtop' }
  if (-not (Test-Path "${Letter}:\EFI\BOOT\BOOTX64.EFI")) { throw 'the installer is not on the partition' }
  $m = [regex]::Match((Invoke-OldtopBcd /copy '{bootmgr}' /d 'oldtop setup'), '\{[0-9a-fA-F-]{36}\}')
  if (-not $m.Success) { throw 'bcdedit gave no id' }
  $state.Entry = $m.Value
  Save-OldtopState $state
  Invoke-OldtopBcd /set $state.Entry device "partition=${Letter}:" | Out-Null
  Invoke-OldtopBcd /set $state.Entry path '\EFI\BOOT\BOOTX64.EFI' | Out-Null
  # some laptops only start from partitions of this type
  Get-Partition | Where-Object { $_.Guid -eq $state.Partition } | Set-Partition -GptType $OldtopEfiType
  Invoke-OldtopBcd /set '{fwbootmgr}' bootsequence $state.Entry | Out-Null
}

# takes everything back. only removes what we wrote down, never something that only looks like it.
function Undo-OldtopStart {
  $state = Get-OldtopState
  if (-not $state) { return 'nothing to undo' }
  if ($state.Entry) {
    if ((Invoke-OldtopBcd /enum all) -match [regex]::Escape($state.Entry)) { Invoke-OldtopBcd /delete $state.Entry | Out-Null }
    $state.Entry = ''
    Save-OldtopState $state
  }
  if ($state.Partition) {
    $p = @(Get-Partition -DiskNumber $state.Disk | Where-Object { $_.Guid -eq $state.Partition })
    if ($p.Count -eq 1 -and $p[0].Size -le $OldtopPartitionSize -and $p[0].Guid -ne $state.WindowsPartition) { $p[0] | Remove-Partition -Confirm:$false }
    elseif ($p.Count) { throw 'the partition is not the one oldtop made. nothing was removed' }
    $state.Partition = ''
    Save-OldtopState $state
  }
  $c = Get-Partition -DiskNumber $state.Disk | Where-Object { $_.Guid -eq $state.WindowsPartition }
  if (-not $c) { throw 'could not find the windows partition' }
  if ($c.Size -lt $state.WindowsSize) { $c | Resize-Partition -Size $state.WindowsSize }
  Remove-Item $OldtopState
  'everything is back as it was'
}

function Get-OldtopTimeZone {
  # windows has its own names. this part of it knows the ones linux uses
  try {
    [void][Windows.Globalization.Calendar, Windows.Globalization, ContentType = WindowsRuntime]
    $z = (New-Object Windows.Globalization.Calendar).GetTimeZone()
    if ($z -match '^[A-Za-z0-9_+/-]+$') { return $z }
  } catch { }
  'Etc/UTC'
}

function Get-OldtopIso([hashtable]$Release, [string]$File) {
  if (-not (Test-Path $File)) {
    $ok = $false
    foreach ($url in $Release.UBUNTU_URLS -split ' ') {
      Write-Host "downloading ubuntu $($Release.UBUNTU_VERSION) (about 3 GB)"
      # continues where it stopped
      & curl.exe -fL --retry 5 --retry-delay 5 -C - -o "$File.part" $url
      if ($LASTEXITCODE -eq 0) { $ok = $true; break }
    }
    if (-not $ok) { throw 'the download failed. run this again, it continues' }
    Move-Item -Force "$File.part" $File
  }
  Write-Host 'checking the download'
  if ((Get-FileHash -Algorithm SHA256 $File).Hash -ne $Release.UBUNTU_SHA256) {
    Remove-Item $File
    throw 'the checksum is wrong, so the file was deleted. run this again'
  }
}

function Copy-OldtopIso([string]$Iso, [string]$Target) {
  $image = Mount-DiskImage -ImagePath $Iso -PassThru
  try {
    $from = ($image | Get-Volume).DriveLetter
    if (-not $from) { throw 'windows could not open the ubuntu image' }
    # 0 to 7 mean it worked
    $log = & robocopy.exe "${from}:\" "$Target\" /E /R:2 /W:2 /NFL /NDL /NJH /NP /A-:R | Out-String
    if ($LASTEXITCODE -ge 8) { throw "copying failed: $log" }
  } finally { Dismount-DiskImage -ImagePath $Iso | Out-Null }
}
