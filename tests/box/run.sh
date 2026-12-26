#!/usr/bin/env bash
# runs the real first-boot setup in a container with systemd. needs docker and internet.
# it can't test the installer, wifi, the lid or a real start. tests/vm does the first of those.
# shellcheck disable=SC1091,SC2016,SC2086,SC2154
. "$(dirname "$0")/../lib.sh"
# two boxes side by side to save time: "a" for access, crashes and restarts, "b" for running setup again, wifi and uninstall
if [ $# -eq 0 ]; then
  docker build -q -t oldtop-test-box "$ROOT/tests/box" >/dev/null || exit 1
  bash "$0" a > "$T/a" 2>&1 & a=$!
  bash "$0" b > "$T/b" 2>&1 & b=$!
  rc=0; wait $a || rc=1; wait $b || rc=1
  cat "$T/a" "$T/b"; exit $rc
fi
part=$1
name=oldtop-test-$part-$$
trap 'docker rm -f $name >/dev/null 2>&1; rm -rf "$T"' EXIT
docker build -q -t oldtop-test-box "$ROOT/tests/box" >/dev/null || exit 1
docker run -d --name $name --privileged --cgroupns=private --tmpfs /run --tmpfs /tmp oldtop-test-box >/dev/null || exit 1
x() { docker exec -i $name "$@" 2>&1; }
yes_no() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
up() { for _ in $(seq 40); do case $(x systemctl is-system-running) in running|degraded) return ;; esac; sleep 1; done; }
up

ssh-keygen -q -t ed25519 -N '' -f "$T/key"
x bash -c 'useradd -m -s /bin/bash sam; echo sam:pw12345678 | chpasswd; install -d -m 700 -o sam -g sam /home/sam/.ssh; mkdir -p /opt/oldtop /etc/oldtop/wifi /var/log/installer; echo secret > /home/sam/private; chmod 644 /home/sam/private'
x bash -c 'cat > /home/sam/.ssh/authorized_keys; chown sam: /home/sam/.ssh/authorized_keys' < "$T/key.pub"
x bash -c 'cat > /root/key; chmod 600 /root/key' < "$T/key"
COPYFILE_DISABLE=1 tar -C "$ROOT" -cf - scripts | docker exec -i $name tar -C /opt/oldtop --no-same-owner -xf - 2>/dev/null
x bash -c 'chown -R 0:0 /opt/oldtop; printf "BOX_NAME=box\nBOX_USER=sam\nAGENTS=claude codex\n" > /etc/oldtop/box.conf; printf "home\nwifi-secret-1\nno\n" > /etc/oldtop/wifi/1.net; echo "psk: wifi-secret-1" > /var/log/installer/autoinstall-user-data'

x bash -c 'cat > /etc/oldtop/wifi/2.net' <<'Q'
home2
pa"ss\word1
no
Q
x bash -c 'cat > /var/log/installer/escaped.json' <<'Q'
{"p": "pa\"ss\\word1"}
Q

x /opt/oldtop/scripts/first-boot.sh > "$T/log"; rc=$?
[ $rc = 0 ] || tail -n 25 "$T/log"
is "first boot works" 0 $rc
s() { x ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o LogLevel=ERROR -i /root/key "$@"; }

x rm /etc/oldtop/wifi/2.net
if [ $part = a ]; then
is "wifi password removed from logs" "psk: [removed]" "$(x cat /var/log/installer/autoinstall-user-data)"
is "an escaped password too" '{"p": "[removed]"}' "$(x cat /var/log/installer/escaped.json)"
is "ssh with the key" sam "$(s sam@localhost whoami)"
is "ssh as the agent user" agent "$(s agent@localhost whoami)"
has "ssh without a key" "Permission denied (publickey)" "$(x ssh -o StrictHostKeyChecking=no -o LogLevel=ERROR -o BatchMode=yes -o IdentityFile=/none sam@localhost true)"
is "agent has no sudo" no "$(yes_no x runuser -l agent -c 'sudo -n true')"
is "agent can't call oldtop as root" no "$(yes_no x runuser -l agent -c 'sudo -n oldtop list-wifi')"
is "agent can't read the person's files" no "$(yes_no x runuser -l agent -c 'cat /home/sam/private')"
is "agent can't read wifi passwords" no "$(yes_no x runuser -l agent -c 'cat /etc/oldtop/wifi/1.net')"
is "the person's sudo needs a password" no "$(yes_no x runuser -l sam -c 'sudo -n id')"
is "except for oldtop" home "$(x runuser -l sam -c 'sudo -n oldtop list-wifi')"
is "uninstall needs the password" no "$(yes_no x runuser -l sam -c 'sudo -n oldtop uninstall')"
is "with any option" no "$(yes_no x runuser -l sam -c 'sudo -n oldtop uninstall --agent-files')"
has "and takes no others" usage "$(x runuser -l sam -c 'sudo -n oldtop uninstall x')"
has "agent names are checked" "which agent?" "$(x oldtop login '../../x;id')"
is "unknown terminal, tmux over ssh" ok "$(x env TERM=xterm-made-up ssh -tt -o LogLevel=ERROR -o StrictHostKeyChecking=no -i /root/key sam@localhost 'tmux new-session -d -s t && tmux kill-session -t t && echo ok' | tr -d '\r')"

