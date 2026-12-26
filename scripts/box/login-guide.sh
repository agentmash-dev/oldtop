# shellcheck shell=sh
# opens the oldtop guide after login, until everything is set up. ctrl+c leaves it.
case $- in *i*)
  if [ -t 0 ] && [ -t 1 ] && [ -z "${TMUX:-}" ] && [ ! -f /var/lib/oldtop/guide-done ] && [ -x /usr/local/bin/oldtop ] &&
     grep -qx "BOX_USER=$(id -un)" /etc/oldtop/box.conf 2>/dev/null; then sudo -n /usr/local/bin/oldtop next || true; fi ;;
esac
