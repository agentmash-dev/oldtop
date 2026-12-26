#!/usr/bin/env python3
"""plays the person in front of the laptop, for one vm. called by run.sh."""
import atexit, json, os, re, shutil, socket, subprocess, sys, threading, time
import pyte

scenario, work = sys.argv[1], sys.argv[2]
d = f"{work}/{scenario}"
shutil.rmtree(d, ignore_errors=True)
os.makedirs(d)
port = {"online": 22221, "offline": 22222, "nousb": 22223}[scenario]
fails = 0


def log(kind, text):
    print(f"{kind:5} {text}", flush=True)


def check(what, good, extra=""):
    global fails
    log("ok" if good else "FAIL", what if good else f"{what} {extra}")
    fails += not good


def used(path):
    return os.stat(path).st_blocks * 512


nousb = scenario == "nousb"
if nousb:
    subprocess.run(["cp", "--sparse=always", f"{work}/nousb.img", f"{d}/laptop.img"], check=True)
else:
    subprocess.run(["qemu-img", "create", "-q", "-f", "raw", f"{d}/laptop.img", "40G"], check=True)
before = os.stat(f"{d}/laptop.img").st_mtime_ns
subprocess.run(["qemu-img", "create", "-q", "-f", "raw", f"{d}/second.img", "12G"], check=True)
# SECURE_BOOT=yes: like a laptop with secure boot on. MEMORY: in MB
secure = os.environ.get("SECURE_BOOT") == "yes"
memory = os.environ.get("MEMORY") or ("8192" if nousb else "5120")
names = ("4M.ms", "4M.secboot") if secure else ("4M", "")


def firmware(kind, endings):
    paths = [f"/usr/share/OVMF/OVMF_{kind}{'_' + e if e else ''}.fd" for e in endings]
    return next(p for p in paths if os.path.exists(p))


shutil.copy(firmware("VARS", names[:1] if secure else names), f"{d}/vars.fd")
code = firmware("CODE", names[::-1] if secure else names)


class VM:
    def __init__(self, usb, net, stop_at_reboot=False):
        for s in ("serial", "qmp"):
            if os.path.exists(f"{d}/{s}"):
                os.unlink(f"{d}/{s}")
        cmd = ["qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-machine", "q35,smm=on" if secure else "q35", "-m", memory, "-smp", "2",
               "-display", "none", "-vga", "std",
               "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
               "-drive", f"if=pflash,format=raw,file={d}/vars.fd",
               "-drive", f"if=none,id=main,format=raw,file={d}/laptop.img,discard=unmap",
               "-device", "nvme,drive=main,serial=LAPTOP1,bootindex=2",
               "-drive", f"if=none,id=second,format=raw,file={d}/second.img",
               "-device", "ide-hd,drive=second,model=SECONDDISK,serial=SECOND1",
               "-serial", f"unix:{d}/serial,server=on,wait=off", "-qmp", f"unix:{d}/qmp,server=on,wait=off"]
        if secure:
            cmd += ["-global", "driver=cfi.pflash01,property=secure,value=on"]
        if usb:
            cmd += ["-device", "qemu-xhci", "-drive", f"if=none,id=stick,format=raw,snapshot=on,file={work}/usb.img",
                    "-device", "usb-storage,drive=stick,removable=on,bootindex=1,id=usbstick"]
        if stop_at_reboot:
            cmd += ["-no-reboot"]
        # always a network card: without one the vm's firmware reads the stick very slowly, or wrongly
        cmd += ["-netdev", f"user,id=net,hostfwd=tcp:127.0.0.1:{port}-:22", "-device", "e1000e,netdev=net,id=cable"]
        self.p = subprocess.Popen(cmd)
        # if this script crashes, the vm must not stay behind
        atexit.register(self.stop)
        for _ in range(50):
            if os.path.exists(f"{d}/serial") and os.path.exists(f"{d}/qmp"):
                break
            time.sleep(0.2)
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(f"{d}/serial")
        self.q = socket.socket(socket.AF_UNIX)
        self.q.connect(f"{d}/qmp")
        self.q.recv(4096)
        self.qmp("qmp_capabilities")
        self.screen = pyte.Screen(80, 24)
        self.stream = pyte.ByteStream(self.screen)
        self.data, self.fed = bytearray(), 0
        threading.Thread(target=self.read_serial, daemon=True).start()
        if not net:
            self.unplug()

    def read_serial(self):
        """for as long as the vm runs. if nobody reads the serial port, the machine waits for it and hardly starts"""
        with open(f"{d}/serial.log", "ab") as raw:
            while True:
                try:
                    data = self.s.recv(65536)
                except OSError:
                    return
                if not data:
                    return
                self.data += data
                raw.write(data)
                raw.flush()

    def unplug(self):
        """pull the cable as soon as linux starts, so the installer never sees a network"""
        end = time.time() + 300
        while b"Linux version" not in self.data:
            if time.time() > end or self.p.poll() is not None:
                log("FAIL", "linux did not start, so the cable could not be pulled")
                sys.exit(1)
            time.sleep(0.1)
        self.qmp("set_link", name="cable", up=False)

    def qmp(self, cmd, **args):
        self.q.sendall(json.dumps({"execute": cmd, "arguments": args}).encode())
        time.sleep(0.2)
        answer = self.q.recv(65536)
        if b'"error"' in answer:
            raise RuntimeError(f"{cmd}: {answer.decode()}")

    def pump(self, seconds=0.3):
        time.sleep(seconds)
        new = bytes(self.data[self.fed:])
        self.fed += len(new)
        self.stream.feed(new)

    def text(self):
        return "\n".join(self.screen.display)

    def wait(self, pattern, seconds, nudge=None):
        end, last = time.time() + seconds, time.time()
        while time.time() < end:
            self.pump()
            if re.search(pattern, self.text()):
                return True
            if nudge and time.time() - last > 15:
                self.key(nudge)
                last = time.time()
            if self.p.poll() is not None:
                break
        print(self.text(), flush=True)
        log("error", f"never saw: {pattern}")
        return False

    def key(self, k):
        self.s.sendall(k.encode())
        self.pump(0.5)

    def stop(self):
        if self.p.poll() is None:
            self.p.kill()
            self.p.wait()