d=$(x oldtop doctor); echo "$d" > "$T/doctor"
for w in "setup finished" "closing the lid does nothing" "sleep is off" "ssh takes keys only" "firewall is on" \
  "agents run as their own user" "claude is kept running" "codex is kept running" "claude is not signed in" "tailscale is not connected"; do has "doctor: $w" "$w" "$d"; done
has "waits for sign in" "waiting for you to sign in" "$(x runuser -l agent -c 'tmux -L oldtop-claude capture-pane -p -t claude')"

has "tailscale can be skipped" "without tailscale" "$(x runuser -l sam -c 'sudo -n oldtop tailscale --skip')"
d=$(x oldtop doctor)
has "doctor only warns then" "warn  no tailscale, as you chose" "$d"
is "and does not fail for it" 0 "$(grep -c 'FAIL.*tailscale' <<<"$d")"

x bash -c 'mkdir -p /tmp/power/BAT0 /tmp/power/BAT1; cd /tmp/power; echo 1500 > BAT0/charge_full; echo 5000 > BAT0/charge_full_design; echo 40 > BAT1/energy_full; echo 50 > BAT1/energy_full_design'
d=$(x env SYS_POWER=/tmp/power /opt/oldtop/scripts/box/doctor-box.sh)
has "a worn battery that counts in charge" "warn  the battery holds 30%" "$d"
has "one that counts in energy" "ok    battery holds 80%" "$d"
has "a laptop without a charge limit is told so" "info  BAT0 charges to 100%" "$d"
x bash -c 'echo 100 > /tmp/power/BAT0/charge_control_end_threshold'
has "a limit that is off" "warn  BAT0 charges to 100%" "$(x env SYS_POWER=/tmp/power /opt/oldtop/scripts/box/doctor-box.sh)"
x env SYS_POWER=/tmp/power /opt/oldtop/scripts/box/battery.sh on
has "and on" "ok    BAT0 stops charging at 80%" "$(x env SYS_POWER=/tmp/power /opt/oldtop/scripts/box/doctor-box.sh)"
is "the limit is set at every start" enabled "$(x systemctl is-enabled oldtop-battery)"

