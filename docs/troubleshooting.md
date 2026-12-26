# troubleshooting

start with `./scripts/doctor.sh`. it names the problem and the fix.

## installing

**it seems stuck at the start.** wifi support is loading. give it 5 minutes.

**it asks about the network, and "continue without network" is marked.** wait two minutes. the wifi shows up once its packages are loaded. if it doesn't, go on without. the install finishes offline and the box catches up later.

**it hangs at the package mirror.** this happens when the installer thinks it has a network but doesn't. restart from the stick. if it happens again, turn the router off for the install or go out of range.

**which disk is it?** go by size and model. the usb stick is the one that matches the size printed on it. if you aren't sure, stop and look up the laptop's disk in its old system.

**it says "reboot now" or "remove the installation medium".** normally the laptop does this by itself. if it waits there: press "reboot now", pull the stick, press enter.

**the installer starts again after the install.** some laptops always start from a stick first. pull it, turn the laptop off and on. nothing gets erased as long as you don't confirm the disk screen again.

**no disk in the list.** change the bios storage mode from raid or intel rst to ahci.

**broadcom wifi.** some older broadcom cards need a driver that isn't on the stick. use a cable or phone usb sharing for the setup, then ask your agent to install the driver.

## setting up

**the progress bar stands still.** each step takes as long as your internet needs. the clock next to it shows that it is alive. if something is wrong, it says so on the same screen and tries again every minute.

**i closed the guide.** `sudo oldtop next` opens it again.

## network

**the box has a new address.** the scripts and the wizard look for it again by themselves, in tailscale and on the home network.

**the box is gone.** look at its screen for an address. if there is one: `./scripts/connect.sh <address>`. if not, log in there and run `sudo oldtop add-wifi`.

**wifi drops.** the box checks every minute and tries harder over time: reconnect, restart the wifi service, restart the card. see what it did: `journalctl -u oldtop-wifi-watch`.

**a new router or a new flat.** save the new network before you move: `./scripts/add-wifi.sh`.

**tailscale stopped working.** the key may have run out. on the laptop: `sudo oldtop tailscale`. then turn off key expiry on the tailscale website.

**locked out after lockdown.** log in on the laptop itself and run `sudo oldtop lockdown --undo`.

## agents

**oldtop on the laptop is older than on your computer.** open the wizard, it offers an update. or run `./scripts/update.sh`.

**the phone can't see claude.** run doctor. usually the login ended (`sudo oldtop login claude`) or it waits for an answer (`sudo oldtop attach claude`).

**after a long outage.** claude's remote control stops after about 10 minutes without internet. oldtop starts it again. claude brings back old chats if that happens within about four hours.

**"missing or unsuitable terminal: xterm-ghostty".** fixed by oldtop on the box. if you see it on another machine: `TERM=xterm-256color ssh ...`

## the laptop

**it sleeps with the lid closed.** run doctor. some laptops do this in the bios, look for a lid or sleep setting there.

**it doesn't start after a power cut.** the battery covers short ones. for long ones, look for "power on ac" or "ac recovery" in the bios. many laptops don't have it.

**the laptop's screen goes black.** that is on purpose, to save the display. the laptop keeps running, and any key wakes the screen. to keep it on: `ssh -F out/ssh_config oldtop sudo oldtop screen on`. `off` turns that back.

**the battery charges past 80%.** run doctor. if it says the laptop doesn't let linux change that, look for a battery limit in the bios. a battery that was already above 80% may stay there until it is used.

**it gets hot.** leave the lid open a bit, clean the vents, stand it on its side.

**claude's page says "sign in failed" after you scanned the code.** a link may only work for a short time. sign in from the setup page on your computer instead, where you can paste the code. or press ctrl+c on the laptop and run `sudo oldtop login claude` for a new link.
