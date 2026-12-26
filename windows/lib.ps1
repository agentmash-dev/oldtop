# shared by the windows scripts. must run in windows powershell 5.1, which every windows 10 and 11 has.
# plain ascii only: 5.1 reads files without a byte order mark in the local code page.

# laptops with "8 GB" show a bit less. the installer copies itself to memory. it passed in a vm with 7 GB
# and in one with 6, so this leaves some room.
$OldtopMinMemory = 7GB
# our partition, and what windows keeps so it still runs if someone changes their mind
$OldtopPartitionSize = 4GB
$OldtopWindowsSpare = 5GB

function ConvertTo-OldtopJson([string]$Text) {
  if ($Text -match '[\x00-\x1f\x7f]') { throw 'text with control characters is not supported' }
  '"' + $Text.Replace('\', '\\').Replace('"', '\"') + '"'
}

if (-not ('OldtopCrypt' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
// the sha-512 password format of linux ("$6$"), with its default 5000 rounds
public static class OldtopCrypt {
  const string Letters = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
  static byte[] Fill(byte[] block, int length) {
    byte[] r = new byte[length];
    for (int i = 0; i < length; i++) r[i] = block[i % block.Length];
    return r;
  }
  static void Put(MemoryStream m, byte[] b) { m.Write(b, 0, b.Length); }
  public static string Hash(string password, string salt) {
    byte[] p = new UTF8Encoding(false).GetBytes(password), s = Encoding.ASCII.GetBytes(salt), a, b, c;
    using (SHA512 h = SHA512.Create()) {
      MemoryStream m = new MemoryStream();
      Put(m, p); Put(m, s); Put(m, p);
      b = h.ComputeHash(m.ToArray());
      m = new MemoryStream();
      Put(m, p); Put(m, s); Put(m, Fill(b, p.Length));
      for (int i = p.Length; i > 0; i >>= 1) Put(m, (i & 1) != 0 ? b : p);
      a = h.ComputeHash(m.ToArray());
      m = new MemoryStream();
      for (int i = 0; i < p.Length; i++) Put(m, p);
      byte[] pp = Fill(h.ComputeHash(m.ToArray()), p.Length);
      m = new MemoryStream();
      for (int i = 0; i < 16 + a[0]; i++) Put(m, s);
      byte[] ss = Fill(h.ComputeHash(m.ToArray()), s.Length);
      c = a;
      for (int r = 0; r < 5000; r++) {
        m = new MemoryStream();
        Put(m, (r & 1) != 0 ? pp : c);
        if (r % 3 != 0) Put(m, ss);
        if (r % 7 != 0) Put(m, pp);
        Put(m, (r & 1) != 0 ? c : pp);
        c = h.ComputeHash(m.ToArray());
      }
    }
    StringBuilder o = new StringBuilder("$6$" + salt + "$");
    int x = 0, y = 21, z = 42;
    for (int i = 0; i < 21; i++) {
      Add(o, (c[x] << 16) | (c[y] << 8) | c[z], 4);
      int t = x; x = y + 1; y = z + 1; z = t + 1;
    }
    Add(o, c[63], 2);
    return o.ToString();
  }
  static void Add(StringBuilder o, int v, int n) { for (; n > 0; n--) { o.Append(Letters[v & 63]); v >>= 6; } }
  public static string NewSalt() {
    byte[] r = new byte[16];
    using (RandomNumberGenerator g = RandomNumberGenerator.Create()) g.GetBytes(r);
    StringBuilder o = new StringBuilder();
    foreach (byte b in r) o.Append(Letters[b & 63]);
    return o.ToString();
  }
}
'@
}

# the installer's answers, from the same file the mac and linux scripts use
function Get-OldtopUserData([string]$Template, [hashtable]$Values) {
  $lines = foreach ($line in ($Template -replace "`r", '').TrimEnd("`n").Split("`n")) {
    $m = [regex]::Match($line, '@([A-Z_]+)@')
    if ($m.Success) {
      $key = $m.Groups[1].Value
      if (-not $Values.ContainsKey($key)) { throw "no value for $key" }
      $line = $line.Substring(0, $m.Index) + $(if ($Values[$key] -is [array]) { '[' + ((@($Values[$key]) | ForEach-Object { ConvertTo-OldtopJson $_ }) -join ', ') + ']' } else { ConvertTo-OldtopJson $Values[$key] }) + $line.Substring($m.Index + $m.Length)
    }
    $line
  }
  ($lines -join "`n") + "`n"
}

# 0 is off or paused, 1 is on, 2 means windows does not know. no entry at all means it can't be encrypted
function Get-OldtopEncryption($Volume) {
  if (-not $Volume) { return 'no' }
  switch ([int]$Volume.ProtectionStatus) { 0 { 'no' } 1 { 'yes' } default { 'unknown' } }
}

# what we need to know about this laptop. only reads.
function Get-OldtopFacts {
  $f = @{}
  $me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
  $f.Admin = $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  $f.Firmware = "$env:firmware_type"
  $f.Processor = [int](Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture
  $computer = Get-CimInstance Win32_ComputerSystem
  $f.Model = "$($computer.Manufacturer) $($computer.Model)"
  $f.Memory = [long]$computer.TotalPhysicalMemory
  $battery = @(Get-CimInstance Win32_Battery)
  # 1 means it runs from the battery
  $f.OnBattery = @($battery | Where-Object { $_.BatteryStatus -eq 1 }).Count -gt 0
  $part = Get-Partition -DriveLetter $env:SystemDrive[0]
  $disk = $part | Get-Disk
  $f.Disk = "$($disk.FriendlyName)".Trim()
  $f.DiskSize = [long]$disk.Size
  $f.DiskStyle = "$($disk.PartitionStyle)"
  $f.DiskBus = "$($disk.BusType)"
  $f.Free = [long](Get-Volume -DriveLetter $env:SystemDrive[0]).SizeRemaining
  # windows can only give away the space after its last file that can't be moved
  $f.CanShrink = -1L
  $f.Encrypted = 'unknown'
  if ($f.Admin) {
    try { $f.CanShrink = [long]($part.Size - ($part | Get-PartitionSupportedSize -ErrorAction Stop).SizeMin) } catch { }
    try {
      $v = Get-CimInstance -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume `
        -Filter "DriveLetter='$env:SystemDrive'" -ErrorAction Stop
      $f.Encrypted = Get-OldtopEncryption $v
    } catch { }
  }
  $f
}

# decides from the facts alone, so tests can feed it made-up laptops. anything unknown means stop.
function Get-OldtopProblems([hashtable]$f) {
  $gb = { param($n) '{0:0.#} GB' -f ($n / 1GB) }
  if ($f.Processor -ne 9) { 'this processor is not 64-bit intel or amd' }
  if ($f.Firmware -ne 'UEFI') { 'windows was not started with uefi. old bios laptops do not work' }
  if ($f.DiskStyle -ne 'GPT') { "the disk uses $($f.DiskStyle), not gpt" }
  if ($f.DiskBus -in @('USB', 'SD', 'File Backed Virtual', 'iSCSI', 'Spaces', 'Unknown', '')) { "windows does not run from a normal built-in disk ($($f.DiskBus))" }
  if ($f.DiskBus -eq 'RAID') { 'the disk is in raid mode. ubuntu may not see it. this needs a usb stick and a change in the bios' }
  if ($f.Memory -lt $OldtopMinMemory) { "it has $(& $gb $f.Memory) of memory. without a usb stick it needs 8 GB" }
  if ($f.Free -lt $OldtopPartitionSize + $OldtopWindowsSpare) { "only $(& $gb $f.Free) are free. it needs $(& $gb ($OldtopPartitionSize + $OldtopWindowsSpare))" }
  if ($f.OnBattery) { 'it runs from the battery. plug in the charger' }
  if (-not $f.Admin) { 'powershell does not run as administrator, so not everything could be checked' }
  else {
    if ($f.CanShrink -lt 0) { 'could not find out how much space windows can give away' }
    elseif ($f.CanShrink -lt $OldtopPartitionSize) { "windows can only give away $(& $gb $f.CanShrink) of its space, and we need $(& $gb $OldtopPartitionSize)" }
    if ($f.Encrypted -eq 'yes') { 'bitlocker is on. save its recovery key first, then pause it' }
    elseif ($f.Encrypted -ne 'no') { 'could not find out if bitlocker is on' }
  }
}

# version, file name, checksum and addresses, from the same file the mac and linux scripts use
function Get-OldtopRelease([string]$Text) {
  $r = @{}
  foreach ($m in [regex]::Matches($Text, '(?m)^(UBUNTU_[A-Z0-9]+)="?([^"\r\n]*)"?')) {
    $v = $m.Groups[2].Value
    foreach ($k in @($r.Keys)) { $v = $v.Replace('$' + $k, $r[$k]) }
    $r[$m.Groups[1].Value] = $v
  }
  if ($r.UBUNTU_SHA256 -notmatch '^[0-9a-f]{64}$' -or $r.UBUNTU_ISO -notmatch '^[a-z0-9.-]+\.iso$') { throw 'could not read scripts/lib/release.sh' }
  $r
}

# says what is wrong with an answer, or nothing. the same rules as scripts/lib/config.sh and wifi.sh
function Test-OldtopAnswer([string]$Name, [string]$Value, [string[]]$Agents = @('claude', 'codex')) {
  switch ($Name) {
    'BOX_NAME' { if ($Value -cnotmatch '^[a-z0-9]([a-z0-9-]{0,30}[a-z0-9])?\z') { 'use a-z, 0-9 and -, up to 32 characters' } }
    'BOX_USER' {
      if ($Value -cnotmatch '^[a-z_][a-z0-9_-]{0,30}\z') { 'use a-z, 0-9, - and _, starting with a letter' }
      elseif ($Value -in 'root', 'agent', 'admin', 'daemon', 'bin', 'sys', 'ubuntu', 'installer', 'nobody', 'sshd', 'sudo', 'adm', 'users') { 'the system already uses that name. pick another one' }
    }
    'AGENTS' {
      $list = @($Value -split ' ' | Where-Object { $_ })
      if (-not $list.Count) { 'name at least one' }
      foreach ($a in $list) { if ($Agents -cnotcontains $a) { "there is no agent called $a" } }
    }
    'KEYBOARD' { if ($Value -cnotmatch '^[a-z]{2,8}\z') { 'use a layout code like us or de' } }
    'WIFI_SSID' {
      if ($Value -match '[\x00-\x1f\x7f]') { 'control characters are not supported' }
      elseif ([Text.Encoding]::UTF8.GetByteCount($Value) -gt 32) { 'that is longer than 32 bytes' }
    }
    'WIFI_PASSWORD' {
      if ($Value -match '[\x00-\x1f\x7f]') { 'control characters are not supported' }
      elseif ($Value -and ([Text.Encoding]::UTF8.GetByteCount($Value) -lt 8 -or [Text.Encoding]::UTF8.GetByteCount($Value) -gt 63)) { 'a wifi password has 8 to 63 characters' }
    }
    'PASSWORD' { if ($Value.Length -lt 8) { 'use 8 or more characters' } }
    default { throw "unknown question $Name" }
  }
}

function Set-OldtopText([string]$Path, [string]$Text) {
  $dir = Split-Path $Path
  # new-item fails for the top of a drive
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
  # linux reads these: no byte order mark
  [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

# our files, next to the installer's. the same ones make_seed_dir in scripts/lib/image.sh writes
function Write-OldtopSeed([string]$Repo, [string]$Target, [hashtable]$Answers) {
  Set-OldtopText "$Target/meta-data" ''
  $template = [IO.File]::ReadAllText("$Repo/scripts/lib/user-data.yaml")
  Set-OldtopText "$Target/user-data" (Get-OldtopUserData $template @{
      KEYBOARD = $Answers.KEYBOARD; TIMEZONE = $Answers.TIMEZONE; BOX_NAME = $Answers.BOX_NAME; BOX_USER = $Answers.BOX_USER
      PASSWORD_HASH = $Answers.PASSWORD_HASH; SSH_KEYS = @($Answers.SSH_KEY | Where-Object { $_ })
    })
  # with linux line ends, also if git or an editor changed them here
  $from = (Resolve-Path "$Repo/scripts").Path
  foreach ($f in Get-ChildItem -Recurse -File $from) {
    Set-OldtopText "$Target/oldtop/scripts/$($f.FullName.Substring($from.Length + 1).Replace('\', '/'))" ([IO.File]::ReadAllText($f.FullName).Replace("`r`n", "`n"))
  }
  foreach ($f in 'LICENSE', 'THIRD_PARTY.md') { Set-OldtopText "$Target/oldtop/$f" ([IO.File]::ReadAllText("$Repo/$f").Replace("`r`n", "`n")) }
  $conf = "BOX_NAME=$($Answers.BOX_NAME)`nBOX_USER=$($Answers.BOX_USER)`nAGENTS=$($Answers.AGENTS)`n"
  if (-not $Answers.SSH_KEY) { $conf += "SSH_KEY=none`n" }
  Set-OldtopText "$Target/private/box.conf" $conf
  if ($Answers.WIFI_SSID) { Set-OldtopText "$Target/private/wifi/1.net" "$($Answers.WIFI_SSID)`n$($Answers.WIFI_PASSWORD)`n$($Answers.WIFI_HIDDEN)`n" }
}

# the installer copies itself to memory and lets go of the disk. it also must not add a partition for its logs
function Set-OldtopToRam([string]$Target) {
  $file = "$Target/boot/grub/grub.cfg"
  $old = [IO.File]::ReadAllText($file)
  $new = [regex]::Replace($old, '(linux[ \t]+/casper/\S*vmlinuz)', '$1 toram nopersistent')
  if ($new -ceq $old) { throw 'could not change the boot menu of the installer' }
  (Get-Item $file).IsReadOnly = $false
  Set-OldtopText $file $new
}

# compares every copied file with the list ubuntu ships. returns the bad ones
function Get-OldtopBadFiles([string]$Target) {
  $md5 = [Security.Cryptography.MD5]::Create()
  $n = 0
  foreach ($line in [IO.File]::ReadAllLines("$Target/md5sum.txt")) {
    if ($line -notmatch '^([0-9a-f]{32})\s+\./(.+)$') { continue }
    $want = $Matches[1]; $name = $Matches[2]; $n++
    if (-not (Test-Path -LiteralPath "$Target/$name")) { "$name is missing"; continue }
    $s = [IO.File]::OpenRead("$Target/$name")
    try { $got = [BitConverter]::ToString($md5.ComputeHash($s)).Replace('-', '').ToLower() } finally { $s.Close() }
    if ($got -ne $want) { "$name is damaged" }
  }
  if ($n -lt 50) { "the list of files is too short ($n)" }
}
