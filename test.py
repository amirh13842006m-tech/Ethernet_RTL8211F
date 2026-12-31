"""Hardware verification & Gigabit throughput benchmark for RTL8211F UDP Echo Core.

Runs four progressively stricter tests against the FPGA UDP Echo stack:
  1. Boundary & Ethernet minimum-frame padding strip test (1B .. 1472B)
  2. RGMII DDR worst-case signal-integrity patterns (0x00, 0xFF, 0x55/0xAA, PRNG)
  3. Round-Trip Time (RTT) latency distribution (min / median / p99 / max)
  4. Full-duplex dual-thread sustained throughput & zero-loss burst stress test

Example:
    python test.py
    python test.py --fpga-ip 192.168.1.50 --local-ip 192.168.1.10 --port 5000
"""

import argparse
import os
import socket
import statistics
import struct
import threading
import time

DEFAULT_FPGA_IP = "192.168.1.50"
DEFAULT_FPGA_PORT = 5000
DEFAULT_LOCAL_IP = "192.168.1.10"


def make_socket(local_ip, timeout=1.5, buf_bytes=8 * 1024 * 1024):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, buf_bytes)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, buf_bytes)
    s.bind((local_ip, 0))
    s.settimeout(timeout)
    return s


def test_1_boundaries_and_padding(sock, fpga_ip, fpga_port):
    print("\n=== [1] Boundary & Ethernet Padding Strip Test ===")
    sizes = [1, 2, 5, 8, 17, 18, 19, 42, 64, 256, 512, 1024, 1471, 1472]
    for sz in sizes:
        payload = os.urandom(sz)
        sock.sendto(payload, (fpga_ip, fpga_port))
        rx, _ = sock.recvfrom(2048)
        assert len(rx) == sz, f"Length mismatch at {sz}B: got {len(rx)}B"
        assert rx == payload, f"Bit error at {sz}B!"
    print(f"PASS: All {len(sizes)} sizes (1B..1472B) matched length & bits exactly!")


def test_2_ddr_signal_patterns(sock, fpga_ip, fpga_port):
    print("\n=== [2] RGMII DDR Worst-Case Pattern Integrity (1472B) ===")
    patterns = {
        "ALL_ZERO (0x00)": bytes([0x00]) * 1472,
        "ALL_ONE  (0xFF)": bytes([0xFF]) * 1472,
        "TOGGLE_1 (0x55)": bytes([0x55]) * 1472,
        "TOGGLE_2 (0xAA)": bytes([0xAA]) * 1472,
        "ALT_55AA":        bytes([0x55, 0xAA]) * 736,
        "RAMP_00..FF":     bytes([i & 0xFF for i in range(1472)]),
        "RANDOM_PRNG":     os.urandom(1472),
    }
    for name, payload in patterns.items():
        for _ in range(50):
            sock.sendto(payload, (fpga_ip, fpga_port))
            rx, _ = sock.recvfrom(2048)
            assert rx == payload, f"Bit corruption on pattern {name}!"
        print(f"  PASS: {name:16s} x 50 packets (0 bit errors)")


def test_3_latency(sock, fpga_ip, fpga_port, count=1000, size=64):
    print(f"\n=== [3] RTT Latency Distribution ({count} x {size}B) ===")
    payload = os.urandom(size)
    rtts_us = []
    for _ in range(count):
        t0 = time.perf_counter()
        sock.sendto(payload, (fpga_ip, fpga_port))
        rx, _ = sock.recvfrom(2048)
        t1 = time.perf_counter()
        assert rx == payload, "Data mismatch in latency test!"
        rtts_us.append((t1 - t0) * 1e6)

    rtts_us.sort()
    p99 = rtts_us[int(0.99 * len(rtts_us))]
    print(
        f"  min={rtts_us[0]:.1f} us | median={statistics.median(rtts_us):.1f} us | "
        f"p99={p99:.1f} us | max={rtts_us[-1]:.1f} us"
    )


