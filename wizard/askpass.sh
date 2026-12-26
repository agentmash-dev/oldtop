#!/usr/bin/env bash
# sudo calls this when the wizard needs this computer's password. the password goes straight to sudo.
text="oldtop needs this computer's password: $OLDTOP_ASK"
if [ "$(uname -s)" = Darwin ]; then
  # the text is passed as an argument, so nothing in it can run
  exec osascript -e 'on run a' -e 'text returned of (display dialog (item 1 of a) default answer "" with hidden answer with title "oldtop")' -e 'end run' "$text"
elif command -v zenity >/dev/null; then exec zenity --password --title "$text"
elif command -v kdialog >/dev/null; then exec kdialog --title oldtop --password "$text"
fi
printf '%s (nothing shows while you type): ' "$text" >/dev/tty
IFS= read -rs reply </dev/tty || exit 1
printf '\n' >/dev/tty
printf '%s\n' "$reply"