# the wifi card came back, but nothing runs on it. fake card, and commands that only write down what they were asked
# not in /tmp: nothing may be started from there
x bash -c 'mkdir -p /tmp/net/wlan0/wireless /opt/fake
printf "#!/bin/sh\nexit 1\n" > /opt/fake/ping; cp /opt/fake/ping /opt/fake/curl
printf "#!/bin/sh\necho \$1 >> /tmp/netplan-calls\n" > /opt/fake/netplan; chmod +x /opt/fake/*'
watch() { x env SYS_NET=/tmp/net PATH="/opt/fake:/usr/sbin:/usr/bin:/sbin:/bin" /opt/oldtop/scripts/box/wifi-watch.sh; }
has "a wifi card without its service gets it at the next check" "starting it" "$(watch)"
is "the settings are applied to it" "generate apply" "$(x cat /tmp/netplan-calls | tr '\n' ' ' | sed 's/ $//')"
x bash -c 'rm -rf /tmp/netplan-calls /tmp/net/wlan0; (sleep 8; mkdir -p /tmp/net/wlan1/wireless) >/dev/null 2>&1 &'
has "a missing card is restarted" "restarting the wifi card" "$(watch)"
is "and waited for" "generate apply" "$(x cat /tmp/netplan-calls | tr '\n' ' ' | sed 's/ $//')"
has "also under a new name" wlan1 "$(x cat /etc/netplan/60-oldtop-wifi.yaml)"
x rm -rf /tmp/net /opt/fake /etc/netplan/60-oldtop-wifi.yaml /run/oldtop-wifi-down

# a person follows the guide, with a pretend tailscale and claude. the code to scan shows up one second
# after the link, so the pretend sign-in has to take longer than that, like a real one
x bash -c 'cp /etc/oldtop/box.conf /root/conf; sed -i "s/^AGENTS=.*/AGENTS=claude/" /etc/oldtop/box.conf; rm -f /var/lib/oldtop/tailscale-skipped
c=$(readlink -f /home/agent/.local/bin/claude); mv /home/agent/.local/bin/claude /home/agent/claude.real
cat > /home/agent/.local/bin/claude; chmod 755 /home/agent/.local/bin/claude; chown agent: /home/agent/.local/bin/claude' <<'Q'
#!/bin/bash
case "$1 $2" in
  "auth status") [ -f ~/in ] ;;
  "auth login") echo "open https://claude.ai/fake"; sleep 4; touch ~/in ;;
  remote-control*) printf 'Trust this folder?\n\n> No, cancel\n  Yes, I trust this folder\n\nenter to confirm\n'; read -r a; read -rp "Enable? (y/n) " b; clear; echo "connected $a$b"; exec sleep 9999 ;;
esac
Q
x bash -c 'cat > /usr/local/bin/tailscale; chmod 755 /usr/local/bin/tailscale' <<'Q'
#!/bin/sh
case $1 in up) echo "https://login.tailscale.com/fake"; touch /run/ts ;; ip) [ -f /run/ts ] && echo 100.64.0.9 ;; *) exit 1 ;; esac
Q
docker cp -q "$ROOT/tests/box/guide.py" $name:/root/guide.py
o=$(x timeout 150 python3 /root/guide.py); is "the guide works from login to the end" 0 $?
grep -q MISSING <<<"$o" && echo "$o"
is "claude is still running after it" "connected yy" "$(x runuser -l agent -c 'tmux -L oldtop-claude capture-pane -p -t claude' | head -1)"
is "and the guide stays away then" yes "$(yes_no x test -f /var/lib/oldtop/guide-done)"
is "ubuntu's news is off" yes "$(yes_no x test -f /home/sam/.hushlogin)"

# signed in with a token, as if it came from the stick. the pretend claude takes only one that ends in "good"
x bash -c 'cp -p /home/agent/.local/bin/claude /home/agent/claude.guide; cat > /home/agent/.local/bin/claude; rm -f /home/agent/in; install -d -m 700 /etc/oldtop/logins
cp /etc/oldtop/box.conf /root/conf2; sed -i "s/^AGENTS=.*/AGENTS=claude/" /etc/oldtop/box.conf' <<'Q'
#!/bin/bash
t=$(jq -r '.env.CLAUDE_CODE_OAUTH_TOKEN // empty' ~/.claude/settings.json 2>/dev/null)
case "$1 $2" in
  "auth status") [ -n "$t" ] || [ -f ~/in ] ;;
  "auth login") touch ~/in ;;
  "-p "*) case $t in *good) echo ok ;; *) echo "Not logged in · Please run /login"; exit 1 ;; esac ;;
  --name*) clear; echo "claude with a token"; exec -a "claude --name" sleep 9999 ;;
  remote-control*) clear; echo "remote control"; exec sleep 9999 ;;
