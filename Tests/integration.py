"""Loopback fixtures only. No external proxy, certificate or Docker daemon needed."""
import base64
import concurrent.futures
import contextlib
import os
import socket
import socketserver
import ssl
import tempfile
import subprocess
import threading
from pathlib import Path

LOOPBACK = "127.0.0.1"
BASIC = base64.b64encode(b"test:fixture")
HITS = []


class Upstream(socketserver.StreamRequestHandler):
    def handle(self):
        self.request.settimeout(5)
        start = self.rfile.readline()
        if not start:
            return
        headers = {}
        while True:
            line = self.rfile.readline()
            if line in (b"\r\n", b""):
                break
            key, value = line.split(b":", 1)
            headers[key.lower()] = value.strip()
        label = self.server.label
        HITS.append((label, start, headers))
        if label == b"A":
            assert headers.get(b"proxy-authorization") == b"Basic " + BASIC
        else:
            assert b"proxy-authorization" not in headers
        if b"/denied" in start:
            self.wfile.write(b"HTTP/1.1 407 Authentication Required\r\nProxy-Authenticate: Basic\r\n\r\n")
        elif start.startswith(b"CONNECT "):
            if b":9443 " in start and self.server.tls:
                self.wfile.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                with self.server.tls.wrap_socket(self.request, server_side=True) as secure:
                    assert secure.recv(1024).startswith(b"GET /over-tls ")
                    secure.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nSecure")
                return
            if b":444 " in start:
                self.wfile.write(b"HTTP/1.1 403 Denied\r\n\r\n")
                return
            self.wfile.write(b"HTTP/1.1 200 OK\r\n\r\n" + label)
            while data := self.request.recv(16384):
                self.request.sendall(data)
        else:
            body = b"RoutePin-" + label + self.rfile.read(int(headers.get(b"content-length", 0)))
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: " +
                             str(len(body)).encode() + b"\r\n\r\n" + body)


def read_all(sock):
    data = bytearray()
    while chunk := sock.recv(65536):
        data.extend(chunk)
    return bytes(data)


def send(port, header, body=b""):
    with socket.create_connection((LOOPBACK, port), timeout=6) as sock:
        sock.sendall(header[:8])
        sock.sendall(header[8:] + b"\r\n\r\n" + body)
        return read_all(sock)


@contextlib.contextmanager
def fixtures(tls=None):
    with contextlib.ExitStack() as stack:
        ports = []
        for label in [b"A", b"B"]:
            server = stack.enter_context(socketserver.ThreadingTCPServer((LOOPBACK, 0), Upstream))
            server.label = label
            server.tls = tls
            ports.append(server.server_address[1])
            threading.Thread(target=server.serve_forever, daemon=True).start()
            stack.callback(server.shutdown)
        with socket.socket() as temp:
            temp.bind((LOOPBACK, 0))
            port = temp.getsockname()[1]
        with subprocess.Popen([".build/Fixture", str(port), *map(str, ports)], stdout=subprocess.PIPE) as proc:
            try:
                status = proc.stdout.readline()
                assert status == b"ready\n", status
                yield port
            finally:
                proc.terminate()
                output, _ = proc.communicate(timeout=5)
                assert all(token not in output for token in (BASIC, b"fixture", b"private-query", b"dummy"))


def test(port):
    pac = send(port, f"GET /routepin.pac HTTP/1.1\r\nHost: 127.0.0.1:{port}".encode())
    assert b"FindProxyForURL" in pac and BASIC not in pac and b"fixture" not in pac
    assert b"400 Proxy" in send(port, b"GET /routepin.pac HTTP/1.1\r\nHost: other.example")
    a = b"GET http://192.0.2.33/private-query HTTP/1.1\r\nHost: 192.0.2.33"
    b = b"GET http://192.0.2.42:88/ HTTP/1.1\r\nHost: 192.0.2.42:88"
    assert b"RoutePin-A" in send(port, a + b"\r\nProxy-Authorization: Basic dummy")
    assert b"RoutePin-B" in send(port, b + b"\r\nProxy-Authorization: Basic dummy")
    before = len(HITS)
    assert b"403 Proxy" in send(port, a.replace(b"192.0.2.33", b"198.51.100.100"))
    for bad in [a + b"\r\nHost: 192.0.2.33", a.replace(b"Host: 192", b"Host: 193"),
                a + b"\r\nTransfer-Encoding: chunked", a + b"\r\nContent-Length: 1\r\nContent-Length: 2",
                a.replace(b"//192", b"//user@192"), a + b"\r\nX: " + b"z" * 66000]:
        assert b"400 Proxy" in send(port, bad)
    assert len(HITS) == before
    assert b"502 Proxy" in send(port, a.replace(b"private-query", b"denied"))
    body = os.urandom(512 * 1024)
    post = a.replace(b"GET ", b"POST ") + f"\r\nContent-Length: {len(body)}".encode()
    assert send(port, post, body).endswith(b"RoutePin-A" + body)
    connect = b"CONNECT 192.0.2.42:443 HTTP/1.1\r\nHost: 192.0.2.42:443"
    assert b"502 Proxy" in send(port, connect.replace(b":443", b":444"))
    with socket.create_connection((LOOPBACK, port), timeout=6) as sock:
        sock.sendall(connect + b"\r\n\r\nHELLO")
        prefix = b"HTTP/1.1 200 Connection Established\r\n\r\nBHELLO"
        assert sock.recv(len(prefix), socket.MSG_WAITALL) == prefix
        for _ in range(8):
            block = os.urandom(32768)
            sock.sendall(block)
            assert sock.recv(len(block), socket.MSG_WAITALL) == block
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        responses = list(pool.map(lambda req: send(port, req), [a, b] * 12))
    assert [data[-1:] for data in responses] == [b"A", b"B"] * 12
    print("PASS  HTTP / CONNECT / Basic auth / rejection / streaming / concurrency / log redaction")


def verify_tls(port, cert):
    client = ssl.create_default_context(cafile=str(cert))
    with socket.create_connection((LOOPBACK, port), timeout=6) as sock:
        sock.sendall(b"CONNECT 192.0.2.33:9443 HTTP/1.1\r\nHost: 192.0.2.33:9443\r\n\r\n")
        header = b"HTTP/1.1 200 Connection Established\r\n\r\n"
        assert sock.recv(len(header), socket.MSG_WAITALL) == header
        with client.wrap_socket(sock, server_hostname="192.0.2.33") as secure:
            secure.sendall(b"GET /over-tls HTTP/1.1\r\nHost: 192.0.2.33\r\n\r\n")
            assert read_all(secure).endswith(b"Secure")
    print("PASS  HTTPS through authenticated CONNECT with client-side certificate validation")


if __name__ == "__main__":
    assert Path(".build/Fixture").exists()
    with tempfile.TemporaryDirectory(prefix="RoutePinTLS-") as directory:
        # One-off loopback certificate, trusted only by this test's client.
        root = Path(directory)
        cert, key = root / "cert.pem", root / "key.pem"
        config = root / "req.cnf"
        config.write_text("[req]\ndistinguished_name=dn\nx509_extensions=server\n"
                          "[dn]\n[server]\nsubjectAltName=IP:192.0.2.33\n")
        subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048",
                        "-config", str(config), "-nodes", "-days", "1", "-subj", "/CN=RoutePinFixture",
                        "-keyout", str(key), "-out", str(cert)], check=True, stderr=subprocess.PIPE)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        with fixtures(context) as listen_port:
            test(listen_port)
            verify_tls(listen_port, cert)
