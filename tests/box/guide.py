"""plays a person who logs in and follows the guide. runs inside the test box, as root."""
import fcntl, os, pty, re, select, struct, sys, termios, time

pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "linux"
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 160, 0, 0))
    os.execvp("runuser", ["runuser", "-l", "sam"])
seen = ""


def wait(pattern, seconds=60):
    """returns once the text shows up after what was already read"""
    global seen
    end = time.time() + seconds
    while time.time() < end:
        m = re.search(pattern, seen)
        if m:
            seen = seen[m.end():]
            print("ok", pattern, flush=True)
            return
        if select.select([fd], [], [], 0.3)[0]:
            try:
                seen += os.read(fd, 65536).decode(errors="replace")
            except OSError:
                break
    print("MISSING", pattern, "\n", seen[-3000:])
    sys.exit(1)


def key(k):
    time.sleep(0.3)
    os.write(fd, k.encode())


wait("step 1 of 2: tailscale"); key("\r")
wait("login.tailscale.com/fake")
wait("step 2 of 2: sign in to claude"); key("\r")
wait("claude.ai/fake")
wait("\r\n\r\nscan this with your phone")
wait("has a question for you"); key("\r")
wait("enter to confirm"); key("y\r")
wait(r"Enable\? \(y/n\)"); key("y\r")
wait("all done. your box is ready.")
wait("open the claude app, tap code, pick")
wait(r"sam@.*\$ "); key("echo the-shell-$((40+2))\r")
wait("the-shell-42")
