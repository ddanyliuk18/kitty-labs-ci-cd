#!/usr/bin/env python3
"""Smoke test for the StudyRoom server, over its real protocol. Python 3.8+, stdlib only.

    python scripts/smoke_test.py full                 # everything below, uploads the fixture
    python scripts/smoke_test.py library              # print the track list
    python scripts/smoke_test.py expect-track 1000    # exit 1 unless track 1000 is listed
    python scripts/smoke_test.py expect-track 1000 --absent
    python scripts/smoke_test.py upload               # upload only; prints the track id
    python scripts/smoke_test.py upload --expect-error  # pass only if the server refuses it

Exit code 0 = every check passed. Each check prints PASS/FAIL with the value it saw.
"""
import argparse
import json
import pathlib
import socket
import struct
import sys
import time
import urllib.error
import urllib.request

# shared/Protocol.h
CONNECT, CREATE_ROOM, JOIN_ROOM, TRACK_SELECT, PING = 0x01, 0x03, 0x04, 0x07, 0x0A
UPLOAD_BEGIN, UPLOAD_DATA, UPLOAD_END, LIST_TRACKS = 0x0B, 0x0C, 0x0D, 0x0E
CONNECTED, ROOM_CREATED, ROOM_JOINED, PONG = 0x10, 0x11, 0x12, 0x1B
TRACK_ADDED, TRACK_LIST, ERROR = 0x1C, 0x1D, 0x1F
UDP_MUSIC, UDP_ACK, UDP_REGISTER = 0x01, 0x03, 0xFF
STATUS = {0x05: "UploadFailed", 0x06: "FileTooLarge", 0x09: "TrackNotFound", 0xFF: "Unknown"}

FIXTURE = pathlib.Path(__file__).parent / "fixtures" / "upload-tone-660hz.mp3"
failures = 0


def check(ok, name, detail):
    global failures
    failures += 0 if ok else 1
    print(f"{'PASS' if ok else 'FAIL'}  {name:<22} {detail}", flush=True)
    return ok


class Client:
    def __init__(self, host, port):
        self.sock = socket.create_connection((host, port), timeout=10)

    def send(self, ptype, body=b""):
        self.sock.sendall(struct.pack(">BH", ptype, len(body)) + body)

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("server closed the connection")
            buf += chunk
        return buf

    def recv(self):
        ptype, size = struct.unpack(">BH", self._read(3))
        return ptype, self._read(size)

    def expect(self, *wanted):
        """Next packet of a wanted type (or an Error); broadcasts in between are skipped."""
        while True:
            ptype, body = self.recv()
            if ptype in wanted or ptype == ERROR:
                return ptype, body

    def close(self):
        self.sock.close()


def name32(text):
    return text.encode()[:31].ljust(32, b"\0")


def parse_track_list(body):
    count, tracks = body[0], {}
    for i in range(count):
        entry = body[1 + i * 130: 1 + (i + 1) * 130]
        tid = struct.unpack(">H", entry[:2])[0]
        tracks[tid] = entry[2:].split(b"\0", 1)[0].decode(errors="replace")
    return tracks


def http_get(base, path):
    try:
        with urllib.request.urlopen(base + path, timeout=5) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except OSError as e:
        return None, str(e)


def list_tracks(c):
    c.send(LIST_TRACKS)
    ptype, body = c.expect(TRACK_LIST)
    return parse_track_list(body) if ptype == TRACK_LIST else {}


def connect(args, who):
    c = Client(args.host, args.tcp_port)
    c.send(CONNECT, name32(who))
    ptype, body = c.expect(CONNECTED)
    client_id = struct.unpack(">I", body)[0] if ptype == CONNECTED else None
    return c, client_id


def join_new_room(c):
    c.send(CREATE_ROOM, name32("smoke-room"))
    _, body = c.expect(ROOM_CREATED)
    room_id = struct.unpack(">H", body[:2])[0]
    c.send(JOIN_ROOM, struct.pack(">H", room_id))
    ptype, body = c.expect(ROOM_JOINED)
    if ptype != ROOM_JOINED:
        return room_id, None
    _, udp_port, _, _, _ = struct.unpack(">HHHIB", body[:11])
    return room_id, udp_port


def upload(c, room_id, path):
    data = path.read_bytes()
    c.send(UPLOAD_BEGIN, struct.pack(">HI", room_id, len(data)) + path.name.encode().ljust(128, b"\0"))
    for i in range(0, len(data), 32 * 1024):
        c.send(UPLOAD_DATA, data[i:i + 32 * 1024])
    c.send(UPLOAD_END)
    ptype, body = c.expect(TRACK_ADDED)
    if ptype == TRACK_ADDED:
        return struct.unpack(">HH", body[:4])[1], None
    return None, STATUS.get(body[0], hex(body[0]))