esac
Q
token() { x bash -c "echo sk-ant-oat01-aaaaaaaaaaaaaaaaaaaa$1 > /etc/oldtop/logins/claude; chmod 600 /etc/oldtop/logins/claude; oldtop setup"; }
pane() { sleep 3; x runuser -l agent -c 'tmux -L oldtop-claude capture-pane -p -t claude' | head -1; }
is "agent can't read a waiting token" no "$(x bash -c 'echo x > /etc/oldtop/logins/claude'; yes_no x runuser -l agent -c 'cat /etc/oldtop/logins/claude')"
has "a refused token is reported" "did not accept the token" "$(token bad)"
is "and not kept" "no no" "$(yes_no x test -e /etc/oldtop/logins/claude) $(yes_no x grep -rq sk-ant /home/agent/.claude/settings.json)"
o=$(token good); has "the setup still finishes" "setup finished" "$o"
is "the token is never printed" 0 "$(grep -c sk-ant <<<"$o")"
is "claude is signed in" yes "$(yes_no x runuser -l agent -c '/opt/oldtop/scripts/box/agent.sh claude by-token')"
is "the copy from the stick is gone" no "$(yes_no x test -e /etc/oldtop/logins/claude)"
is "only the agent can read it" "agent 600" "$(x stat -c '%U %a' /home/agent/.claude/settings.json)"
x oldtop restart claude; is "claude runs without the phone app" "claude with a token" "$(pane)"
x oldtop login claude >/dev/null; is "a sign-in with a link replaces it" "remote control" "$(pane)"
has "a token can be pasted later" "that is not a claude token" "$(echo nope | x oldtop login claude --token)"
x bash -c 'mv /home/agent/claude.guide /home/agent/.local/bin/claude; mv /root/conf2 /etc/oldtop/box.conf; touch /home/agent/in'

x bash -c 'rm /usr/local/bin/tailscale /home/agent/in; mv /home/agent/claude.real /home/agent/.local/bin/claude; mv /root/conf /etc/oldtop/box.conf'

x pkill -9 -u agent tmux; sleep 20
is "agent comes back after a crash" active "$(x systemctl is-active oldtop-agent@claude)"

docker restart -t 20 $name >/dev/null; up; sleep 5
is "after a restart: claude" active "$(x systemctl is-active oldtop-agent@claude)"
is "after a restart: codex" active "$(x systemctl is-active oldtop-agent@codex)"
is "after a restart: ssh" sam "$(s sam@localhost whoami)"

else
a=$(x bash -c 'cat /etc/bash.bashrc /etc/sudoers.d/90-oldtop /etc/ssh/sshd_config.d/10-oldtop.conf; ufw status' | cksum)
is "setup can run again" yes "$(yes_no x oldtop setup)"
is "and changes nothing" "$a" "$(x bash -c 'cat /etc/bash.bashrc /etc/sudoers.d/90-oldtop /etc/ssh/sshd_config.d/10-oldtop.conf; ufw status' | cksum)"

has "at a terminal, setup shows progress" "your laptop is setting itself up" "$(x script -qec 'oldtop setup' /dev/null)"
is "and finishes" "finished|6|6|installing codex|" "$(x /opt/oldtop/scripts/box/screen.sh --line)"
is "the start screen file is valid" "" "$(x systemd-analyze verify getty@tty1.service | grep -i oldtop)"

# bring an installed box to newer scripts, from the person's computer. here that is a folder on the same machine
x usermod -aG sudo sam
x bash -c 'mkdir -p /root/pc/out/ssh && cp -r /opt/oldtop/scripts /root/pc/ && cp /root/key /root/pc/out/ssh/id_ed25519 && echo "# newer" >> /root/pc/scripts/doctor.sh
echo own > /opt/oldtop/scripts/box/agents/mine.sh; sed -i "/^if on_box/d" /root/pc/scripts/update.sh
. /root/pc/scripts/lib/common.sh; . /root/pc/scripts/lib/remote.sh; write_ssh_config localhost sam'
update() { x bash -c "echo '$1' | bash /root/pc/scripts/update.sh --password-stdin"; }
o=$(update wrong-password); is "an update needs the laptop's password" "0 0" "$(grep -c '^@updating' <<<"$o") $(x grep -c newer /opt/oldtop/scripts/doctor.sh)"
pid=$(x pgrep -u agent -f 'agent-loop.sh claude' | head -1)
o=$(update pw12345678); has "an update runs the setup again" "@updated" "$o"
is "it brings the new files, owned by root" "1 root:root 755" "$(x bash -c 'echo $(grep -c newer /opt/oldtop/scripts/doctor.sh) $(stat -c "%U:%G %a" /opt/oldtop/scripts/doctor.sh)')"
is "it keeps your own agent files" own "$(x cat /opt/oldtop/scripts/box/agents/mine.sh)"
is "agents keep running" "$pid" "$(x pgrep -u agent -f 'agent-loop.sh claude' | head -1)"
is "nothing is left in the home folder" 0 "$(x bash -c 'ls -d /home/sam/.oldtop-update.* 2>/dev/null | wc -l')"
x bash -c 'gpasswd -d sam sudo; rm /opt/oldtop/scripts/box/agents/mine.sh' >/dev/null

