# without a usb stick (experiment)

each part of this passed on its own, see `docs/testing.md`. nobody has done it from start to end on a real laptop yet. only try it on a laptop with nothing on it that you need. have a usb stick ready in case windows doesn't come back.

it needs windows 10 or 11, a 64-bit intel or amd processor, uefi, 8 GB of memory and 9 GB of free space.

on the laptop, open powershell as administrator in this folder.

1. look first. this changes nothing:

```
powershell -ExecutionPolicy Bypass -File windows\check.ps1
```

2. if it finds no problem:

```
powershell -ExecutionPolicy Bypass -File windows\setup.ps1
```

it asks for a name, passwords and your wifi. then it downloads ubuntu, makes a 4 GB partition next to windows and sets the next start to it, once. your files stay.

3. restart. ubuntu's installer stops at the disk screen. pick the laptop's own disk. "continue" after the summary erases it, with windows and everything on it. before that you can switch the laptop off, and windows should start again.

changed your mind before that? in windows:

```
powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Undo
```

until you undo it or install, the small partition holds your wifi password in plain text.

after the install the laptop shows a progress bar while it sets itself up. it needs internet. then log in on the laptop with the name and password you made up. a guide opens and helps with tailscale and signing in, one question at a time. `sudo oldtop next` opens it again.

`scripts/connect.sh` and `scripts/doctor.sh` don't work with this route, they need the key that `scripts/prepare.sh` makes.