def cmd_full(args):
    base = f"http://{args.host}:{args.http_port}"
    status, text = http_get(base, "/health")
    check(status == 200 and text.strip() == "ok", "http /health", f"{status} {text.strip()!r}")
    status, text = http_get(base, "/ready")
    check(status == 200, "http /ready", f"{status} {text.strip()}")
    try:
        persistent = json.loads(text).get("library") == "postgres"
    except ValueError:
        persistent = False

    c, client_id = connect(args, "smoke")
    check(client_id is not None, "tcp connect", f"client_id={client_id}")
    t0 = time.perf_counter()
    c.send(PING)
    ptype, _ = c.expect(PONG)
    check(ptype == PONG, "tcp ping/pong", f"type=0x{ptype:02x} in {1000 * (time.perf_counter() - t0):.1f} ms")

    tracks = list_tracks(c)
    check(len(tracks) >= 1, "list tracks", json.dumps(tracks))

    room_id, udp_port = join_new_room(c)
    check(udp_port == args.udp_port, "room joined", f"room={room_id} advertised udp_port={udp_port}")

    # UDP: register this socket, select a track, count the Opus frames that come back.
    if not args.skip_udp:
        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        u.settimeout(3)
        u.sendto(bytes([UDP_REGISTER]) + struct.pack(">I", client_id), (args.host, udp_port or args.udp_port))
        try:
            ack, _ = u.recvfrom(16)
            check(ack[:1] == bytes([UDP_ACK]), "udp registration", f"ack=0x{ack[0]:02x}")
        except socket.timeout:
            check(False, "udp registration", "no RegistrationAck within 3 s")
        first = min(tracks) if tracks else 1
        c.send(TRACK_SELECT, struct.pack(">H", first))
        ptype, _ = c.expect(TRACK_ADDED)
        frames, deadline = 0, time.time() + 2
        while time.time() < deadline:
            try:
                pkt, _ = u.recvfrom(4096)
                frames += pkt[:1] == bytes([UDP_MUSIC])
            except socket.timeout:
                break
        check(frames > 0, "udp audio", f"{frames} Opus music packets in 2 s after selecting track {first}")
        u.close()

    track_id, error = upload(c, room_id, FIXTURE)
    check(track_id is not None, "upload", f"track_id={track_id} error={error} ({FIXTURE.stat().st_size} bytes)")
    tracks = list_tracks(c)
    if persistent:
        check(track_id in tracks, "uploaded is listed", json.dumps(tracks))
    else:
        # Original behaviour without a database: an upload joins its room's queue only.
        check(track_id not in tracks, "upload room-only", f"in-memory mode, library={json.dumps(tracks)}")
    c.close()
    print(f"UPLOADED_TRACK_ID={track_id}")


def cmd_library(args):
    c, _ = connect(args, "smoke")
    print(json.dumps(list_tracks(c)))
    c.close()


def cmd_expect_track(args):
    c, _ = connect(args, "smoke")
    tracks = list_tracks(c)
    c.close()
    present = args.track_id in tracks
    want = not args.absent
    check(present == want, f"track {args.track_id} {'absent' if args.absent else 'listed'}", json.dumps(tracks))


def cmd_upload(args):
    c, _ = connect(args, "smoke")
    room_id, _ = join_new_room(c)
    track_id, error = upload(c, room_id, FIXTURE)
    c.close()
    if args.expect_error:
        check(error is not None, "upload refused", f"track_id={track_id} error={error} (expected an error)")
    else:
        check(track_id is not None, "upload", f"track_id={track_id} error={error}")
    print(f"UPLOADED_TRACK_ID={track_id}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--http-port", type=int, default=8080)
    p.add_argument("--tcp-port", type=int, default=25045)
    p.add_argument("--udp-port", type=int, default=25046)
    sub = p.add_subparsers(dest="cmd", required=True)
    full = sub.add_parser("full")
    full.add_argument("--skip-udp", action="store_true")
    sub.add_parser("library")
    et = sub.add_parser("expect-track")
    et.add_argument("track_id", type=int)
    et.add_argument("--absent", action="store_true")
    up = sub.add_parser("upload")
    up.add_argument("--expect-error", action="store_true", help="pass only if the upload is refused")
    args = p.parse_args()
    try:
        {"full": cmd_full, "library": cmd_library, "expect-track": cmd_expect_track,
         "upload": cmd_upload}[args.cmd](args)
    except (OSError, ConnectionError) as e:
        check(False, args.cmd, f"{type(e).__name__}: {e}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
