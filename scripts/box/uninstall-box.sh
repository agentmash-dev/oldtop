#!/usr/bin/env bash
# removes oldtop from the box. ubuntu, your files, the wifi, tailscale, the firewall and
# key-only ssh stay, so you don't lose access. --agent-files also deletes the agent user.
set -euo pipefail
# shellcheck source=/dev/null
. /opt/oldtop/scripts/lib/common.sh
case "$#:${1:-}" in 0:|1:--agent-files) ;; *) die "usage: sudo oldtop uninstall [--agent-files]" ;; esac
[ -t 0 ] || die "a person has to confirm this. run it in a terminal"
say "this stops the agents and removes oldtop. ubuntu, wifi, tailscale and the firewall stay."
if [ "${1:-}" = --agent-files ]; then say "it also deletes the agent user with everything in /home/agent:"; du -sh /home/agent || true; ls -A /home/agent/work || true; fi
[ "$(ask 'type uninstall to go on: ')" = uninstall ] || die "stopped. nothing was changed."
for u in $(systemctl list-units --all --plain --no-legend 'oldtop-*' | awk '{ print $1 }'); do
  systemctl disable --quiet --now "$u" 2>/dev/null || true
done
/opt/oldtop/scripts/box/battery.sh off || true
rm -rf /etc/systemd/system/oldtop-* /etc/systemd/system/*.wants/oldtop-*
rm -f /etc/systemd/logind.conf.d/90-oldtop.conf /etc/default/grub.d/90-oldtop.cfg /etc/default/grub.d/91-oldtop-screen.cfg /etc/sysctl.d/90-oldtop.conf \
  /etc/systemd/system.conf.d/90-oldtop.conf /etc/profile.d/oldtop-term.sh /etc/issue.d/90-oldtop.issue \
  /etc/apt/apt.conf.d/52oldtop /etc/sudoers.d/90-oldtop \
  /etc/systemd/system/getty@tty1.service.d/oldtop.conf /etc/profile.d/oldtop-guide.sh /var/log/oldtop-setup.log \
  /etc/cloud/cloud.cfg.d/99-oldtop.cfg /etc/systemd/system/cloud-.service.d/oldtop.conf
sed -i '/oldtop\/term.sh/d' /etc/bash.bashrc
systemctl unmask --quiet sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
systemctl daemon-reload; systemctl kill -s HUP systemd-logind || true
if have update-grub; then update-grub 2>/dev/null || true; fi
if [ "${1:-}" = --agent-files ]; then
  loginctl disable-linger agent || true; loginctl terminate-user agent 2>/dev/null || true; sleep 2
  userdel -r agent 2>/dev/null || warn "could not fully remove the agent user"
fi
rm -rf /opt/oldtop /etc/oldtop /var/lib/oldtop /usr/local/bin/oldtop
say "done. closing the lid puts the laptop to sleep again."
