"""Measure how much latency Mihomo's TUN adds to UDP (read-only, sends NTP queries).

The same NTP server is asked 30 times twice: once through the TUN (normal route), once
from a socket bound to the dial-up address, which Windows sends straight out of the
dial-up (strong host model), bypassing the TUN. The difference is Mihomo's share.

    python tools/tun_latency.py <dial-up IPv4 address>
"""
import socket
import statistics
import sys
import time

SERVER = ("203.107.6.88", 123)   # ntp.aliyun.com
QUERY = b"\x1b" + 47 * b"\0"


def rtts(bind_ip: str | None, n: int = 30) -> list[float]:
    out = []
    for _ in range(n):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(1)
        if bind_ip:
            s.bind((bind_ip, 0))
        t = time.perf_counter()
        try:
            s.sendto(QUERY, SERVER)
            s.recvfrom(512)
            out.append((time.perf_counter() - t) * 1000)
        except OSError:
            pass
        s.close()
        time.sleep(0.05)
    return out


def show(name: str, xs: list[float]) -> None:
    if not xs:
        print(f"{name}: 全部超时")
        return
    print(f"{name}: 中位 {statistics.median(xs):.1f}ms  最低 {min(xs):.1f}  最高 {max(xs):.1f}  收到 {len(xs)}/30")


if __name__ == "__main__":
    show("经过梯子 TUN", rtts(None))
    show("绕开梯子直连", rtts(sys.argv[1]))
