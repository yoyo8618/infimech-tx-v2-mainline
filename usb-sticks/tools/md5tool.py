#!/usr/bin/env python3
"""md5tool.py - computes the checksum that Tina's /usr/bin/md5tool prints
for a folder (the value repair.sh expects in the stick's md5.txt).

Method, read from the program:
* Walk the folder in byte order (scandir + alphasort), skipping "." and "..":
    folder: "Jump In0x78", the folder's own walk, then its name
    file:   "Read Fi0x90", its name, then its bytes
  and after the last entry of each folder "JumpOut0x89".
  Times, permissions and the top folder's own name are not included.
* Hash the stream with MD5 (RFC 1321 rounds and constants), but the
  final padding takes its bytes from a fixed 64-byte text in the program
  instead of 0x80 followed by zeros. The 64-bit length is standard.
Usage: md5tool.py <dir>
"""
import os, struct, sys

DIR_MARK, FILE_MARK, END_MARK = b"Jump In0x78", b"Read Fi0x90", b"JumpOut0x89"
PADDING = b"j8f#@dfjoSFDJ(JTOEfg5d4f2g57fd5g2fxg43wtgrdsoidsoifjwe98fjdsozjf"

_S = [7, 12, 17, 22] * 4 + [5, 9, 14, 20] * 4 + [4, 11, 16, 23] * 4 + [6, 10, 15, 21] * 4
_K = [int(abs(__import__("math").sin(i + 1)) * 2**32) & 0xFFFFFFFF for i in range(64)]

def _rotl(x, c):
    return ((x << c) | (x >> (32 - c))) & 0xFFFFFFFF

class Md5Tina:
    def __init__(self):
        self.s = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476]
        self.n = 0          # bytes hashed
        self.buf = b""

    def _block(self, blk):
        m = struct.unpack("<16I", blk)
        a, b, c, d = self.s
        for i in range(64):
            if i < 16:   f, g = (b & c) | (~b & d), i
            elif i < 32: f, g = (d & b) | (~d & c), (5 * i + 1) % 16
            elif i < 48: f, g = b ^ c ^ d, (3 * i + 5) % 16
            else:        f, g = c ^ (b | ~d), (7 * i) % 16
            f = (f + a + _K[i] + m[g]) & 0xFFFFFFFF
            a, d, c, b = d, c, b, (b + _rotl(f, _S[i])) & 0xFFFFFFFF
        self.s = [(x + y) & 0xFFFFFFFF for x, y in zip(self.s, (a, b, c, d))]

    def update(self, data):
        self.n += len(data)
        self.buf += data
        while len(self.buf) >= 64:
            self._block(self.buf[:64]); self.buf = self.buf[64:]

    def hexdigest(self):
        bits = struct.pack("<Q", (self.n * 8) & 0xFFFFFFFFFFFFFFFF)
        idx = self.n % 64
        padlen = 56 - idx if idx < 56 else 120 - idx
        n = self.n
        self.update(PADDING[:padlen])
        self.update(bits)
        assert not self.buf
        self.n = n
        return struct.pack("<4I", *self.s).hex()

def _walk(path, h):
    for name in sorted(os.listdir(path), key=os.fsencode):
        full = os.path.join(path, name)
        bname = os.fsencode(name)
        if os.path.isdir(full) and not os.path.islink(full):
            h.update(DIR_MARK); _walk(full, h); h.update(bname)
        else:
            h.update(FILE_MARK); h.update(bname)
            with open(full, "rb") as f:
                for chunk in iter(lambda: f.read(1024), b""):
                    h.update(chunk)
    h.update(END_MARK)

def md5tool(path):
    h = Md5Tina(); _walk(path, h); return h.hexdigest()

if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: md5tool.py <dir>")
    print(md5tool(sys.argv[1]))
