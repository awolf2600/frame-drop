"""Stands in for a Steam Frame that has never been paired, reachable only from this Mac.

It answers like the pairing service in Valve's Developer Mode, and runs a real SSH server that only
accepts keys approved through it. Usage: fake-headset.py <empty folder> [deny|bad-key|busy|slow]
Prints "<ssh port> <pairing port>" when ready, and stops when its input closes.
"""
import getpass, http.server, json, os, socket, subprocess, sys, threading, time

folder, mode = sys.argv[1], (sys.argv[2:] or [""])[0]
path = lambda name: os.path.join(folder, name)
PHRASE = "900b919520e4cf601998a71eec318fec"
requests, sshd = 0, None


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


ssh_port = free_port()
subprocess.run(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", path("host_key")], check=True)
open(path("authorized_keys"), "w").close()
with open(path("sshd_config"), "w") as f:
    f.write(f"""Port {ssh_port}
ListenAddress 127.0.0.1
HostKey "{path('host_key')}"
AuthorizedKeysFile "{path('authorized_keys')}"
StrictModes no
UsePAM no
PasswordAuthentication no
KbdInteractiveAuthentication no
PidFile none
""")


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def reply(self, status, text):
        self.send_response(status)
        self.end_headers()
        self.wfile.write(text.encode())

    def do_GET(self):
        self.reply(200, json.dumps({"login": getpass.getuser(), "settings": "{}"}, indent=2)) \
            if self.path == "/properties.json" else self.reply(404, "")

    def do_POST(self):
        global requests, sshd
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        requests += 1
        if requests == 1:  # "Pair new host" isn't open yet
            return self.reply(403, json.dumps({"error": "please put the Steam client in pairing mode"}))
        parts = body.split(" ")
        if self.path != "/register" or len(parts) != 4 or parts[0] != "ssh-rsa" or parts[3] != PHRASE + "\n":
            return self.reply(403, json.dumps({"error": "malformed request: " + body}))
        if mode == "busy" and requests <= 3:  # a prompt from an earlier request is still open
            return self.reply(403, json.dumps({"error": "devkit approve-ssh-key: only one pairing prompt at a time"}))
        time.sleep(2)  # the prompt is showing
        if mode == "slow":
            return self.reply(403, json.dumps({"error": "timeout - Steam did not respond to the pairing request"}))
        if mode == "deny":
            return self.reply(403, json.dumps({"error": "denied by user"}))
        if mode != "bad-key":
            with open(path("authorized_keys"), "a") as f:
                f.write(" ".join(parts[:3]) + "\n")
        self.reply(200, "Registered")
        time.sleep(1)  # SSH comes on a moment later
        sshd = subprocess.Popen(["/usr/sbin/sshd", "-D", "-e", "-f", path("sshd_config")],
                                stdout=subprocess.DEVNULL, stderr=open(path("sshd.log"), "w"))


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
print(ssh_port, server.server_port, flush=True)
sys.stdin.read()
if sshd:
    sshd.terminate()
    sshd.wait()
