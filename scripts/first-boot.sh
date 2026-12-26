#!/usr/bin/env bash
# sets the box up. runs by itself on the first boot, as root, and is safe to run again.
# part 1 works without internet. part 2 needs it and is retried until it works.
# lid, sleep, disk repair, crash restart, watchdog and battery steps follow eso-box, and the grub step
# follows homelab-mini. both are MIT, see THIRD_PARTY.md
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/lib/common.sh"
# shellcheck source=/dev/null
. "$here/lib/wifi.sh"
[ "$(id -u)" = 0 ] || die "run this as root on the box"
on_box || die "this only runs on the box"
exec 9>/run/oldtop-setup.lock
flock -n 9 || die "setup is already running"

conf=/etc/oldtop/box.conf
user=$(conf_get $conf BOX_USER)
agents=$(conf_get $conf AGENTS claude)
id "$user" >/dev/null 2>&1 || die "no user \"$user\" on this machine"
state=/var/lib/oldtop
mkdir -p $state; rm -f $state/setup-done $state/setup-error
# for the progress screen, see box/screen.sh: how far it is, and what went wrong
phase() { echo "$1" > $state/setup-phase; }
die() { printf 'error: %s\n' "$*" >&2; echo "$*" > $state/setup-error; exit 1; }
# shellcheck disable=SC2154
trap 'rc=$?; [ $rc = 0 ] || [ -s $state/setup-error ] || echo "this step did not work" > $state/setup-error' EXIT
phase 1
step() { say "== $*"; echo "$*" > $state/setup-step; }
put() { # path mode: write stdin there, only if it changed. returns 1 if nothing changed
  local t; t=$(mktemp); cat > "$t"
  if cmp -s "$t" "$1"; then rm -f "$t"; return 1; fi
  mkdir -p "$(dirname "$1")"; install -m "$2" "$t" "$1"; rm -f "$t"
}
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a

# ---------- part 1: no internet needed

step "never sleep, also with the lid closed"
put /etc/systemd/logind.conf.d/90-oldtop.conf 644 <<'EOF' && systemctl kill -s HUP systemd-logind || true
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
IdleAction=ignore
EOF
systemctl mask --quiet sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target

step "start again after power cuts and crashes"
if [ -f /etc/default/grub ]; then
  put /etc/default/grub.d/90-oldtop.cfg 644 < "$here/box/grub.cfg" && update-grub 2>/dev/null || true
fi
put /etc/sysctl.d/90-oldtop.conf 644 <<'EOF' && sysctl -q --system || true
kernel.panic=10
dev.tty.legacy_tiocsti=0
EOF
put /etc/systemd/system.conf.d/90-oldtop.conf 644 <<'EOF' || true
[Manager]
RuntimeWatchdogSec=60
EOF
if modinfo iTCO_wdt >/dev/null 2>&1; then
  # ubuntu blocks watchdog drivers from loading by themselves
  put /etc/systemd/system/oldtop-watchdog.service 644 <<'EOF' || true
[Unit]
Description=oldtop: load the intel watchdog, which restarts the machine after a freeze
DefaultDependencies=no
Before=sysinit.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=-/usr/sbin/modprobe iTCO_wdt
[Install]
WantedBy=sysinit.target
EOF
  systemctl daemon-reload; systemctl enable --quiet oldtop-watchdog.service
fi

step "use the whole disk"
root=$(findmnt -nvo SOURCE /)
if [ "$(lsblk -dnro TYPE "$root" 2>/dev/null)" = lvm ]; then
  free=$(vgs --noheadings --units b --nosuffix -o vg_free "$(lvs --noheadings -o vg_name "$root" | tr -d ' ')" | tr -d ' ')
  if [ "${free%.*}" -gt 1073741824 ]; then lvextend -q -r -l +100%FREE "$root"; fi
fi

step "battery"
for b in /sys/class/power_supply/BAT*; do
  [ -w "$b/charge_control_end_threshold" ] || continue
  put "/etc/systemd/system/oldtop-battery-$(basename "$b").service" 644 <<EOF || true
