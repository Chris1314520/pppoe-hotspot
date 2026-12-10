"""Show how the phones' traffic goes through Mihomo (read-only).

Reads the live connection list from the running Mihomo through its named pipe and
lists the connections that have no local process, which are the hotspot phones.

    python tools/phone_traffic.py
"""
import collections
import json
import os
from pathlib import Path

import yaml

VERGE = Path(os.environ["APPDATA"]) / "io.github.clash-verge-rev.clash-verge-rev"
PIPES = r"\\.\pipe" + "\\"


def secret() -> str:
    for name in ("clash-verge.yaml", "config.yaml"):
        value = (yaml.safe_load((VERGE / name).read_text("utf-8")) or {}).get("secret")
        if value:
            return value
    return ""


def get(pipe: str, path: str, token: str) -> dict:
    with open(pipe, "r+b", buffering=0) as f:
        f.write(f"GET {path} HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer {token}\r\n"
                "Connection: close\r\n\r\n".encode())
        raw = b""
        while True:
            try:
                chunk = f.read(65536)
            except OSError:
                break
            if not chunk:
                break
            raw += chunk
            head, _, body = raw.partition(b"\r\n\r\n")
            length = [l for l in head.split(b"\r\n") if l.lower().startswith(b"content-length:")]
            if length and len(body) >= int(length[0].split(b":")[1]):
                break
            if b"chunked" in head.lower() and raw.endswith(b"\r\n0\r\n\r\n"):
                break
    head, _, body = raw.partition(b"\r\n\r\n")
    if b"chunked" in head.lower():
        out = b""
        while body:
            size, _, rest = body.partition(b"\r\n")
            n = int(size, 16)
            if n == 0:
                break
            out, body = out + rest[:n], rest[n + 2:]
        body = out
    return json.loads(body)


def main() -> None:
    pipes = [p for p in os.listdir(PIPES) if "mihomo" in p.lower()]
    if not pipes:
        raise SystemExit("找不到 Mihomo 的控制管道：梯子没开？")
    data = get(PIPES + pipes[0], "/connections", secret())
    conns = data.get("connections") or []
    phone = [c for c in conns if not c["metadata"].get("process")]
    print(f"当前连接 {len(conns)} 条，其中没有本机进程的（手机）{len(phone)} 条")
    by_rule = collections.Counter((c["rule"], c.get("rulePayload", "")[:50], c["chains"][0]) for c in phone)
    for (rule, payload, out), n in by_rule.most_common(10):
        print(f"  {n:3d}  规则 {rule}({payload}) → 出口 {out}")
    for c in phone[:15]:
        m = c["metadata"]
        print(f"     {m.get('network')} {m.get('sourceIP')} → {m.get('host') or m.get('destinationIP')}:"
              f"{m.get('destinationPort')}  出口 {c['chains'][0]}")
    pc = collections.Counter(c["chains"][0] for c in conns if c["metadata"].get("process"))
    print("电脑自己的连接按出口：", dict(pc.most_common(6)))


if __name__ == "__main__":
    main()
