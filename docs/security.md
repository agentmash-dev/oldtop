# security

## what is stored where

| what | where | who can read it |
|---|---|---|
| wifi password | usb stick, plain text | anyone holding the stick |
| wifi password | the box, `/etc/oldtop/wifi` and `/etc/netplan` | root |
| laptop password | the box, and the stick, as a sha-512 hash | root, and anyone holding the stick |
| ssh key for the box | your computer, `out/ssh` | you. it has no passphrase, so your agent can use it |
| a token you pasted, optional | usb stick, plain text, until you erase the stick | anyone holding the stick |
| the same token on the box | `/etc/oldtop/logins` until the first start used it, then with the agent logins | root, then the agent user |
| agent logins | the box, `/home/agent` | the agent user and root |

`out/` is in `.gitignore`. nothing in it is ever committed. setup removes the wifi password from ubuntu's own install logs.

erase the stick when you are done: `./scripts/wipe-usb.sh`. flash memory can keep hidden copies. if you lose the stick, change the wifi password. if a token was on it, revoke the token too.

## the setup wizard

`./setup` serves a page on 127.0.0.1 only. every request needs a random key that is in the link it opens, so other websites and other computers can't use it. passwords and tokens stay in memory until the stick is written. a claude sign-in code goes through ssh to the laptop and is not saved here. `out/wizard.json` remembers the step you were on, without secrets.

phone access for claude is a switch next to "sign in". oldtop answers claude's questions about it with yes only if it is on.

`./setup` first gets the newest version with `git pull`, if this folder came from git and you changed nothing in it. `OLDTOP_NO_UPDATE=1 ./setup` skips that.

if tailscale runs on this computer, the scripts ask it for a linux machine with your laptop's name. they only talk to it if it knows the key made for your laptop.

## who can get in

- ssh takes keys only. root can't log in
- the firewall blocks everything but ssh. first from the home network, and after `lockdown` only through tailscale
- nothing is opened on the router. the phone apps go through anthropic or openai
- the person's login needs a password for sudo, except for `sudo oldtop`. uninstall and updates always ask

## what agents can do

agents run as the user `agent`. it has no sudo and can't read your files. it can use the internet, reach devices in your home network, and use every login you give it. claude asks before risky actions unless you turn that off.

## what stops an agent from flashing a drive

`flash.sh` and `./setup` refuse when they see that an agent started them, want the drive id typed, and ask for your computer's password. an agent that hides itself on purpose and has admin rights without a password could still get past that. internal and system disks are refused no matter who asks.

## what is not protected

the disk is not encrypted, so the box can restart alone. someone who takes the laptop can read it. sign the box out of claude, chatgpt and tailscale if it gets stolen.
