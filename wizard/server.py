"""the setup wizard. a small web page served by this computer, for this computer only.
standard library only, python 3.9 or newer, because that is what macs come with.

passwords are kept in memory until the stick is written, then dropped. sign-in codes go straight
to the laptop over ssh. nothing here talks to anyone but ubuntu's download server and the laptop.
"""
import fcntl, getpass, hashlib, hmac, http.server, json, os, pty, re, secrets, select, signal, subprocess, sys, threading, time
import urllib.request, webbrowser
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SCRIPTS = ROOT / "scripts"
OUT = Path(os.environ.get("OLDTOP_OUT") or ROOT / "out")
CONF = Path(os.environ.get("OLDTOP_CONF") or OUT / "oldtop.conf")
SSH_CONFIG = OUT / "ssh_config"
SAVED = OUT / "wizard.json"
OPEN = OUT / "wizard.open"  # the link of the wizard that is open now. locked while it runs
POLL = float(os.environ.get("OLDTOP_WIZARD_POLL", "5"))
KEYS = ["BOX_NAME", "BOX_USER", "WIFI_SSID", "WIFI_HIDDEN", "AGENTS", "TIMEZONE", "KEYBOARD", "LAPTOP_MODEL"]
ESCAPES = re.compile(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b\[[0-?]*[ -/]*[@-~]|\x1b[@-Z\\-_]|\r")

lock = threading.RLock()
secret = {}  # laptop and wifi password and pasted tokens, only until the stick is written
logins = {}  # agent -> Login
state = {
    "phase": "answers",  # answers, stick, laptop, setup, signin
    "answers": {},
    "prep": {"status": "idle", "label": "", "percent": None, "error": ""},
    "flash": {"status": "idle", "label": "", "percent": None, "error": ""},
    "wipe": {"status": "idle", "label": "", "percent": None, "error": ""},
    "box": {"found": False, "address": "", "step": "", "percent": 0, "error": ""},
    "tailscale": {"status": "idle", "url": "", "address": "", "error": "", "only": False},
    "doctor": {"status": "idle", "text": "", "ok": False},
    "update": {"status": "idle", "label": "", "percent": None, "error": ""},  # needed: the laptop has other scripts
    "lid": {"status": "idle", "label": "", "error": ""},
    "restart": {"status": "idle", "label": "", "error": ""},
}


def clean(text):
    return ESCAPES.sub("", text)


def update(part, **values):
    with lock:
        state[part].update(values)


def save():
    """what is needed to continue after the wizard was closed. no secrets."""
    OUT.mkdir(mode=0o700, parents=True, exist_ok=True)
    SAVED.write_text(json.dumps({"phase": state["phase"], "answers": state["answers"]}))


def set_phase(name):
    with lock:
        state["phase"] = name
        save()


def in_background(work, *args):
    threading.Thread(target=work, args=args, daemon=True).start()


# ---- this computer

def quiet(*command, timeout=10):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=timeout).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def wifi_names():
    """networks this computer knows, the one in use first if we can tell."""
    names = []
    if sys.platform == "darwin":
        m = re.search(r"Wi-Fi\nDevice: (\S+)", quiet("networksetup", "-listallhardwareports"))
        if m:
            now = re.search(r"^\s+SSID : (.+)$", quiet("ipconfig", "getsummary", m[1]), re.M)
            names = [now[1]] if now and "redacted" not in now[1] else []
            names += [n.strip() for n in quiet("networksetup", "-listpreferredwirelessnetworks", m[1]).splitlines()[1:]]
    else:
        seen = [l.split(":", 1) for l in quiet("nmcli", "-t", "-e", "no", "-f", "ACTIVE,SSID", "dev", "wifi").splitlines()]
        seen = [s for s in seen if len(s) == 2]
        names = [s[1] for s in sorted(seen, key=lambda s: s[0] != "yes")]
    return list(dict.fromkeys(n for n in names if n))[:40]


def timezone():
    m = re.search(r"zoneinfo(?:\.default)?/(.+)$", os.path.realpath("/etc/localtime"))
    return m[1] if m else "Etc/UTC"


def boot_keys():
    rows = (ROOT / "docs/boot-keys.md").read_text().split("\n| ")[2:]
    return [[c.strip(" |") for c in r.split("\n")[0].split(" | ")[:2]] for r in rows]


def defaults():
    user = re.sub(r"[^a-z0-9_-]", "", getpass.getuser().lower()).lstrip("-0123456789")[:30]
    if user in ("", "root", "agent", "admin", "user", "ubuntu"):
        user = "me"
    known = {}
    if CONF.exists():
        known = dict(l.split("=", 1) for l in CONF.read_text().splitlines() if re.match(r"[A-Z_]+=", l))
    base = {"BOX_NAME": "oldtop", "BOX_USER": user, "WIFI_SSID": "", "WIFI_HIDDEN": "no", "AGENTS": "claude",
            "TIMEZONE": timezone(), "KEYBOARD": "us", "LAPTOP_MODEL": ""}
    base.update({k: v for k, v in known.items() if k in KEYS and v})
    return base


# ---- before the laptop: tools, ubuntu, the stick

def run_step(part, command, stdin="", on_line=None):
    """runs a script and shows its progress. returns the last lines if it failed."""
    p = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         text=True, errors="replace", cwd=ROOT)
    try:
        p.stdin.write(stdin)
        p.stdin.close()
    except BrokenPipeError:
        pass
    tail = []
    for line in p.stdout:
        line = clean(line).strip()
        if line.startswith("@percent "):
            update(part, percent=int(line.split()[1]))
        elif line.startswith("@label "):
            update(part, label=line[7:], percent=None)
        elif line:
            tail = (tail + [line])[-6:]
            if on_line:
                on_line(line)
    if p.wait() == 0:
        return None
    errors = [l[7:] for l in tail if l.startswith("error: ")]
    return "\n".join(errors or tail) or "it stopped without saying why"


