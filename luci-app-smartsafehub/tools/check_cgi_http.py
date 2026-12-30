#!/usr/bin/env python3
"""Exercise the CGI query contract through an actual uhttpd subprocess.

Only the fixture's socket addresses and kernel/service inputs are simulated;
query, method, Host, credentials and CGI response come through real HTTP.
Never install the fixture wrapper on a router.
"""
import http.client
import json
import os
from pathlib import Path
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time


def check(mode, cgi):
    executable = shutil.which("uhttpd")
    if not executable:
        if os.environ.get("SMARTSAFEHUB_REQUIRE_UHTTPD") == "1":
            raise RuntimeError("uhttpd is required for HTTP contract tests")
        return  # The ordinary local shell tests remain runnable without uhttpd.
    install = mode.startswith("install-")
    with tempfile.TemporaryDirectory(prefix="ssh-cgi-http-") as tmp:
        root = Path(tmp)
        wrapper = root / "cgi-bin" / "probe"
        wrapper.parent.mkdir()
        # uhttpd clears the environment. Inject only known fixture settings and
        # translate loopback socket addresses; never synthesize QUERY_STRING.
        env_names = ["PATH"]
        if install:
            env_names += ["LAN_JSON", "ROUTE", "SMARTSAFEHUB_INSTALL_ROM_FILE",
                          "SMARTSAFEHUB_INSTALL_BOARD_FILE", "SMARTSAFEHUB_INSTALL_MOUNTS",
                          "SMARTSAFEHUB_INSTALL_INIT_MOUNTS", "SMARTSAFEHUB_INSTALL_SYS",
                          "SMARTSAFEHUB_INSTALL_DEV", "SMARTSAFEHUB_INSTALL_FW_PRINTENV",
                          "SMARTSAFEHUB_INSTALL_ACTIVE_FILE"]
        else:
            env_names += ["KEY"]
        if mode == "install-q":
            env_names.append("PRODUCT_ID")
        exports = "\n".join(f"export {name}={shlex.quote(os.environ[name])}" for name in env_names)
        peer = "192.168.1.2" if install else "192.168.1.100"
        wrapper.write_text(
            '#!/bin/sh\n'
            '[ "$SERVER_ADDR" = 127.0.0.1 ] && [ "$REMOTE_ADDR" = 127.0.0.1 ] || exit 1\n'
            f'export SERVER_ADDR=192.168.1.1 REMOTE_ADDR={peer}\n{exports}\n'
            f'exec /bin/sh {shlex.quote(str(cgi.resolve()))}\n'
        )
        wrapper.chmod(0o755)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        with (root / "server.log").open("w+") as log:
            process = subprocess.Popen(
                [executable, "-f", "-h", str(root), "-p", f"127.0.0.1:{port}",
                 "-x", "/cgi-bin", "-c", "/dev/null"],
                stdout=log, stderr=log,
            )
            try:
                for _ in range(100):
                    if process.poll() is not None:
                        raise RuntimeError("uhttpd exited before serving the fixture")
                    try:
                        with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                            break
                    except OSError:
                        time.sleep(0.05)
                else:
                    raise RuntimeError("uhttpd did not start")

                def request(query, status, expected, *, method="GET", headers=None):
                    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                    try:
                        connection.request(method, "/cgi-bin/probe" + query,
                                           headers={"Host": "192.168.1.1", **(headers or {})})
                        response = connection.getresponse()
                        raw = response.read()
                        assert response.status == status, (query, response.status, raw)
                        body = json.loads(raw)
                        assert all(body.get(k) == v for k, v in expected.items()), (query, body)
                        if status != 200:
                            assert "publicKey" not in body
                        assert "no-store" in response.getheader("Cache-Control", "")
                    finally:
                        connection.close()

                if install:
                    persistent = mode in ("install-persistent", "install-q")
                    if mode == "install-q":
                        request("?schema=6", 200, {
                            "schema": 6, "device_code": os.environ["DEVICE_CODE"],
                            "build_id": "20261222T064558Z-252b729f6060", "storage": "persistent",
                            "overlay_metadata": "matches",
                            "allocation": {"overlay_lebs": 265, "available_lebs": 502, "overlay_total_kib": 28440},
                        })
                        request("?schema=6", 403, {"error": "forbidden"}, headers={"Host": "example.com"})
                    request("?schema=5", 200, {"schema": 5, "storage": "persistent" if persistent else "factory_pending",
                                                "bootloader_mac": "b0:38:6c:02:35:48", "lan_mac": "b0:38:6c:02:35:4b"})
                    request("?schema=5", 403, {"error": "forbidden"}, headers={"Host": "example.com"})
                    request("?schema=4", 200, {"schema": 4, "storage": "persistent" if persistent else "factory_pending"})
                    request("?schema=3", 200, {"schema": 3, "storage": "persistent" if persistent else "volatile"})
                    for query in ("", "?schema=2"):
                        request(query, 200 if persistent else 503, {"schema": 2} if persistent else {"error": "unavailable"})
                    for query in ("?schema=99", "?schema=%34", "?schema=4&schema=4", "?schema=4&x=1"):
                        request(query, 400, {"error": "schema"})
                    request("?x=1", 400, {"error": "query"})
                    request("", 200 if persistent else 503, {"schema": 2} if persistent else {"error": "unavailable"},
                            headers={"X-SmartSafeHub-Install-Schema": "4"})
                    request("?schema=4", 403, {"error": "forbidden"}, headers={"Host": "example.com"})
                else:
                    request("?schema=1", 200, {"schema": 1, "model": "iptime-ax3000sm", "publicKey": os.environ["KEY"]})
                    for query in ("", "?schema=2", "?schema=%31", "?schema=1&schema=1", "?schema=1&x=1"):
                        request(query, 403, {"error": "forbidden"})
                    request("", 403, {"error": "forbidden"}, headers={"X-SmartSafeHub-Recovery": "1"})
                    for headers in ({"Host": "example.com"}, {"Cookie": "session=secret"}, {"Authorization": "Bearer secret"}):
                        request("?schema=1", 403, {"error": "forbidden"}, headers=headers)
                    request("?schema=1", 403, {"error": "forbidden"}, method="POST")
            except Exception:
                log.seek(0)
                print(log.read(), file=sys.stderr)
                raise
            finally:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


if __name__ == "__main__":
    check(sys.argv[1], Path(sys.argv[2]))
