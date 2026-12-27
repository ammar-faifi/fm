"""on_tty.py KEYS CMD...: run CMD on a terminal, press KEYS one by one, print its output.
In KEYS, '~' waits 2.5 s (longer than fm's refresh). Exits with CMD's status."""
import fcntl, os, pty, re, select, signal, struct, sys, termios, time

keys = re.findall(r"\x1b\[.|.", sys.argv[1], re.S)
rows = int(os.environ.get("TTY_ROWS", 24))  # 0: unknown, as on a serial console
pid, fd = pty.fork()
if pid == 0:
    signal.signal(signal.SIGINT, signal.SIG_DFL)  # ignored in background jobs
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, 100 if rows else 0, 0, 0))
out = b""

def pump(quiet, limit):
    """Read until nothing arrives for `quiet` seconds (after some output)."""
    global out
    end, got = time.time() + limit, False
    while time.time() < end:
        if select.select([fd], [], [], quiet)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                return
            if not data:
                return
            out += data
            got = True
        elif got:
            return

pump(0.4, 5)
for key in keys:
    if key == "~":
        pump(9, 2.5)
        continue
    os.write(fd, key.encode())
    pump(0.4, 1.2)
pump(0.3, 1)
for _ in range(20):
    done, status = os.waitpid(pid, os.WNOHANG)
    if done:
        break
    time.sleep(0.1)
else:
    os.kill(pid, 9)
    status = 99 << 8
sys.stdout.write(out.decode("utf8", "replace"))
sys.exit(os.waitstatus_to_exitcode(status) % 256)