[Unit]
Description=oldtop: stop charging at 80%, which is easier on an old battery
[Service]
Type=oneshot
ExecStart=/bin/sh -c '[ ! -w $b/charge_control_start_threshold ] || echo 75 > $b/charge_control_start_threshold; echo 80 > $b/charge_control_end_threshold'
[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload; systemctl enable --quiet --now "oldtop-battery-$(basename "$b").service" || true
done

step "users"
# agents get their own login: no sudo, and no way into the person's files
id agent >/dev/null 2>&1 || useradd --create-home --shell /bin/bash --comment "coding agents" agent
passwd -l agent >/dev/null
chmod 700 "/home/$user" /home/agent
# root must never write inside /home/agent: the agent could have put a link there that points to a
# system file. so the agent user does this part itself. keys are added, never replaced: a phone may have its own.
# without a key it still makes the folders.
keys=/home/$user/.ssh/authorized_keys; [ -s "$keys" ] || keys=/dev/null
# shellcheck disable=SC2016
(cd / && runuser -u agent -- sh -c '
  umask 077; cd /home/agent || exit 1
  mkdir -p .ssh work && chmod 700 .ssh && touch .ssh/authorized_keys && chmod 600 .ssh/authorized_keys || exit 1
  while IFS= read -r k; do
    [ -z "$k" ] || grep -qxF -- "$k" .ssh/authorized_keys || printf "%s\n" "$k" >> .ssh/authorized_keys || exit 1
  done') < "$keys" || warn "could not finish the agent user's home"
loginctl enable-linger agent || true
ln -sf /opt/oldtop/scripts/box/oldtop /usr/local/bin/oldtop
# only this one command works without a password. it is owned by root. uninstall still asks, so an agent can't do it alone.
t=$(mktemp); cat > "$t" <<EOF
$user ALL=(root) NOPASSWD: /usr/local/bin/oldtop
$user ALL=(root) PASSWD: /usr/local/bin/oldtop uninstall, /usr/local/bin/oldtop uninstall --agent-files
EOF
visudo -cqf "$t" && install -m 440 "$t" /etc/sudoers.d/90-oldtop; rm -f "$t"

# the laptop's screen shows the progress, and login opens a guide instead of ubuntu's news
put /etc/systemd/system/getty@tty1.service.d/oldtop.conf 644 < "$here/box/getty.conf" && systemctl daemon-reload || true
if [ -d /etc/cloud ]; then
  put /etc/cloud/cloud.cfg.d/99-oldtop.cfg 644 < "$here/box/quiet-cloud.cfg" || true
  put /etc/systemd/system/cloud-.service.d/oldtop.conf 644 < "$here/box/quiet-cloud.conf" && systemctl daemon-reload || true
fi
put /etc/profile.d/oldtop-guide.sh 644 < "$here/box/login-guide.sh" || true
(cd / && runuser -u "$user" -- touch "/home/$user/.hushlogin") || true

step "ssh with keys only"
# set up from the laptop itself, there may be no other computer with a key. then nobody gets in over
# plain ssh, and tailscale can let its owner in.
if [ -s "/home/$user/.ssh/authorized_keys" ] || [ "$(conf_get $conf SSH_KEY)" = none ]; then
  if put /etc/ssh/sshd_config.d/10-oldtop.conf 644 <<EOF
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AllowUsers $user agent
EOF
  then sshd -t && { systemctl try-reload-or-restart ssh.service || true; }; fi
else
  die "no ssh key for $user. add one to /home/$user/.ssh/authorized_keys and run this again"
fi

step "terminals this machine does not know"
# ghostty, kitty and others send a name ubuntu may not know, and tmux then refuses to start
put /opt/oldtop/term.sh 644 <<'EOF' || true
if [ -n "${TERM:-}" ] && ! infocmp "$TERM" >/dev/null 2>&1; then export TERM=xterm-256color; fi
EOF
ln -sf /opt/oldtop/term.sh /etc/profile.d/oldtop-term.sh
# must come first: this file stops early for commands like "ssh box tmux"
grep -q oldtop/term.sh /etc/bash.bashrc || sed -i '1i [ ! -r /opt/oldtop/term.sh ] || . /opt/oldtop/term.sh' /etc/bash.bashrc

step "wifi"
install -d -m 700 -o root -g root /etc/oldtop/wifi
chown -R root:root /etc/oldtop/wifi; chmod -R go= /etc/oldtop/wifi
if ls /etc/oldtop/wifi/*.net >/dev/null 2>&1; then "$here/box/wifi-apply.sh"; fi
put /etc/systemd/system/oldtop-wifi-watch.service 644 <<'EOF' || true
[Unit]
Description=oldtop: reconnect the wifi if it died
[Service]
Type=oneshot
ExecStart=/opt/oldtop/scripts/box/wifi-watch.sh
EOF
put /etc/systemd/system/oldtop-wifi-watch.timer 644 <<'EOF' || true
[Unit]
Description=oldtop: check the wifi every minute
[Timer]
OnBootSec=3min
OnUnitActiveSec=1min
AccuracySec=10s
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload; systemctl enable --quiet --now oldtop-wifi-watch.timer

step "firewall"
if [ ! -f $state/tailscale-only ]; then
  # until tailscale works, ssh is open to the home network only
  for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 fe80::/10; do
    ufw allow from $net to any port 22 proto tcp comment oldtop-lan >/dev/null
  done
  ufw allow 5353/udp comment oldtop-mdns >/dev/null
fi
ufw default deny incoming >/dev/null
ufw allow in on tailscale0 to any port 22 proto tcp comment oldtop-tailscale >/dev/null
ufw --force enable >/dev/null

step "remove wifi passwords from the installer's leftovers"
chmod 700 /var/log/installer 2>/dev/null || true
python3 -I - /etc/oldtop/wifi /var/log/installer /var/lib/cloud /var/log/cloud-init.log /var/log/cloud-init-output.log <<'PY' || warn "could not clean the installer's logs"
import glob, json, os, sys
forms = set()
for net in glob.glob(sys.argv[1] + "/*.net"):
    lines = open(net, encoding="utf-8", errors="surrogateescape").read().split("\n")
    s = lines[1] if len(lines) > 1 else ""
    if s:
        # as it is, and how json, yaml and python would write it
        forms |= {s, json.dumps(s)[1:-1], json.dumps(s, ensure_ascii=False)[1:-1], s.replace("'", "''"), repr(s)[1:-1]}
forms = sorted((f.encode("utf-8", "surrogateescape") for f in forms), key=len, reverse=True)
files = [p for p in sys.argv[2:] if os.path.isfile(p)]
for top in sys.argv[2:]:
    files += [os.path.join(d, n) for d, _, names in os.walk(top) for n in names]
for p in files:
    if os.path.islink(p) or not os.path.isfile(p):
        continue
    with open(p, "r+b") as f:
        old = new = f.read()
        for form in forms:
            new = new.replace(form, b"[removed]")
        if new != old:
            f.seek(0); f.write(new); f.truncate()
PY

if [ "$(conf_get $conf SSH_KEY)" = none ]; then hint='log in, and a short guide helps you with the rest.'
else hint='nothing to do here. go on with the setup page on your other computer.
if that page does not find this laptop, type the address above there.'; fi
put /etc/issue.d/90-oldtop.issue 644 <<EOF || true

$(brand_art)

this laptop: \\n
address on this network: \\4

$hint

EOF

# ---------- part 2: needs internet

phase 2
step "waiting for internet"
online=no
for _ in $(seq 30); do
  if curl -fsS -m 10 -o /dev/null http://connectivity-check.ubuntu.com/ 2>/dev/null; then online=yes; break; fi
  sleep 10
done
[ "$online" = yes ] || die "no internet yet. trying again in a minute"

phase 3
step "packages"
apt-get -o DPkg::Lock::Timeout=600 update -q
apt-get -o DPkg::Lock::Timeout=600 install -yq qrencode tmux git curl ca-certificates jq iw avahi-daemon ncurses-term unattended-upgrades ufw >/dev/null
put /etc/apt/apt.conf.d/52oldtop 644 <<'EOF' || true
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

phase 4
step "tailscale"
if ! have tailscale; then
  codename=$(. /etc/os-release && echo "$VERSION_CODENAME")
  curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/$codename.noarmor.gpg" -o /usr/share/keyrings/tailscale-archive-keyring.gpg
  curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/$codename.tailscale-keyring.list" -o /etc/apt/sources.list.d/tailscale.list
  apt-get -o DPkg::Lock::Timeout=600 update -q
  apt-get -o DPkg::Lock::Timeout=600 install -yq tailscale >/dev/null
fi
systemctl enable --quiet --now tailscaled

step "agents"
put /etc/systemd/system/oldtop-agent@.service 644 <<'EOF' || true
[Unit]
Description=oldtop: keep the %i agent running
After=network.target
StartLimitIntervalSec=0

[Service]
Type=forking
User=agent
WorkingDirectory=/home/agent/work
Environment=TERM=xterm-256color LANG=C.UTF-8
# agents expect a terminal, so each one lives in its own tmux
ExecStart=/usr/bin/tmux -L oldtop-%i new-session -d -s %i -x 200 -y 50 /opt/oldtop/scripts/box/agent-loop.sh %i
ExecStop=/usr/bin/tmux -L oldtop-%i kill-server
Restart=always
RestartSec=15
# if memory runs out, stop agent work before ssh or tailscale
OOMScoreAdjust=300
OOMPolicy=continue

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
n=4
for a in $agents; do
  n=$((n + 1)); phase $n
  say "installing $a"
  runuser -l agent -c "/opt/oldtop/scripts/box/agent.sh $a install" || die "could not install $a"
  # a token from the stick. it is used once and then removed from here. without it, or if it is
  # refused, the person signs in as usual
  t=/etc/oldtop/logins/$a
  if [ -s "$t" ]; then
    say "signing in to $a"
    runuser -l agent -c "/opt/oldtop/scripts/box/agent.sh $a token" < "$t" || warn "the token for $a did not work"
    rm -f "$t"
  fi
  systemctl enable --quiet --now "oldtop-agent@$a.service"
done

touch $state/setup-done
echo finished > $state/setup-step
say "setup finished"
