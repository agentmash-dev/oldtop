# shellcheck shell=bash disable=SC2034
# checks the answers in out/oldtop.conf and exports them as shell variables

load_config() {
  [ -f "$OLDTOP_CONF" ] || die "no $OLDTOP_CONF yet. copy oldtop.conf.example there and fill it in."
  BOX_NAME=$(conf_get "$OLDTOP_CONF" BOX_NAME oldtop)
  BOX_USER=$(conf_get "$OLDTOP_CONF" BOX_USER)
  WIFI_SSID=$(conf_get "$OLDTOP_CONF" WIFI_SSID)
  WIFI_HIDDEN=$(conf_get "$OLDTOP_CONF" WIFI_HIDDEN no)
  AGENTS=$(conf_get "$OLDTOP_CONF" AGENTS claude)
  TIMEZONE=$(conf_get "$OLDTOP_CONF" TIMEZONE Etc/UTC)
  KEYBOARD=$(conf_get "$OLDTOP_CONF" KEYBOARD us)
  SSH_KEY=${OLDTOP_SSH_KEY:-$OLDTOP_OUT/ssh/id_ed25519}

  [[ $BOX_NAME =~ ^[a-z0-9]([a-z0-9-]{0,30}[a-z0-9])?$ ]] || die "BOX_NAME: use a-z, 0-9 and -, up to 32 characters"
  [[ $BOX_USER =~ ^[a-z_][a-z0-9_-]{0,30}$ ]] || die "BOX_USER: use a-z, 0-9, - and _, starting with a letter"
  case $BOX_USER in root|agent|admin|daemon|bin|sys|ubuntu|installer|nobody|sshd|sudo|adm|users)
    die "BOX_USER: \"$BOX_USER\" is already used by the system. pick another name" ;; esac
  [[ $TIMEZONE =~ ^[A-Za-z0-9_+/-]+$ ]] || die "TIMEZONE: use a name like Europe/Berlin"
  [[ $KEYBOARD =~ ^[a-z]{2,8}$ ]] || die "KEYBOARD: use a layout code like us or de"
  case $WIFI_HIDDEN in yes|no) ;; *) die "WIFI_HIDDEN: yes or no" ;; esac
  # quotes would become part of the name, and the box would look for a network that isn't there
  case $WIFI_SSID in \"*\"|\'*\') die "WIFI_SSID: write the name without quotes around it" ;; esac
  if [ -n "$WIFI_SSID" ]; then wifi_check "$WIFI_SSID" "" || die "check WIFI_SSID"; fi
  local a
  [ -n "$AGENTS" ] || die "AGENTS: name at least one"
  for a in $AGENTS; do
    [[ $a =~ ^[a-z][a-z0-9]*$ ]] && [ -f "$OLDTOP_ROOT/scripts/box/agents/$a.sh" ] \
      || die "AGENTS: no agent called \"$a\". see scripts/box/agents"
  done
}