# an agent plants links to a system file and runs into the next setup
x bash -c 'echo root-only > /etc/victim; chmod 600 /etc/victim; mkdir /etc/victimdir'
x runuser -l agent -c 'cp .ssh/authorized_keys keep; rm .ssh/authorized_keys; ln -s /etc/victim .ssh/authorized_keys; mv work work.old; ln -s /etc/victimdir work'
x oldtop setup >/dev/null
is "setup does not follow the agent's links" "root:root 600 root-only root:root" "$(x bash -c 'echo $(stat -c "%U:%G %a" /etc/victim) $(cat /etc/victim) $(stat -c %U:%G /etc/victimdir)')"
x runuser -l agent -c 'rm .ssh/authorized_keys work; mv keep .ssh/authorized_keys; mv work.old work'

# set up without any ssh key, from the laptop itself
x bash -c 'mv /home/sam/.ssh/authorized_keys /root/keys; mv /etc/ssh/sshd_config.d/10-oldtop.conf /root/'
has "no key by accident is refused" "no ssh key for sam" "$(x oldtop setup)"
x bash -c 'echo SSH_KEY=none >> /etc/oldtop/box.conf'
x mv /home/agent/work /home/agent/work.old
is "no key on purpose is fine" yes "$(yes_no x oldtop setup)"
is "agents have their folder also without a key" "agent 700" "$(x stat -c "%U %a" /home/agent/work)"
x bash -c 'rmdir /home/agent/work && mv /home/agent/work.old /home/agent/work'
has "and passwords stay off" "passwordauthentication no" "$(x sshd -T)"
# tailscale's own ssh never shows up as a connection to port 22
x bash -c 'printf "#!/bin/sh\necho 100.64.0.9\n" > /usr/local/bin/tailscale; chmod +x /usr/local/bin/tailscale'
has "the screen can stay on" "stays on" "$(x oldtop screen on)"
has "also after a restart" "consoleblank=0" "$(x cat /etc/default/grub.d/91-oldtop-screen.cfg)"
has "and go black again" "goes black" "$(x oldtop screen off)"
is "without anything left" no "$(x sh -c '[ -e /etc/default/grub.d/91-oldtop-screen.cfg ] && echo yes || echo no')"
has "the agent's key counts too" "connect over tailscale first" "$(x oldtop lockdown)"
x mv /home/agent/.ssh/authorized_keys /root/agent-keys
has "without any key, lockdown can't lock anyone out" "ssh now only works through tailscale" "$(x oldtop lockdown)"
is "the home network is closed" 0 "$(x ufw status | grep -c oldtop-lan)"
x oldtop lockdown --undo >/dev/null
is "and open again after undo" 4 "$(x ufw status | grep -c 'oldtop-lan')"
x bash -c 'cp /root/keys /home/sam/.ssh/authorized_keys'
has "with a key it still wants proof" "connect over tailscale first" "$(x oldtop lockdown)"
x rm /usr/local/bin/tailscale; x mv /root/agent-keys /home/agent/.ssh/authorized_keys
x bash -c 'mv /root/keys /home/sam/.ssh/authorized_keys; sed -i /SSH_KEY/d /etc/oldtop/box.conf; rm /root/10-oldtop.conf'

has "add wifi" saved "$(printf 'cafe\npassword-2\nno\n' | x oldtop add-wifi)"
is "both networks saved" "home cafe" "$(x oldtop list-wifi | tr '\n' ' ' | sed 's/ $//')"
is "uninstall needs a person" yes "$(yes_no x test -d /opt/oldtop)"
x script -qec 'oldtop uninstall' /dev/null <<< uninstall >/dev/null
is "uninstall removes it" no "$(yes_no x test -d /opt/oldtop)"
is "and gives the login screen back" no "$(yes_no x test -e /etc/systemd/system/getty@tty1.service.d/oldtop.conf)"
is "uninstall stops the agents" no "$(yes_no x pgrep -u agent tmux)"
is "ssh still works after uninstall" sam "$(s sam@localhost whoami)"
fi
[ $failed -eq 0 ] || { echo "--- doctor"; cat "$T/doctor" 2>/dev/null; }
echo "part $part:"; finish
