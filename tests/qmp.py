#!/usr/bin/env python3
"""Minimal QMP client for tests/boot-qemu.sh (standard library only).

Usage:
  qmp.py SOCKET screendump FILE.png
  qmp.py SOCKET quit
"""
import json
import socket
import sys


def _read_msg(f):
    while True:
        line = f.readline()
        if not line:
            raise ConnectionError("QMP connection closed")
        msg = json.loads(line)
        if "event" in msg:  # asynchronous events are not replies
            continue
        return msg


def qmp(sock_path, command, arguments=None, timeout=60):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect(sock_path)
    f = s.makefile("rw", encoding="utf-8", newline="\n")
    try:
        _read_msg(f)  # greeting
        f.write(json.dumps({"execute": "qmp_capabilities"}) + "\n")
        f.flush()
        reply = _read_msg(f)
        if "error" in reply:
            raise RuntimeError(reply["error"])
        req = {"execute": command}
        if arguments:
            req["arguments"] = arguments
        f.write(json.dumps(req) + "\n")
        f.flush()
        if command == "quit":
            return {}
        reply = _read_msg(f)
        if "error" in reply:
            raise RuntimeError(reply["error"])
        return reply.get("return", {})
    finally:
        f.close()
        s.close()


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    sock_path, cmd = argv[1], argv[2]
    if cmd == "screendump" and len(argv) == 4:
        qmp(sock_path, "screendump", {"filename": argv[3], "format": "png"})
    elif cmd == "quit":
        qmp(sock_path, "quit")
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Exception as e:  # report and fail, never hang the caller
        print(f"qmp.py: {e}", file=sys.stderr)
        sys.exit(1)
