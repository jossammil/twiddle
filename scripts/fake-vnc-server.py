#!/usr/bin/env python3
"""A stand-in for macOS Screen Sharing, for testing Twiddle's Wi-Fi mode.

It greets like macOS 27 (RFB 003.889, security types 30/33/36/35), checks
Apple Remote Desktop sign-in (type 30) against the test account below, then
logs every input message it receives. It never sends a real screen.

    python3 scripts/fake-vnc-server.py [--port 5901] [--vnc-password]

Test account (not a real one): user "tester", password "test-pass".
Needs the `cryptography` package. Point the iOS Simulator at 127.0.0.1.
"""
import argparse
import hashlib
import secrets
import socket
import struct
import time
import warnings

warnings.filterwarnings("ignore")
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes  # noqa: E402

try:
    from cryptography.hazmat.decrepit.ciphers.algorithms import TripleDES
except ImportError:  # older cryptography
    TripleDES = algorithms.TripleDES

USER, PASSWORD = "tester", "test-pass"
# RFC 2409 Oakley group 2 (1024-bit), generator 2.
PRIME = int(
    "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD"
    "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"
    "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE65381FFFFFFFFFFFFFFFF", 16)
KEY_LEN = 128
WIDTH, HEIGHT = 1920, 1080
START = time.time()


def log(*parts):
    print(f"{time.time() - START:8.3f}", *parts, flush=True)


def read(conn, n):
    data = b""
    while len(data) < n:
        chunk = conn.recv(n - len(data))
        if not chunk:
            raise ConnectionError("client closed")
        data += chunk
    return data


def fail(conn, reason):
    conn.sendall(struct.pack(">I", 1) + struct.pack(">I", len(reason)) + reason.encode())
    log("sign-in failed:", reason)


def ard_sign_in(conn):
    private = secrets.randbits(512)
    public = pow(2, private, PRIME)
    conn.sendall(struct.pack(">HH", 2, KEY_LEN) + PRIME.to_bytes(KEY_LEN, "big") + public.to_bytes(KEY_LEN, "big"))
    reply = read(conn, 128 + KEY_LEN)
    client_public = int.from_bytes(reply[128:], "big")
    secret = pow(client_public, private, PRIME).to_bytes(KEY_LEN, "big")
    key = hashlib.md5(secret).digest()
    dec = Cipher(algorithms.AES(key), modes.ECB()).decryptor()
    creds = dec.update(reply[:128]) + dec.finalize()
    user = creds[:64].split(b"\0")[0].decode(errors="replace")
    password = creds[64:].split(b"\0")[0].decode(errors="replace")
    log(f"ARD sign-in as {user!r}")
    return user == USER and password == PASSWORD


def vnc_sign_in(conn):
    challenge = secrets.token_bytes(16)
    conn.sendall(challenge)
    response = read(conn, 16)
    key = bytes(int(f"{b:08b}"[::-1], 2) for b in PASSWORD.encode()[:8].ljust(8, b"\0"))
    enc = Cipher(TripleDES(key * 3), modes.ECB()).encryptor()
    return response == enc.update(challenge) + enc.finalize()


def serve(conn, vnc_password):
    conn.sendall(b"RFB 003.889\n")
    log("client version", read(conn, 12))
    types = [30, 33, 36, 35] + ([2] if vnc_password else [])
    conn.sendall(bytes([len(types)] + types))
    chosen = read(conn, 1)[0]
    log("client chose security type", chosen)
    ok = ard_sign_in(conn) if chosen == 30 else vnc_sign_in(conn) if chosen == 2 else False
    if not ok:
        fail(conn, "Authentication failed")
        return
    conn.sendall(struct.pack(">I", 0))
    log("shared session" if read(conn, 1)[0] else "exclusive session")
    name = b"Fake Mac"
    pixel_format = struct.pack(">BBBBHHHBBB3x", 32, 24, 0, 1, 255, 255, 255, 16, 8, 0)
    conn.sendall(struct.pack(">HH", WIDTH, HEIGHT) + pixel_format + struct.pack(">I", len(name)) + name)

    encodings, requests, sent_extras = [], 0, False
    while True:
        kind = read(conn, 1)[0]
        if kind == 0:
            read(conn, 19)
            log("SetPixelFormat")
        elif kind == 2:
            count = struct.unpack(">xH", read(conn, 3))[0]
            encodings = list(struct.unpack(f">{count}i", read(conn, 4 * count)))
            log("SetEncodings", encodings)
        elif kind == 3:
            incremental, x, y, w, h = struct.unpack(">BHHHH", read(conn, 9))
            requests += 1
            log(f"UpdateRequest incremental={incremental} {x},{y} {w}x{h}")
            rects = [struct.pack(">HHHHi", 0, 0, 1, 1, 0) + b"\0\0\0\0"]
            if -232 in encodings and requests == 1:
                rects.append(struct.pack(">HHHHi", 100, 200, 0, 0, -232))
            conn.sendall(struct.pack(">BxH", 0, len(rects)) + b"".join(rects))
            if not sent_extras:
                sent_extras = True
                text = b"clipboard from the Mac"
                conn.sendall(bytes([2]) + struct.pack(">B3xI", 3, len(text)) + text)  # Bell, then ServerCutText
        elif kind == 4:
            down, keysym = struct.unpack(">B2xI", read(conn, 7))
            log(f"Key {'down' if down else 'up  '} 0x{keysym:X}")
        elif kind == 5:
            buttons, x, y = struct.unpack(">BHH", read(conn, 5))
            log(f"Pointer buttons={buttons:08b} x={x} y={y}")
        elif kind == 6:
            length = struct.unpack(">3xI", read(conn, 7))[0]
            log("ClientCutText", read(conn, length))
        else:
            log("unknown client message", kind)
            return


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=5901)
    parser.add_argument("--vnc-password", action="store_true", help="also offer VNC password sign-in (type 2)")
    args = parser.parse_args()
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", args.port))
    server.listen()
    log(f"listening on 127.0.0.1:{args.port}")
    while True:
        conn, addr = server.accept()
        log("connection from", addr)
        try:
            serve(conn, args.vnc_password)
        except ConnectionError as error:
            log("closed:", error)
        finally:
            conn.close()


if __name__ == "__main__":
    main()
