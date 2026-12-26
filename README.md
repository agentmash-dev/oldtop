<a href="https://mashlabs.si"><img src="docs/cover.png" alt="oldtop: turn your old laptop into a mac mini. a product of mashlabs.si"></a>

# oldtop by [mash labs](https://mashlabs.si)

## turn your old laptop into a mac mini

for running agents 24/7. $0 in new hardware.

![the setup wizard, from the first question to the lid test](docs/demo.gif)

*the wizard, sped up and with a pretend laptop.*

oldtop is a product of [mashlabs.si](https://mashlabs.si). it turns an old laptop into a small linux box that is always on and runs claude code or codex. a setup wizard on your own computer does the work. on the laptop you only start it from a usb stick and confirm the disk.

## start

on your mac or linux computer:

```
git clone https://github.com/mashlabs-si/oldtop
cd oldtop
./setup
```

on a mac you can also double-click `setup.command` in the folder.

a page opens in your browser. pick your agents and wifi, plug in a usb stick, and follow it. it shows a progress bar for every long step, and you sign in to claude, codex and tailscale there too. no linux commands.

the page is served by your own computer, only to your own computer. passwords are kept in memory until the stick is written. logins go straight to the laptop.

### or let your agent do it

open claude code, codex or another coding agent and paste this:

```
clone the oldtop repo from https://github.com/mashlabs-si/oldtop, read AGENTS.md, and set up my old laptop with it. go one step at a time and tell me when you need me.
```

## what you need

- a laptop you can erase. 64-bit intel or amd, with uefi. most from 2013 or later
- 4 GB of memory or more
- a usb stick of 4 GB or more. it gets erased too
- a mac or linux computer to start from
- a paid claude or chatgpt plan for the agent
- a free tailscale account, so the address never changes

**back up the laptop first.** everything on it will be gone.

**don't use a laptop with a swollen or damaged battery.** it can catch fire. a bulging case, a lifted touchpad or a wobble on a flat table are signs.

## what happens

1. `./setup` opens a page. you pick your agents and wifi, and make up a password for the laptop
2. it downloads ubuntu, checks it and makes the usb stick. you type the name of the stick, so nothing else gets erased
3. you start the laptop from the stick and pick its disk. the page shows every key you press
4. ubuntu installs, the laptop restarts and sets itself up. you press nothing
5. the page finds the laptop. you sign in to claude or codex there, and it turns on your phone and checks everything
6. the page can also test the lid and a restart, update the laptop later and erase the stick

## what you get

- keeps running with the lid closed
- comes back by itself after a restart, a freeze, or an agent crash
- stops charging the battery at 80%, on laptops that let linux do that
- reconnects when the wifi drops. more than one network can be saved
- same address everywhere through tailscale. no open ports on your router
- ssh with keys only, firewall on, agents run as their own user without admin rights
- `sudo oldtop doctor` says what is wrong and how to fix it

## phone

| agent | how | state |
|---|---|---|
| claude code | claude app, code tab | needs a paid claude plan. you sign in again when the login ends |
| codex | chatgpt app with a pairing code | openai calls it experimental, and their phone guide lists only mac and windows hosts. not tested here yet |
| any | an ssh app on the phone, over tailscale | works without the vendor's app |

## honest limits

- it is not as fast as a new mac mini. it runs agents, which think in the cloud. it does not run local models
- no mac apps, no xcode
- it can't turn itself on after a long power cut unless your laptop's bios can do that. the battery covers short ones
- the 80% battery limit depends on the laptop. some only have it in the bios, some not at all. `sudo oldtop doctor` says what yours does
- the laptop's disk is not encrypted. if it were, someone would have to type a password after every restart
- agents can do anything their own user can do, and can use the internet. give them only the logins they need
- power is not free. a plug meter tells you what yours uses
- no windows computer to start from yet. no arm laptops, no old bios-only laptops

## works on

only laptops that someone really installed and used are listed as "works".

| laptop | state | notes |
|---|---|---|
| HP Pavilion Gaming 15-ec1xxx (Ryzen 5 4600H) | works | with claude code, from a stick made on a mac. it stays on with the lid closed, comes back after a restart, and answers from the phone. linux can't limit its battery |

yours isn't here? [add it](../../issues/new?template=laptop.yml), good or bad.

what was tested so far, and what was not: [docs/testing.md](docs/testing.md)

## more

- [AGENTS.md](AGENTS.md): the full playbook
- [docs/boot-keys.md](docs/boot-keys.md): boot menu keys by brand
- [docs/troubleshooting.md](docs/troubleshooting.md)
- [docs/security.md](docs/security.md): what is stored where
- [docs/add-an-agent.md](docs/add-an-agent.md)

mit license. parts come from [other projects](THIRD_PARTY.md). not affiliated with apple, anthropic, openai, canonical or tailscale.

## made by mash labs

oldtop is made by [mash labs](https://mashlabs.si): the next era of agentic infrastructure. we also make:

- [agentmash](https://mashlabs.si/agentmash), a coordination layer for coding agents
- [mash os](https://mashlabs.si/mash-os), the purely agentic os

<a href="https://mashlabs.si"><img src="wizard/mark.svg" width="44" alt="mash labs"></a>
