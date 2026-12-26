# what was tested

| what | how | state |
|---|---|---|
| drive picker, with fake internal, removable-looking and system disks | `tests/run.sh` on macos and linux | passes |
| the setup wizard, from the first page to the sign-in | `tests/wizard.test.sh`, with a pretend usb stick and a pretend laptop | passes. the lid, restart and update buttons also worked on a real hp |
| setup, doctor, users, ssh, agent restarts, uninstall | `tests/box/run.sh`, a container with systemd | passes |
| the 80% battery limit, with pretend batteries | `tests/battery.test.sh` | passes |
| the progress bar, and the guide after login with a pretend tailscale and claude | `tests/screen.test.sh` and `tests/box/run.sh` | passes |
| the progress bar and the guide on the laptop's own screen, up to the sign-in links | by hand in a vm, from ubuntu's cloud image and not from the usb installer | works. nobody signed in |
| the keys the wizard tells you to press, and the restart after the install with the stick still in | `tests/vm/run.sh online` in a vm on github | works. the vm's firmware always starts from a stick that is plugged in, so pull it once the progress bar shows up |
| the full install from the usb image, with internet and without, then a power cut | `tests/vm/run.sh`, two vms. the one with internet also with secure boot on | passes |
| starting the installer from the laptop's own disk, no usb. an experiment, not offered yet | `tests/vm/run.sh nousb`, a vm with 7 GB and secure boot, and one with 6 GB, once each | passes |
| the windows side of that: checks, download, copy, partition, next start, and taking it back | `tests/windows` on windows server | passes. ubuntu's boot loader also starts in a vm from the entry windows makes. the whole way in one go was never tried |

## what a real laptop showed

- hp, 26 december 2026: a stick made on a mac hung at "connecting...", with "no space left on device". ubuntu had formatted the partition with the answers for its own logs. the stick now tells ubuntu to leave its partitions alone. a new stick installed fine on the same laptop. it set itself up, joined tailscale, claude was signed in from the wizard, and it answered from the phone. it stayed awake with the lid closed for 82 seconds, and after a restart claude connected again by itself. doctor: 0 failed

## not tested yet

- the lid closed for hours, and a power cut, on a real laptop
- the automatic restart after the install on a real laptop
- restarting from windows into the installer. see `docs/no-usb.md`
- worn batteries
- the 80% battery limit on a laptop that supports it
- signing in to codex, and signing in with a pasted token