def release(key):
    return re.search(rf'^{key}="?([^"\n]+)', (SCRIPTS / "lib/release.sh").read_text(), re.M)[1]


def watch_download(stop):
    iso = release("UBUNTU_ISO")
    size = 0
    for site in (f"https://releases.ubuntu.com/{release('UBUNTU_SERIES')}/{iso}",):
        try:
            with urllib.request.urlopen(urllib.request.Request(site, method="HEAD"), timeout=10) as r:
                size = int(r.headers.get("Content-Length") or 0)
        except (OSError, ValueError):
            pass
    part = OUT / (iso + ".part")
    while not stop.wait(1):
        if size and part.exists() and state["prep"]["label"].startswith("downloading"):
            update("prep", percent=min(100, part.stat().st_size * 100 // size))


def prepare():
    update("prep", status="running", label="getting the tools", percent=None, error="")
    error = run_step("prep", [str(HERE / "step.sh"), "tools"])
    if not error:
        def line(text):
            if text.startswith("downloading"):
                update("prep", label="downloading ubuntu, about 3 GB")
            m = re.match(r"checking the download: (\d+)%", text)
            if m:
                update("prep", label="checking the download", percent=int(m[1]))
        stop = threading.Event()
        in_background(watch_download, stop)
        update("prep", label="getting ubuntu")
        error = run_step("prep", ["bash", str(SCRIPTS / "prepare.sh")], on_line=line)
        stop.set()
    update("prep", status="failed" if error else "done", error=error or "", percent=None)


def drives():
    p = subprocess.run([str(HERE / "step.sh"), "drives"], capture_output=True, text=True)
    if p.returncode:
        raise ValueError(p.stderr.strip() or "could not look at the drives")
    found = []
    for row in p.stdout.splitlines():
        verdict, _, line = row.partition("\t")
        f = line.split("|")
        size = f"{int(f[1]) / 1e9:.1f} GB" if f[1].isdigit() else "?"
        found.append({"id": f[0], "size": size, "model": f[8], "ok": verdict == "ok",
                      "why": verdict[4:], "line": line})
    return found


def flash(line):
    update("flash", status="running", label="starting", percent=None, error="")
    error = run_step("flash", [str(HERE / "step.sh"), "flash"],
                     f"{secret.get('laptop', '')}\n{secret.get('wifi', '')}\n{line}\n{secret.get('tokens', '')}")
    update("flash", status="failed" if error else "done", error=error or "", percent=None)
    if not error:
        with lock:
            secret.clear()
        set_phase("laptop")
        in_background(follow_box)


def wipe(line):
    update("wipe", status="running", label="starting", percent=None, error="")
    error = run_step("wipe", [str(HERE / "step.sh"), "wipe"], line + "\n")
    update("wipe", status="failed" if error else "done", error=error or "")


# ---- the laptop

def ssh(host, command, timeout=30, find=True):
    """runs something on the laptop. if there is no connection, it looks once if the laptop has a new address."""
    r = subprocess.run(["ssh", "-F", str(SSH_CONFIG), "-o", "BatchMode=yes", host, command],
                       capture_output=True, text=True, errors="replace", timeout=timeout)
    if r.returncode == 255 and find and connect():
        return ssh(host, command, timeout, find=False)
    return r


def connect(address=""):
    command = ["bash", str(SCRIPTS / "connect.sh")] + ([address] if address else [])
    p = subprocess.run(command, capture_output=True, text=True, env={**os.environ, "OLDTOP_WAIT": "0", "OLDTOP_WATCH": "0"})
    if p.returncode == 0:
        # without an address it looks in the person's tailscale and then for <name>.local
        update("box", found=True, address=re.search(r"HostName (\S+)", SSH_CONFIG.read_text())[1], error="")
        return True
    update("box", error=p.stderr.strip().splitlines()[-1][7:] if "not the machine" in p.stderr else "")
    return False


following = threading.Lock()


def follow_box():
    """waits for the laptop to answer, then follows its setup until it is finished."""
    if not following.acquire(blocking=False):
        return
    try:
        while state["phase"] in ("laptop", "setup"):
            if not state["box"]["found"] and not connect():
                time.sleep(POLL)
                continue
            try:
                r = ssh("oldtop", "/opt/oldtop/scripts/box/screen.sh --line")
            except subprocess.TimeoutExpired:
                r = None
            m = r and re.fullmatch(r"(\w+)\|(\d+)\|(\d+)\|(.*?)\|(.*)", r.stdout.strip())
            if not m:
                # it may have a new address
                if r is None or r.returncode == 255:
                    update("box", found=False)
                time.sleep(POLL)
                continue
            if state["phase"] == "laptop":
                set_phase("setup")
            if m[1] == "finished":
                update("box", step="finished", percent=100, error="")
                # looks in tailscale first. that address stays the same when the wifi gives out new ones
                connect()
                look_around()
                set_phase("signin")
                break
            error = f"{m[5]}. the laptop tries again by itself." if m[5] else ""
            update("box", step=m[4], percent=(int(m[2]) - 1) * 100 // max(1, int(m[3])), error=error)
            time.sleep(POLL)
    finally:
        following.release()


def look_around():
    """what is already done on this laptop, so the page does not ask for it again."""
    signed_in_already()
    try:
        found = ssh("oldtop", "tailscale ip -4; test -f /var/lib/oldtop/tailscale-only && echo only").stdout.split()
        if found and re.fullmatch(r"[0-9.]+", found[0]):
            update("tailscale", status="done", address=found[0], only="only" in found)
        there = ssh("oldtop", "cd /opt/oldtop/scripts && find . -type f -exec sha256sum {} +").stdout
        there = {name: digest for digest, _, name in (l.partition("  ") for l in there.splitlines())}
        here = {"./" + p.relative_to(SCRIPTS).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in SCRIPTS.rglob("*") if p.is_file() and not p.name.startswith(".")}
        if there and any(there.get(name) != digest for name, digest in here.items()):
            update("update", status="needed")
    except subprocess.TimeoutExpired:
        pass
    login = logins.get("claude")
    if login and login.by == "earlier":
        login.look_at_phone()


def signed_in_already():
    """a token from the stick, or a sign-in from an earlier try."""
    for a in state["answers"].get("AGENTS", "").split():
        try:
            agent = f"/opt/oldtop/scripts/box/agent.sh {a}"
            r = ssh("oldtop-agent", f"{agent} signed-in >/dev/null 2>&1 || exit 1; {agent} by-token && echo token; exit 0")
        except subprocess.TimeoutExpired:
            continue
        if r.returncode == 0 and a not in logins:
            logins[a] = Login(a, by="token" if "token" in r.stdout else "earlier")


class Login:
    """one sign-in, running on the laptop. we only show its link and hand over the code."""

    def __init__(self, agent, by="", allow=False):
        self.agent, self.url, self.code, self.error = agent, "", "", ""
        self.status, self.phone, self.link, self.pairing = "starting", "off", "", ""
        self.fd = self.pid = None
        self.by = by
        self.allow = allow  # the person already agreed to phone access
        if by:
            self.status = "done"
        else:
            in_background(self.run)

    def view(self):
        return {k: getattr(self, k) for k in ("status", "url", "code", "error", "phone", "link", "pairing", "by")}

    def run(self):
        # a very wide terminal, so the link stays on one line
        command = f"stty cols 1000; TERM=dumb exec /opt/oldtop/scripts/box/agent.sh {self.agent} login"
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.execvp("ssh", ["ssh", "-tt", "-F", str(SSH_CONFIG), "oldtop-agent", command])
        text = ""
        while True:
            try:
                data = os.read(self.fd, 4096)
            except OSError:
                break
            if not data:
                break
            text = (text + data.decode(errors="replace"))[-20000:]
            self.read(clean(text))
        code = os.waitstatus_to_exitcode(os.waitpid(self.pid, 0)[1])
        self.pid = None
        os.close(self.fd)
        if self.status == "stopped":
            return
        if code:
            lines = [l for l in clean(text).splitlines() if l.strip() and "http" not in l]
            self.status, self.error = "failed", lines[-1].strip() if lines else "the sign-in stopped"
            return
        try:
            r = ssh("oldtop", f"sudo -n oldtop restart {self.agent}")
            self.status, self.error = ("done", "") if r.returncode == 0 else ("failed", r.stderr.strip())
            if self.status == "done":
                in_background(self.turn_on_phone if self.allow else doctor)
        except subprocess.TimeoutExpired:
            self.status, self.error = "failed", "signed in, but the laptop stopped answering"

    def read(self, text):
        m = re.search(r"https://\S+(?=\s)", text)
        if m and not self.url:
            self.url, self.status = m[0], "waiting"
        if self.agent == "codex":
            m = re.search(r"^\s*([A-Z0-9]{4}-[A-Z0-9]{4,6})\s*$", text, re.M)
            self.code = m[1] if m else ""

    def answer(self, code):
        if self.status != "waiting" or not re.fullmatch(r"[\x21-\x7e]{4,2000}", code):
            raise ValueError("that does not look like the code. copy all of it and try again.")
        self.status = "checking"
        os.write(self.fd, code.encode() + b"\r")

    def stop(self):
        if self.pid:
            self.status = "stopped"
            os.kill(self.pid, signal.SIGTERM)

    def turn_on_phone(self):
        """the person allowed it on the page, so answer claude's two first questions with yes.
        older claude versions ask for y or n. newer ones show a list, with "no" picked first."""
        keys = lambda k: ssh("oldtop-agent", f"tmux -L oldtop-{self.agent} send-keys -t {self.agent} {k}")
        self.phone, self.error = "working", ""
        for _ in range(40):
            try:
                text = ssh("oldtop-agent", f"tmux -L oldtop-{self.agent} capture-pane -pJ -t {self.agent}").stdout
                last = ([l for l in text.splitlines() if l.strip()] or [""])[-1]
                if re.search(r"^Trust .*\[y/N\]|Enable Remote Control\? \(y/n\)", last.strip()) and not re.search(r"\by$", last.strip()):
                    keys("y Enter")
                elif "Trust this folder?" in text and "enter to confirm" in last.lower():
                    # enter only once the yes is really the picked one
                    keys("Enter" if re.search(r"^\s*[>❯]\s*(\d\.\s*)?Yes, I trust", text, re.M) else "Down")
                if self.look_at_phone(text):
                    in_background(doctor)
                    return
            except subprocess.TimeoutExpired:
                pass
            time.sleep(min(3, POLL))
        self.phone, self.error = "failed", "claude did not turn it on in time. try once more."

    def look_at_phone(self, text=None):
        """claude shows a link once the phone can reach it."""
        try:
            text = text or ssh("oldtop-agent", f"tmux -L oldtop-{self.agent} capture-pane -pJ -t {self.agent}").stdout
        except subprocess.TimeoutExpired:
            return False
        m = re.search(r"https://claude\.ai/code\S*", text)
        if m:
            self.phone, self.link = "on", m[0]
        return bool(m)

    def pair(self):
        self.phone = "working"
        try:
            r = ssh("oldtop", f"sudo -n oldtop pair {self.agent}", timeout=60)
            self.pairing = clean(r.stdout + r.stderr).strip()[-2000:]
            self.phone = "failed" if r.returncode else "on"
        except subprocess.TimeoutExpired:
            self.phone, self.pairing = "failed", "no answer"


def tailscale(skip):
    update("tailscale", status="running", url="", error="")
    # no terminal here, so it prints the link without a picture of it
    p = subprocess.Popen(["ssh", "-T", "-F", str(SSH_CONFIG), "-o", "BatchMode=yes", "oldtop",
                          "sudo -n oldtop tailscale" + (" --skip" if skip else "")],
                         stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    last = ""
    for line in p.stdout:
        line = clean(line).strip()
        last = line or last
        link = re.search(r"https://login\.tailscale\.com/a/\S+", line)
        address = re.search(r"connected\. address: ([0-9.]+)", line)
        if link:
            update("tailscale", url=link[0])
        if address:
            update("tailscale", address=address[1])
    if p.wait():
        update("tailscale", status="failed", error=last)
    else:
        update("tailscale", status="skipped" if skip else "done")
        if not skip:
            connect()


def doctor():
    update("doctor", status="running")
    try:
        r = ssh("oldtop", "sudo -n oldtop doctor", timeout=180)
        update("doctor", status="done", text=clean(r.stdout + r.stderr).strip(), ok=r.returncode == 0)
    except subprocess.TimeoutExpired:
        update("doctor", status="done", text="the laptop did not answer", ok=False)


def update_box(password):
    def line(text):
        if text.startswith("== "):
            update("update", label=text[3:])
        if text == "@updating":
            started.append(1)
    started = []
    update("update", status="running", label="copying oldtop to the laptop", error="")
    error = run_step("update", ["bash", str(SCRIPTS / "update.sh"), "--password-stdin"], password + "\n", line)
    if error and not started and "could not reach" not in error:
        error = "the laptop did not take that password. it is the one you made up for the laptop."
    update("update", status="needed" if error else "done", error=error or "")
    if not error:
        in_background(doctor)


def answers_now(command):
    """one short question to the laptop, without looking for a new address. None if it does not answer."""
    try:
        r = ssh("oldtop", command, timeout=15, find=False)
        return None if r.returncode == 255 else r.stdout.strip()
    except subprocess.TimeoutExpired:
        return None


def test_lid():
    """the person closes the lid, and the laptop has to keep answering for a minute."""
    look = "cat /proc/acpi/button/lid/*/state"
    if "state" not in (answers_now(look) or ""):
        return "this laptop doesn't say if its lid is closed. close it, wait two minutes and send claude a message from your phone."
    update("lid", label="now close the laptop's lid")
    for _ in range(60):
        if "closed" in (answers_now(look) or "closed"):
            break
        time.sleep(POLL)
    else:
        return "the lid was not closed. press the button again when you are next to the laptop."
    update("lid", label="the lid is closed. checking for a minute that the laptop stays awake")
    silent = 0
    for _ in range(12):
        time.sleep(POLL)
        silent = 0 if answers_now(look) is not None else silent + 1
    if silent > 1:
        return "the laptop stopped answering with its lid closed. look for a lid or sleep setting in its bios."


def test_restart():
    """like after a power cut: it has to come back and start claude without anyone touching it."""
    boot = "cat /proc/sys/kernel/random/boot_id"
    before = answers_now(boot)
    if not before:
        return "the laptop doesn't answer right now"
    update("restart", label="the laptop is restarting. don't touch it")
    answers_now("sudo -n oldtop reboot")
    for _ in range(72):
        time.sleep(POLL)
        now = answers_now(boot)
        if now and now != before:
            break
        if now is None:
            connect()
    else:
        return "the laptop did not come back after 6 minutes. look at its screen."
    login = logins.get("claude")
    if login and login.phone == "on":
        update("restart", label="it is back. waiting for claude")
        for _ in range(36):
            if login.look_at_phone():
                break
            time.sleep(POLL)
        else:
            return "the laptop came back, but claude did not. run the check below."
    doctor()


def try_out(name, test):
    update(name, status="running", label="asking the laptop", error="")
    error = test()
    update(name, status="failed" if error else "done", error=error or "")


# ---- what the page can ask for

def do_start(q):
    answers = {k: str(q["answers"].get(k, "")).strip() for k in KEYS}
    laptop, wifi = str(q.get("laptop", "")), str(q.get("wifi", ""))
    for v in [*answers.values(), laptop, wifi]:
        if re.search(r"[\x00-\x1f\x7f]", v):
            raise ValueError("line breaks and control characters are not supported")
    if len(laptop) < 8:
        raise ValueError("the laptop password needs 8 or more characters")
    if answers["WIFI_SSID"] and not wifi and not q.get("open"):
        raise ValueError("the wifi password is empty. type it, or switch on \"this network has no password\".")
    if answers["WIFI_SSID"] and wifi and not 8 <= len(wifi.encode()) <= 63:
        raise ValueError("a wifi password has 8 to 63 characters")
    OUT.mkdir(mode=0o700, parents=True, exist_ok=True)
    CONF.write_text("".join(f"{k}={v}\n" for k, v in answers.items()))
    # terminals often break a long token into lines when it is copied
    tokens = {a: re.sub(r"\s", "", str(t)) for a, t in q.get("tokens", {}).items() if a in answers["AGENTS"].split()}
    tokens = "".join(f"{a} {t}\n" for a, t in tokens.items() if t)
    p = subprocess.run([str(HERE / "step.sh"), "check"], capture_output=True, text=True, input=tokens)
    if p.returncode:
        raise ValueError(p.stderr.strip().replace("error: ", "").splitlines()[0])
    with lock:
        secret.update(laptop=laptop, wifi=wifi if answers["WIFI_SSID"] else "", tokens=tokens)
        state["answers"] = answers
        set_phase("stick")
    do_prepare({})


def do_prepare(q):
    with lock:
        if state["prep"]["status"] == "running":
            return
        update("prep", status="running")
    in_background(prepare)


def typed_drive(q):
    # the person types the id. it has to be the drive they were looking at
    line = str(q["line"])
    if str(q.get("typed", "")).strip() != line.split("|")[0]:
        raise ValueError("that is not the name of the drive you picked. nothing was changed.")
    return line


def do_wipe(q):
    line = typed_drive(q)
    with lock:
        if "running" in (state["wipe"]["status"], state["flash"]["status"]):
            raise ValueError("already working on a stick")
        update("wipe", status="running")
    in_background(wipe, line)


def do_flash(q):
    with lock:
        if state["flash"]["status"] == "running" or state["prep"]["status"] != "done":
            raise ValueError("not ready yet")
        if not secret:
            raise ValueError("the passwords are gone because the wizard was closed. go back and type them again.")
        line = typed_drive(q)
        update("flash", status="running")
    in_background(flash, line)


def do_back(q):
    if state["flash"]["status"] == "running":
        raise ValueError("wait until the stick is written")
    if state["phase"] not in ("stick", "laptop"):
        raise ValueError("the laptop is already set up")
    update("flash", status="idle", error="")
    update("box", found=False, address="", error="")
    set_phase("answers")


def do_find(q):
    address = q.get("address", "").strip()
    if not re.fullmatch(r"[A-Za-z0-9.:_][A-Za-z0-9.:_-]*", address):
        raise ValueError("that does not look like an address")
    if not connect(address):
        raise ValueError(state["box"]["error"] or "no answer at that address yet")
    in_background(follow_box)


def agent_of(q):
    if q.get("agent") not in state["answers"].get("AGENTS", "").split():
        raise ValueError("no such agent")
    return q["agent"]


def login_of(q):
    if agent_of(q) not in logins:
        raise ValueError("start the sign-in first")
    return logins[q["agent"]]


def do_login(q):
    a = agent_of(q)
    if state["phase"] != "signin":
        raise ValueError("the laptop is not ready yet")
    if a in logins:
        logins[a].stop()
    logins[a] = Login(a, allow=bool(q.get("phone")) and a == "claude")


def do_phone(q):
    login = login_of(q)
    if login.status != "done":
        raise ValueError("sign in first")
    in_background(login.turn_on_phone if login.agent == "claude" else login.pair)


def do_update(q):
    password = str(q.get("password", ""))
    if not password or re.search(r"[\x00-\x1f\x7f]", password):
        raise ValueError("type the laptop's password")
    with lock:
        if state["update"]["status"] != "needed":
            raise ValueError("there is nothing to update")
        update("update", status="running")
    in_background(update_box, password)


def do_try(q):
    tests = {"lid": test_lid, "restart": test_restart}
    name = q.get("what")
    with lock:
        if state["phase"] != "signin" or name not in tests:
            raise ValueError("the laptop is not ready yet")
        if "running" in (state["lid"]["status"], state["restart"]["status"], state["update"]["status"]):
            raise ValueError("wait until the other one is finished")
        update(name, status="running")
    in_background(try_out, name, tests[name])


def lockdown():
    try:
        r = ssh("oldtop", "sudo -n oldtop lockdown")
        update("tailscale", only=r.returncode == 0, error="" if r.returncode == 0 else clean(r.stdout + r.stderr).strip().replace("error: ", ""))
        doctor()
    except subprocess.TimeoutExpired:
        update("tailscale", error="the laptop did not answer")


ACTIONS = {
    "update": do_update, "try": do_try, "lockdown": lambda q: in_background(lockdown),
    "start": do_start, "prepare": do_prepare, "flash": do_flash, "wipe": do_wipe, "back": do_back, "find": do_find,
    "drives": lambda q: {"drives": drives()},
    "login": do_login, "code": lambda q: login_of(q).answer(q.get("code", "").strip()), "phone": do_phone,
    "tailscale": lambda q: in_background(tailscale, bool(q.get("skip"))),
    "doctor": lambda q: in_background(doctor),
}


def view():
    with lock:
        return {**state, "logins": {a: l.view() for a, l in logins.items()}, "have_passwords": bool(secret)}


# the only files the page may load, besides itself
LOOK = {"/geist.woff2": "font/woff2", "/newsreader.woff2": "font/woff2", "/mark.svg": "image/svg+xml",
        **{f"/art/{step}.webp": "image/webp" for step in ("choose", "stick", "laptop", "setup", "signin")}}


class Handler(http.server.BaseHTTPRequestHandler):
    key = ""

    def log_message(self, *args):
        pass

    def reply(self, code, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        for name, value in (
            ("Content-Type", kind), ("Content-Length", str(len(data))), ("Cache-Control", "no-store"),
            ("X-Content-Type-Options", "nosniff"), ("Referrer-Policy", "no-referrer"),
            ("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
                                        "connect-src 'self'; font-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"),
        ):
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def allowed(self):
        # another website could send requests here, but it can't know the key, and it can't fake the host
        host = self.headers.get("Host", "")
        return (host == f"127.0.0.1:{self.server.server_port}"
                and hmac.compare_digest(self.headers.get("X-Oldtop", "").encode(), self.key.encode()))

    def do_GET(self):
        if self.path == "/":
            return self.reply(200, (HERE / "page.html").read_bytes(), "text/html; charset=utf-8")
        if self.path in LOOK:
            return self.reply(200, (HERE / self.path[1:]).read_bytes(), LOOK[self.path])
        if not self.allowed():
            return self.reply(403, {"error": "open the wizard with the link from your terminal"})
        if self.path == "/state":
            return self.reply(200, view())
        if self.path == "/start":
            return self.reply(200, {"defaults": defaults(), "wifi": wifi_names(), "keys": boot_keys(), "mac": sys.platform == "darwin"})
        self.reply(404, {"error": "not found"})

    def do_POST(self):
        if not self.allowed():
            return self.reply(403, {"error": "open the wizard with the link from your terminal"})
        action = ACTIONS.get(self.path[1:])
        if not action:
            return self.reply(404, {"error": "not found"})
        try:
            q = json.loads(self.rfile.read(min(int(self.headers.get("Content-Length") or 0), 100000)) or b"{}")
            self.reply(200, action(q) or {})
        except ValueError as e:
            self.reply(400, {"error": str(e)})
        except Exception as e:  # keep the wizard alive, and say what happened
            self.reply(500, {"error": f"something went wrong: {type(e).__name__}"})


def resume():
    """after the wizard was closed: go on where it stopped, if the stick was already made."""
    try:
        old = json.loads(SAVED.read_text())
    except (OSError, ValueError):
        return
    if old.get("phase") in ("laptop", "setup", "signin"):
        state["answers"] = old["answers"]
        state["phase"] = "laptop"
        if SSH_CONFIG.exists():
            update("box", found=True)
        in_background(follow_box)


def only_one():
    """two wizards at once would both change the same stick and laptop. opens the first one again instead."""
    OUT.mkdir(mode=0o700, parents=True, exist_ok=True)
    f = open(OPEN, "a+")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        for _ in range(20):
            url = OPEN.read_text().strip()
            if url:
                break
            time.sleep(0.1)
        print(f"the setup wizard is already open. it is this page:\n\n  {url}\n", flush=True)
        if not os.environ.get("OLDTOP_WIZARD_NO_BROWSER"):
            webbrowser.open(url)
        sys.exit(0)
    f.truncate(0)
    return f


def main():
    os.umask(0o077)
    mine = only_one()
    if sys.argv[1:] == ["--is-open"]:  # setup asks this first. nothing is open
        sys.exit(1)
    resume()
    Handler.key = secrets.token_urlsafe(24)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("OLDTOP_WIZARD_PORT", "0"))), Handler)
    server.daemon_threads = True
    url = f"http://127.0.0.1:{server.server_port}/#{Handler.key}"
    mine.write(url)
    mine.flush()
    print(f"the setup wizard is open in your browser. if not, open this link:\n\n  {url}\n\n"
          "keep this window open until you are done. ctrl+c closes the wizard.", flush=True)
    if not os.environ.get("OLDTOP_WIZARD_NO_BROWSER"):
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nclosed. ./setup goes on where you stopped.")


if __name__ == "__main__":
    main()
