#!/usr/bin/env bash
# runs inside the ubuntu installer, after ubuntu is on the disk. copies oldtop over.
set -euo pipefail
seed=/run/oldtop
t=/target
mkdir -p $t/opt/oldtop $t/etc/oldtop/wifi
cp -R $seed/oldtop/. $t/opt/oldtop/
cp $seed/private/box.conf $t/etc/oldtop/box.conf
cp $seed/private/wifi/*.net $t/etc/oldtop/wifi/ 2>/dev/null || true
if [ -d $seed/private/logins ]; then cp -R $seed/private/logins $t/etc/oldtop/; fi
chown -R 0:0 $t/opt/oldtop $t/etc/oldtop
if [ -d $t/etc/oldtop/logins ]; then chmod -R u=rwX,go= $t/etc/oldtop/logins; fi
chmod -R u=rwX,go=rX $t/opt/oldtop
chmod 755 $t/opt/oldtop/scripts/*.sh $t/opt/oldtop/scripts/box/*.sh $t/opt/oldtop/scripts/box/oldtop
chmod 755 $t/etc/oldtop; chmod 644 $t/etc/oldtop/box.conf
chmod 700 $t/etc/oldtop/wifi; chmod 600 $t/etc/oldtop/wifi/* 2>/dev/null || true
cp $t/opt/oldtop/scripts/box/oldtop-setup.service $t/etc/systemd/system/oldtop-setup.service
mkdir -p $t/etc/systemd/system/multi-user.target.wants $t/etc/systemd/system/getty@tty1.service.d $t/etc/default/grub.d \
  $t/etc/cloud/cloud.cfg.d $t/etc/systemd/system/cloud-.service.d
# from the very first start: a progress screen instead of start messages
cp $t/opt/oldtop/scripts/box/getty.conf $t/etc/systemd/system/getty@tty1.service.d/oldtop.conf
cp $t/opt/oldtop/scripts/box/grub.cfg $t/etc/default/grub.d/90-oldtop.cfg
cp $t/opt/oldtop/scripts/box/quiet-cloud.cfg $t/etc/cloud/cloud.cfg.d/99-oldtop.cfg
cp $t/opt/oldtop/scripts/box/quiet-cloud.conf $t/etc/systemd/system/cloud-.service.d/oldtop.conf
curtin in-target --target=$t -- update-grub || echo "oldtop: could not hide the start messages"
ln -sf ../oldtop-setup.service $t/etc/systemd/system/multi-user.target.wants/oldtop-setup.service

# the rest is so that nobody has to press "reboot now", pull the stick in time and press enter.
# next, and from now on, start from the disk that was just installed, also while the stick is still in
esp=$(lsblk -no PARTUUID "$(findmnt -no SOURCE $t/boot/efi)" 2>/dev/null) || esp=''
# the installer itself does not have this program, but the new system does
boot_entries() { curtin in-target --target=$t -- efibootmgr "$@"; }
if [ -n "$esp" ]; then
  entry=$(boot_entries -v | grep -i "$esp" | sed -nE 's/^Boot([0-9A-Fa-f]{4}).*/\1/p' | head -n 1) || entry=''
  if [ -n "$entry" ]; then
    order=$(boot_entries | sed -n 's/^BootOrder: *//p' | tr , '\n' | grep -vix "$entry" | paste -sd, -) || order=''
    boot_entries -q -o "$entry${order:+,$order}" || echo "oldtop: could not change the start order"
    # only if this works it is safe not to wait for the stick to be pulled
    if boot_entries -q -n "$entry"; then touch /run/casper-no-prompt; else echo "oldtop: could not set the next start"; fi
  fi
fi
# asks the installer for the same thing as its "reboot now" button. it waits until everything is written
systemd-run --quiet --collect /usr/bin/python3 -I -c '
import http.client, socket
class Installer(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect("/run/subiquity/socket")
c = Installer("localhost")
c.request("POST", "/shutdown?mode=%22REBOOT%22", headers={"Content-Length": "0"})
print(c.getresponse().status)' || echo "oldtop: press \"reboot now\" yourself"