def test_4_throughput_burst(
    fpga_ip,
    fpga_port,
    local_ip,
    pkt_count=20000,
    pkt_size=1472,
    pace_every=0,
):
    mode = "MAX BLAST (no pacing)" if pace_every == 0 else f"PACED (every {pace_every} pkts)"
    print(f"\n=== [4] Dual-Thread Throughput: {pkt_count} x {pkt_size}B | {mode} ===")

    sock = make_socket(local_ip, timeout=0.4)
    body = bytes([(i * 37 + 13) & 0xFF for i in range(pkt_size - 4)])
    packets = [struct.pack("!I", i) + body for i in range(pkt_count)]

    stats = {"rx_ok": 0, "bit_err": 0, "out_of_order": 0}
    tx_done = threading.Event()
    rx_ready = threading.Event()

    def rx_worker():
        last_seq = -1
        rx_ready.set()
        while stats["rx_ok"] + stats["bit_err"] < pkt_count:
            try:
                data, _ = sock.recvfrom(2048)
            except socket.timeout:
                if tx_done.is_set():
                    break
                continue

            if len(data) != pkt_size or not data.endswith(body):
                stats["bit_err"] += 1
                continue

            seq = struct.unpack_from("!I", data, 0)[0]
            if seq <= last_seq:
                stats["out_of_order"] += 1
            last_seq = seq
            stats["rx_ok"] += 1

    t_rx = threading.Thread(target=rx_worker, daemon=True)
    t_rx.start()
    rx_ready.wait()

    target = (fpga_ip, fpga_port)
    t0 = time.perf_counter()
    for idx, pkt in enumerate(packets):
        sock.sendto(pkt, target)
        if pace_every and (idx % pace_every == 0):
            time.sleep(0)
    t_tx_end = time.perf_counter()
    tx_done.set()

    t_rx.join(timeout=5.0)
    t_total = time.perf_counter() - t0
    sock.close()

    rx_ok = stats["rx_ok"]
    lost = pkt_count - (rx_ok + stats["bit_err"])
    tx_dt = t_tx_end - t0
    tx_mbps = (pkt_count * pkt_size * 8) / (tx_dt * 1e6)
    rx_mbps = (rx_ok * pkt_size * 8) / (t_total * 1e6)
    duplex_mbps = ((pkt_count + rx_ok) * pkt_size * 8) / (t_total * 1e6)

    print(f"  Sent: {pkt_count} | Recv OK: {rx_ok} | Lost: {lost} ({lost*100/pkt_count:.2f}%)")
    print(f"  Bit Errors: {stats['bit_err']} | Out-of-Order: {stats['out_of_order']}")
    print(f"  TX Rate: {tx_mbps:.1f} Mbps | RX Rate: {rx_mbps:.1f} Mbps | Combined: {duplex_mbps:.1f} Mbps")


def parse_args():
    parser = argparse.ArgumentParser(
        description="Hardware validation & Gigabit throughput benchmark for RTL8211F UDP Echo Core."
    )
    parser.add_argument("--fpga-ip", default=DEFAULT_FPGA_IP, help="FPGA IPv4 address (default: %(default)s)")
    parser.add_argument("--local-ip", default=DEFAULT_LOCAL_IP, help="Host NIC IPv4 address (default: %(default)s)")
    parser.add_argument("--port", type=int, default=DEFAULT_FPGA_PORT, help="FPGA UDP echo port (default: %(default)s)")
    parser.add_argument("--burst-count", type=int, default=20000, help="Packets per throughput burst (default: %(default)s)")
    parser.add_argument("--pace-every", type=int, default=0, help="Optional OS yield every N packets (default: 0 = max blast)")
    return parser.parse_args()


if __name__ == "__main__":
    args = parse_args()
    s = make_socket(args.local_ip, timeout=1.5)
    test_1_boundaries_and_padding(s, args.fpga_ip, args.port)
    test_2_ddr_signal_patterns(s, args.fpga_ip, args.port)
    test_3_latency(s, args.fpga_ip, args.port, count=1000, size=64)
    s.close()

    test_4_throughput_burst(
        args.fpga_ip, args.port, args.local_ip,
        pkt_count=args.burst_count, pkt_size=512, pace_every=args.pace_every,
    )
    test_4_throughput_burst(
        args.fpga_ip, args.port, args.local_ip,
        pkt_count=args.burst_count, pkt_size=1472, pace_every=args.pace_every,
    )