def untouched():
    """nothing at all was written to either disk"""
    os.sync()
    return os.stat(f"{d}/laptop.img").st_mtime_ns == before and used(f"{d}/second.img") < 1 << 20


def ssh(cmd, user="sam", timeout=60):
    try:
        r = subprocess.run(["ssh", "-i", f"{work}/out/ssh/id_ed25519", "-p", str(port), "-o", "BatchMode=yes", "-o", "LogLevel=ERROR",
                            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=5",
                            f"{user}@127.0.0.1", cmd], capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout + r.stderr
    except subprocess.TimeoutExpired:
        return 255, "timeout"


def wait_ssh(cmd, want, seconds):
    end = time.time() + seconds
    out = ""
    while time.time() < end:
        out = ssh(cmd)[1]
        if want in out:
            return True
        time.sleep(5)
    print(out, flush=True)
    return False


def bail():
    vm.stop()
    log("FAIL", "stopped early")
    sys.exit(1)


log("step", "start without a stick" if nousb else "start from the usb stick")
online = scenario == "online"
vm = VM(usb=not nousb, net=scenario != "offline", stop_at_reboot=not online)
if not vm.wait(r"rich mode|Guided storage|storage configuration", 600):
    bail()
if "rich mode" in vm.text():
    vm.key("\r")
if not vm.wait(r"[Gg]uided storage", 600):
    bail()
vm.pump(3)
print(vm.text(), flush=True)
check("the first screen is the disk screen", True)
check("it shows the model and size", bool(re.search(r"QEMU NVMe|LAPTOP1|SECONDDISK", vm.text())) and "G" in vm.text(), vm.text())
check("nothing written yet", untouched())
if "SECONDDISK" in vm.text() and "NVMe" not in vm.text():
    log("error", "the small disk is the default")
# exactly the keys that the wizard and AGENTS.md tell people to press
lit = lambda name: re.search(rf"\[\s*{name}", vm.screen.display[vm.screen.cursor.y]) is not None
for _ in range(5):
    vm.key("\t")
check("5 times tab lights up done", lit("Done"), vm.text())
if not lit("Done"):
    bail()
vm.key("\r")
vm.pump(3)
if not vm.wait(r"(?i)summary", 60):
    bail()
print(vm.text(), flush=True)
check("done is already lit in the summary", lit("Done"), vm.text())
vm.key("\r")
if not vm.wait(r"(?i)destructive", 60):
    bail()
print(vm.text(), flush=True)
check("\"no\" is lit first", lit("No"), vm.text())
check("still nothing written before the last question", untouched())
vm.key("\x1b[B")
check("one down arrow lights up continue", lit("Continue"), vm.text())
if not lit("Continue"):
    bail()
vm.key("\r")
log("step", "installing")
# nobody presses anything from here on. it restarts by itself
if online:
    # and the stick is still in, although the firmware would start from it first
    good = wait_ssh("test -d /opt/oldtop && echo at-home", "at-home", 1800)
    if not good:
        print(vm.text(), flush=True)
    check("it installs, restarts and starts from its own disk, with the stick still in", good)
    # ubuntu ejects it, so it has no size any more, but it is still plugged in
    check("the stick is really still in", "QEMU USB" in ssh("cat /sys/bus/usb/devices/*/product")[1])
    print(ssh("efibootmgr")[1], flush=True)
    # the pattern must not match sudo's own log line
    out = ssh("echo vm-password | sudo -S grep -rhoE 'oldtop: (could no[t]|press).*' /var/log/installer 2>/dev/null")[1]
    check("the start order could be set", not out.strip(), out)
else:
    end = time.time() + 2700
    while vm.p.poll() is None and time.time() < end:
        vm.pump(1)
    if vm.p.poll() is None:
        print(vm.text(), flush=True)
    check("it installs and restarts by itself", vm.p.poll() is not None)
    vm.stop()
    log("step", "first start")
    vm = VM(usb=False, net=True)
    check("ssh with the key works", wait_ssh("test -d /opt/oldtop && echo at-home", "at-home", 300))
check("the other disk was not touched", used(f"{d}/second.img") < 1 << 20)
check("setup finishes by itself", wait_ssh("ls /var/lib/oldtop/setup-done 2>/dev/null", "/var/lib/oldtop/setup-done\n", 1500))
if ssh("test -f /var/lib/oldtop/setup-done")[0]:
    print(ssh("sudo oldtop doctor; systemctl status oldtop-setup --no-pager | tail -20")[1], flush=True)


def look(when):
    out = ssh("sudo oldtop doctor", timeout=120)[1]
    print(out, flush=True)
    bad = [x for x in out.splitlines() if x.startswith("FAIL")]
    only = [x for x in bad if not re.search(r"tailscale is not connected|is not signed in", x)]
    check(f"{when}: doctor only misses the sign-ins", bool(bad) and not only, "; ".join(only))
    for a in ("claude", "codex"):
        check(f"{when}: {a} service runs", "active" == ssh(f"systemctl is-active oldtop-agent@{a}")[1].strip())
    check(f"{when}: tmux from an unknown terminal", "good" in ssh("TERM=xterm-made-up; export TERM; . /etc/bash.bashrc; tmux new-session -d -s t && tmux kill-session -t t && echo good")[1])


look("first start")
out = ssh("df --output=size -BG / | tail -1 | tr -dc 0-9")[1]
size = int(out) if out.isdigit() else 0
check("uses the whole disk", size > 30, out)
# sudo logs this command, so the pattern must not match itself
out = ssh("echo vm-password | sudo -S sh -c 'grep -rlE vm-wifi-[s]ecret /var/log /var/lib/cloud 2>/dev/null; ls /etc/oldtop/wifi' 2>/dev/null")[1]
check("the wifi password is not in any log", out.strip() == "1.net", out)
check("the laptop password works for sudo", ssh("echo vm-password | sudo -S id -u 2>/dev/null")[1].strip() == "0")
state = ssh("od -An -tu1 -j4 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c")[1].strip()
check(f"secure boot is {'on' if secure else 'off'}", (state == "1") == secure, state)
check("agents have no sudo", ssh("sudo -n true", user="agent")[0] != 0)

if online:
    # the wizard asks for this once the progress bar shows up. qemu always starts from a stick that is plugged in
    log("step", "pull the stick")
    vm.qmp("device_del", id="usbstick")
    time.sleep(3)
log("step", "power cut")
boot = ssh("cat /proc/sys/kernel/random/boot_id")[1]
vm.qmp("system_reset")
time.sleep(10)
check("it comes back", wait_ssh("systemctl is-active oldtop-agent@claude", "active", 300))
check("it really restarted", ssh("cat /proc/sys/kernel/random/boot_id")[1] != boot)
time.sleep(20)
look("after the power cut")
vm.stop()
for f in ("laptop.img", "second.img"):
    os.unlink(f"{d}/{f}")
log("step", f"{fails} failed")
sys.exit(1 if fails else 0)
