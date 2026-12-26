"""runs the real wizard server against a pretend usb stick and a pretend laptop."""
import http.client, json, os, re, subprocess, sys, tempfile, time, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ANSWERS = {"BOX_NAME": "box", "BOX_USER": "sam", "WIFI_SSID": "home", "WIFI_HIDDEN": "no", "AGENTS": "claude codex",
           "TIMEZONE": "Europe/Berlin", "KEYBOARD": "us", "LAPTOP_MODEL": "hp"}
SECRETS = ["laptop-pw-1", "wifi-pw-1"]
TOKEN = "sk-ant-oat01-" + "aB3_" * 20


class Wizard(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake, self.out = Path(self.tmp.name, "fake"), Path(self.tmp.name, "out")
        (self.fake / "seed").mkdir(parents=True)
        self.env = {**os.environ, "PATH": f"{ROOT}/tests/wizard/bin:{os.environ['PATH']}", "FAKE": str(self.fake),
                    "ROOT": str(ROOT), "OLDTOP_OUT": str(self.out), "OLDTOP_WIZARD_NO_BROWSER": "1", "OLDTOP_WIZARD_POLL": "0.1"}
        self.open()

    def open(self):
        self.server = subprocess.Popen([sys.executable, ROOT / "wizard/server.py"], env=self.env, text=True,
                                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for line in self.server.stdout:
            m = re.search(r"127\.0\.0\.1:(\d+)/#(\S+)", line)
            if m:
                self.port, self.key = int(m[1]), m[2]
                return
        self.fail("the wizard did not start")

    def close(self):
        self.server.terminate()
        self.server.stdout.close()
        self.server.wait()

    def tearDown(self):
        self.close()
        self.tmp.cleanup()

    def ask(self, path, body=None, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        c.request("POST" if body is not None else "GET", "/" + path, None if body is None else json.dumps(body),
                  {"X-Oldtop": self.key, **(headers or {})})
        r = c.getresponse()
        data = r.read()
        c.close()
        return r.status, json.loads(data) if path else data.decode()

    def ok(self, path, body):
        code, data = self.ask(path, body)
        self.assertEqual(200, code, data)
        return data

    def until(self, what, seconds=20):
        end = time.time() + seconds
        while time.time() < end:
            s = self.ask("state")[1]
            if what(s):
                return s
            time.sleep(0.05)
        self.fail(json.dumps(s, indent=1))

    def start(self):
        self.ok("start", {"answers": ANSWERS, "laptop": SECRETS[0], "wifi": SECRETS[1]})
        self.until(lambda s: s["prep"]["status"] == "done")

    def test_pasted_token(self):
        q = {"answers": ANSWERS, "laptop": SECRETS[0], "wifi": SECRETS[1]}
        for bad in ("sk-ant-api03-" + "a" * 40, "hello", TOKEN + "$(id)"):
            code, data = self.ask("start", {**q, "tokens": {"claude": bad}})
            self.assertEqual((400, True), (code, "claude setup-token" in data["error"]), data)
        # copied from a terminal that broke it into two lines. codex is left out
        self.ok("start", {**q, "tokens": {"claude": f" {TOKEN[:40]}\n{TOKEN[40:]} ", "codex": "", "other": "x"}})
        self.until(lambda s: s["prep"]["status"] == "done")
        self.assertNotIn(TOKEN, json.dumps(self.ask("state")[1]))
        self.ok("flash", {"typed": "sdz", "line": self.stick()["line"]})
        self.until(lambda s: s["phase"] == "laptop")
        self.assertEqual([TOKEN + "\n"], [f.read_text() for f in (self.fake / "seed/private/logins").iterdir()])
        for f in self.out.rglob("*"):
            if f.is_file():
                self.assertNotIn(TOKEN.encode(), f.read_bytes(), f)
        (self.fake / "up").write_text("finished|6|6|installing codex|\n")
        s = self.until(lambda s: s["phase"] == "signin")
        self.assertEqual(["claude"], list(s["logins"]))
        self.assertEqual(("done", "token"), (s["logins"]["claude"]["status"], s["logins"]["claude"]["by"]))
        # signing in with a link instead, for the phone
        self.ok("login", {"agent": "claude"})
        self.until(lambda s: s["logins"]["claude"]["status"] == "waiting")
        self.ok("code", {"agent": "claude", "code": "good#code"})
        s = self.until(lambda s: s["logins"]["claude"]["status"] == "done")
        self.assertEqual("", s["logins"]["claude"]["by"])

    def stick(self):
        return next(d for d in self.ok("drives", {})["drives"] if d["id"] == "sdz")

    def test_from_start_to_end(self):
        self.start()
        self.ok("flash", {"typed": "sdz", "line": self.stick()["line"]})
        self.until(lambda s: s["phase"] == "laptop")
        self.assertEqual(4 << 20, (self.fake / "stick").stat().st_size)
        self.assertEqual("asked\n", (self.fake / "sudo").read_text())
        self.assertEqual("home\nwifi-pw-1\nno\n", (self.fake / "seed/private/wifi/1.net").read_text())
        self.assertEqual([], list(self.out.glob("usb-image.*")))
        # no password the person typed stays on this computer
        for f in self.out.rglob("*"):
            if f.is_file():
                for s in SECRETS:
                    self.assertNotIn(s.encode(), f.read_bytes(), f)
        self.assertFalse(self.ask("state")[1]["have_passwords"])

        # a forgotten password: type them again and make the stick again
        self.ok("back", {})
        self.assertEqual("answers", self.ask("state")[1]["phase"])
        self.start()
        self.ok("flash", {"typed": "sdz", "line": self.stick()["line"]})
        self.until(lambda s: s["phase"] == "laptop")

        (self.fake / "up").write_text("waiting|3|6|installing tools|no internet yet\n")
        s = self.until(lambda s: s["phase"] == "setup" and s["box"]["step"] == "installing tools")
        self.assertTrue(0 < s["box"]["percent"] < 100)
        self.assertIn("tries again", s["box"]["error"])
        self.assertEqual(400, self.ask("login", {"agent": "claude"})[0])
        (self.fake / "up").write_text("finished|6|6|installing codex|\n")
        self.until(lambda s: s["phase"] == "signin")
        self.assertEqual(400, self.ask("back", {})[0])

        claude = lambda s: s["logins"].get("claude", {})
        self.ok("login", {"agent": "claude"})
        s = self.until(lambda s: claude(s).get("status") == "waiting")
        self.assertEqual("https://claude.ai/oauth/x?a=1", claude(s)["url"])
        self.assertEqual(400, self.ask("code", {"agent": "claude", "code": "a b\nc"})[0])
        self.ok("code", {"agent": "claude", "code": "wrong"})
        self.assertIn("wasn't accepted", claude(self.until(lambda s: claude(s)["status"] == "failed"))["error"])
        self.assertEqual(400, self.ask("phone", {"agent": "claude"})[0])
        self.ok("login", {"agent": "claude"})
        self.until(lambda s: claude(s)["status"] == "waiting")
        self.ok("code", {"agent": "claude", "code": "good#code"})
        self.until(lambda s: claude(s)["status"] == "done")
        self.assertIn("oldtop restart claude", (self.fake / "restarted").read_text())
        # nothing is allowed before the person agrees to it
        self.assertFalse((self.fake / "yes").exists())
        for version in ("old", "new"):
            if version == "new":
                (self.fake / "yes").unlink()
                (self.fake / "new-claude").touch()
            self.ok("phone", {"agent": "claude"})
            self.until(lambda s: claude(s)["phone"] == "working" or (self.fake / "yes").exists())
            self.assertIn("claude.ai/code", claude(self.until(lambda s: claude(s)["phone"] == "on"))["link"])

        # agreed to before signing in: then it goes on by itself, up to the check
        (self.fake / "yes").unlink()
        self.ok("login", {"agent": "claude", "phone": True})
        self.until(lambda s: claude(s)["status"] == "waiting")
        self.ok("code", {"agent": "claude", "code": "good#code"})
        s = self.until(lambda s: claude(s).get("phone") == "on" and s["doctor"]["status"] == "done")
        self.assertTrue(s["doctor"]["ok"])

        self.ok("login", {"agent": "codex"})
        s = self.until(lambda s: s["logins"]["codex"]["code"])
        self.assertEqual("ABCD-12345", s["logins"]["codex"]["code"])
        self.ok("tailscale", {})
        t = self.until(lambda s: s["tailscale"]["status"] == "done")["tailscale"]
        self.assertEqual(("100.64.0.9", "https://login.tailscale.com/a/abc"), (t["address"], t["url"]))
        self.ok("doctor", {})
        self.assertTrue(self.until(lambda s: s["doctor"]["status"] == "done")["doctor"]["ok"])

        # the laptop still has other scripts than this folder
        self.assertEqual("needed", self.ask("state")[1]["update"]["status"])
        self.ok("update", {"password": "wrong-pw"})
        u = self.until(lambda s: s["update"]["error"])["update"]
        self.assertEqual(("needed", True), (u["status"], "did not take that password" in u["error"]))
        self.ok("update", {"password": SECRETS[0]})
        self.until(lambda s: s["update"]["status"] == "done")
        self.assertGreater((self.fake / "copied").stat().st_size, 10000)

        self.ok("try", {"what": "lid"})
        self.until(lambda s: s["lid"]["status"] == "done")
        self.ok("try", {"what": "restart"})
        self.until(lambda s: s["restart"]["status"] == "done")
        self.assertTrue((self.fake / "rebooted").exists())
        (self.fake / "no-lid").touch()
        self.ok("try", {"what": "lid"})
        self.assertIn("doesn't say", self.until(lambda s: s["lid"]["status"] == "failed")["lid"]["error"])

        self.assertEqual(400, self.ask("wipe", {"typed": "sda", "line": self.stick()["line"]})[0])
        self.ok("wipe", {"typed": "sdz", "line": self.stick()["line"]})
        self.until(lambda s: s["wipe"]["status"] == "done", 60)
        with open(self.fake / "stick", "rb") as f:
            self.assertEqual(b"\0" * (4 << 20), f.read(4 << 20))

        self.close()
        (self.fake / "in-tailscale").touch()
        self.open()
        s = self.until(lambda s: s["phase"] == "signin")
        # what is done already is not asked for again
        self.assertEqual(("on", "done", "idle"), (claude(s)["phone"], s["tailscale"]["status"], s["update"]["status"]))

    def test_only_one_wizard(self):
        second = subprocess.run([sys.executable, ROOT / "wizard/server.py"], env=self.env, capture_output=True, text=True, timeout=20)
        self.assertEqual(0, second.returncode)
        self.assertIn(f"127.0.0.1:{self.port}/#{self.key}", second.stdout)

    def test_only_the_stick_can_be_erased(self):
        self.start()
        stick, disk = self.stick(), self.ok("drives", {})["drives"][0]
        self.assertFalse(disk["ok"])
        self.assertEqual(400, self.ask("flash", {"typed": "", "line": stick["line"]})[0])
        self.assertEqual(400, self.ask("flash", {"typed": "sda", "line": stick["line"]})[0])
        for line in (disk["line"], stick["line"].replace("sdz", "sda")):
            self.ok("flash", {"typed": "sda", "line": line})
            s = self.until(lambda s: s["flash"]["status"] == "failed")
            self.assertIn("can't be used", s["flash"]["error"])
        (self.fake / "no-stick").touch()
        self.ok("flash", {"typed": "sdz", "line": stick["line"]})
        self.until(lambda s: s["flash"]["status"] == "failed")
        self.assertFalse((self.fake / "sudo").exists())
        self.assertFalse((self.fake / "stick").exists())

    def test_laptop_in_the_tailnet(self):
        self.start()
        self.ok("flash", {"typed": "sdz", "line": self.stick()["line"]})
        self.until(lambda s: s["phase"] == "laptop")
        # as "tailscale status" prints it
        line = lambda ip, name, system="linux", now="active; direct 1.2.3.4:41641, tx 1 rx 2": f"{ip:15} {name:20} sam@          {system:7} {now}\n"
        net = "".join
        others = [line("100.64.0.1", "boxer"), line("100.64.0.2", "box", now="offline, last seen 3d ago"), line("100.64.0.3", "box", "iOS")]
        (self.fake / "tailnet").write_text(net(others))
        (self.fake / "up").write_text("working|3|6|installing tools|\n")
        time.sleep(1)
        self.assertEqual("laptop", self.ask("state")[1]["phase"])
        (self.fake / "tailnet").write_text(net(others + [line("100.64.0.9", "box-1", now="-")]))
        s = self.until(lambda s: s["phase"] == "setup")
        self.assertEqual("100.64.0.9", s["box"]["address"])

    def test_other_websites_get_nothing(self):
        self.assertEqual(200, self.ask("")[0])
        for headers in ({"X-Oldtop": ""}, {"X-Oldtop": "wrong"}, {"Host": f"evil.example:{self.port}"}):
            self.assertEqual(403, self.ask("state", headers=headers)[0])
            self.assertEqual(403, self.ask("drives", {}, headers)[0])

    def test_bad_answers(self):
        for change, laptop, wifi in (({}, "short", "wifi-pw-1"), ({}, SECRETS[0], "short"), ({}, SECRETS[0], ""), ({"BOX_USER": "root"}, *SECRETS),
                                     ({"BOX_NAME": "a\nAGENTS=x"}, *SECRETS), ({"AGENTS": "nope"}, *SECRETS)):
            self.assertEqual(400, self.ask("start", {"answers": {**ANSWERS, **change}, "laptop": laptop, "wifi": wifi})[0])
        self.assertEqual("answers", self.ask("state")[1]["phase"])


unittest.main()
