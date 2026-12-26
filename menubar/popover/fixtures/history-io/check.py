#!/usr/bin/env python3
"""Independent byte/mode checks for the offline History I/O fixture."""
import os
import stat
import struct
import sys
import zlib

MAGIC = b"CLOTHIST"
BUCKET_NS = 300_000_000_000
NOW = 1_800_000_060_000_000_000
BUCKET = NOW // BUCKET_NS
FIRST = 1_800_000_001_000_000_000
LAST = 1_800_000_002_000_000_000
V1 = (64, 60, 70, 1)  # level, low, high, flags
EXTERNAL = (91, 60, 95, 0)


def fail(message):
    print("history-io check.py: " + message, file=sys.stderr)
    raise SystemExit(1)


def store(version, capacity_count, level, low, high, flags, first, last):
    body = struct.pack("<QBBBBQQ", BUCKET, level, low, high, flags, first, last)
    head = struct.pack("<8sHHIIQ", MAGIC, version, capacity_count, 1, 0, len(body))
    crc = zlib.crc32(head + body) & 0xFFFFFFFF
    return head + struct.pack("<I", crc) + body, crc


def v1_bytes():
    return store(1, 0, *V1, FIRST, LAST)


def v2_bytes(level, low, high, flags, first, last):
    return store(2, 0, level, low, high, flags, first, last)


def write_private(path, data):
    with open(path, "wb") as stream:
        stream.write(data)
    os.chmod(path, 0o600)


def read_private(path):
    info = os.lstat(path)
    if not stat.S_ISREG(info.st_mode):
        fail(path + ": not a regular file")
    mode = stat.S_IMODE(info.st_mode)
    if mode != 0o600:
        fail(path + ": mode " + oct(mode) + ", expected 0o600")
    with open(path, "rb") as stream:
        return stream.read()


def check_backup(path):
    data = read_private(path)
    expected, crc = v1_bytes()
    if data != expected:
        fail(path + ": backup differs from deterministic v1")
    print("backup crc=0x%08x mode=0600 exact v1" % crc)


def check_v2(path, level, low, high, flags, first, last):
    data = read_private(path)
    if len(data) != 60:
        fail(path + ": length %d, expected 60" % len(data))
    magic, version, capacity, batteries, loads, length, stored = struct.unpack(
        "<8sHHIIQI", data[:32])
    if (magic, version, capacity, batteries, loads, length) != (
            MAGIC, 2, 0, 1, 0, 28):
        fail(path + ": unexpected v2 header")
    computed = zlib.crc32(data[:28] + data[32:]) & 0xFFFFFFFF
    if stored != computed:
        fail(path + ": CRC stored=0x%08x computed=0x%08x" % (stored, computed))
    fields = struct.unpack("<QBBBBQQ", data[32:])
    expected_fields = (BUCKET, level, low, high, flags, first, last)
    if fields != expected_fields:
        fail(path + ": record %r, expected %r" % (fields, expected_fields))
    expected, crc = v2_bytes(level, low, high, flags, first, last)
    if data != expected:
        fail(path + ": v2 bytes differ from independent expected bytes")
    print("v2 crc=0x%08x level=%d mode=0600 exact bytes" % (crc, level))


def check_external(path):
    data = read_private(path)
    expected, _ = v2_bytes(*EXTERNAL, FIRST, LAST)
    if data != expected:
        fail(path + ": external replacement bytes changed")


def check_listing(directory, names):
    actual = sorted(os.listdir(directory))
    if actual != sorted(names):
        fail("%s: entries %r, expected %r" % (directory, actual, sorted(names)))


def main(argv):
    if len(argv) < 2:
        fail("usage: check.py COMMAND ...")
    command = argv[1]
    if command == "v1" and len(argv) == 3:
        data, crc = v1_bytes()
        write_private(argv[2], data)
        print(crc)
    elif command == "external" and len(argv) == 3:
        data, _ = v2_bytes(*EXTERNAL, FIRST, LAST)
        write_private(argv[2], data)
    elif command == "backup" and len(argv) == 3:
        check_backup(argv[2])
    elif command == "v2" and len(argv) == 9:
        check_v2(argv[2], *[int(value, 0) for value in argv[3:9]])
    elif command == "external-check" and len(argv) == 3:
        check_external(argv[2])
    elif command == "absent":
        for path in argv[2:]:
            if os.path.lexists(path):
                fail(path + ": unexpectedly exists")
    elif command == "listing" and len(argv) >= 3:
        check_listing(argv[2], argv[3:])
    else:
        fail("bad arguments: " + " ".join(argv[1:]))


if __name__ == "__main__":
    main(sys.argv)
