"""All listeners are on IPv4 loopback. Only the test peer can reach the mock feed."""
import argparse
from contextlib import contextmanager, ExitStack
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shlex
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
UUID = "de305d54-75b4-431b-adb2-eb6b9e546014"
HOST = "127.0.0.1"


class Catalog(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/feed" or self.headers["Host"] not in ("opds.invalid", "opds.invalid:443"):
            return self.send_error(404)
        self.server.requests += 1
        body = f"<feed>{self.server.protocol}</feed>".encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/atom+xml")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def certificate(work):
    cert, key = work / "cert.pem", work / "key.pem"
    subprocess.run(["openssl", "req", "-newkey", "rsa:2048", "-nodes", "-x509",
                    "-sha256", "-days", "1", "-subj", "/CN=opds.invalid",
                    "-keyout", str(key), "-out", str(cert)], check=True, stderr=subprocess.PIPE)
    pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
    return cert, key, pin


@contextmanager
def peer(work, native, targets, cert, key):
    with socket.socket() as tcp, socket.socket(type=socket.SOCK_DGRAM) as udp:
        tcp.bind((HOST, 0))
        udp.bind((HOST, 0))
        vport, hport = tcp.getsockname()[1], udp.getsockname()[1]
    tls = {"certificates": [{"certificateFile": str(cert), "keyFile": str(key)}]}
    config = {
        "inbounds": [
            {"tag": "vless", "protocol": "vless", "listen": HOST, "port": vport,
             "settings": {"decryption": "none", "users": [{"id": UUID}]},
             "streamSettings": {"security": "tls", "network": "raw", "tlsSettings": tls}},
            {"tag": "hysteria", "protocol": "hysteria", "listen": HOST, "port": hport,
             "settings": {"version": 2, "users": [{"auth": "test@pass"}]},
             "streamSettings": {"network": "hysteria", "security": "tls",
                                "tlsSettings": dict(tls, alpn=["h3"]),
                                "hysteriaSettings": {"version": 2}}},
        ],
        # Different feed contents prove that the correct inbound carried each request.
        "routing": {"rules": [
            {"inboundTag": [name], "outboundTag": name + "-feed"} for name in targets
        ]},
        "outbounds": [{"tag": name + "-feed", "protocol": "freedom", "settings": {
            "redirect": f"{HOST}:{target}",
            "finalRules": [{"action": "allow", "network": "tcp", "ip": [HOST], "port": target},
                           {"action": "block"}],
        }} for name, target in targets.items()],
    }
    filename = work / "peer.json"
    filename.write_text(json.dumps(config))
    with subprocess.Popen([native, "run", "-c", filename], cwd=work) as server:
        try:
            for _ in range(100):
                if server.poll() is not None:
                    raise RuntimeError("local test peer failed")
                try:
                    with socket.create_connection((HOST, vport), timeout=0.1):
                        break
                except OSError:
                    time.sleep(0.05)
            else:
                raise TimeoutError("local test peer did not start")
            yield vport, hport
        finally:
            server.terminate()
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()


def run(work, native, arm):
    with ZipFile(ROOT / "dist/koreader-xray-kindle-armv7.zip") as archive:
        archive.extractall(work)
    exe = work / "koreader/plugins/xray.koplugin/bin/xray"
    if arm:
        # Use the exact ARM bytes shipped in the ZIP via the Linux user-mode emulator.
        arm_path = exe.rename(exe.with_suffix(".arm"))
        # zipfile.extractall does not preserve the executable bit.
        arm_path.chmod(0o755)
        emulator = shutil.which("qemu-arm")
        assert emulator, "install qemu-user"
        command = [emulator, str(arm_path)]
        version = subprocess.check_output([*command, "version"], text=True, timeout=15)
        assert "linux/arm)" in version, version
        print(version, flush=True)
        exe.write_text("#!/bin/sh\nexec " + shlex.join(command) + ' "$@" >>arm.log 2>&1\n')
        exe.chmod(0o755)
    else:
        shutil.copyfile(native, exe)
        exe.chmod(0o644)  # exercise the MTP / no-execute fallback
    cert, key, pin = certificate(work)
    with ExitStack() as stack:
        origins = {}
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(cert, key)
        for name in ("vless", "hysteria"):
            origin = stack.enter_context(ThreadingHTTPServer((HOST, 0), Catalog))
            origin.protocol, origin.requests = name, 0
            origin.socket = ctx.wrap_socket(origin.socket, server_side=True)
            threading.Thread(target=origin.serve_forever, daemon=True).start()
            stack.callback(origin.shutdown)
            origins[name] = origin
        targets = {name: origin.server_port for name, origin in origins.items()}
        with peer(work, native, targets, cert, key) as (vport, hport):
            path = work / "koreader/settings/xray/profiles.txt"
            path.write_text(
                f"vless://{UUID}@{HOST}:{vport}?security=tls&sni=opds.invalid&pcs={pin}\n"
                f"hy2://test%40pass@{HOST}:{hport}/?sni=opds.invalid&pinSHA256={pin}\n")
            env = dict(os.environ, LUA_PATH=f"{ROOT}/.cache/koreader/?.lua;;",
                       LUA_CPATH=f"{ROOT}/.cache/koreader/?.so;" + os.getenv("LUA_CPATH", ";;"))
            try:
                subprocess.run(["luajit", ROOT / "tests/integration.lua"], cwd=work, env=env,
                               timeout=75, check=True)
            except subprocess.SubprocessError:
                if arm and (work / "arm.log").exists():
                    print((work / "arm.log").read_text()[-2000:])
                raise
            for name, origin in origins.items():
                assert origin.requests == 2, f"unexpected request count for {name}"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path, help="host Xray executable for test peer")
    parser.add_argument("--arm", action="store_true", help="test client from ARMv7 release ZIP with QEMU")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        run(Path(work), args.native.resolve(), args.arm)
