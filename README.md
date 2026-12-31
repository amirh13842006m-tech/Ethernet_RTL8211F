# RTL8211F Gigabit Ethernet + ARP / ICMP Ping / UDP-IPv4 Core (VHDL)

[![VHDL](https://img.shields.io/badge/HDL-VHDL--93%2F2008-blue.svg)](#module-hierarchy)
[![Target FPGA](https://img.shields.io/badge/FPGA-Xilinx%207--Series%20%7C%20Zynq--7020-red.svg)](#hardware-verification--benchmarks)
[![PHY](https://img.shields.io/badge/PHY-Realtek%20RTL8211F(I)%20RGMII-green.svg)](#rgmii-delay-tuning-txdly--rxdly)
[![Throughput](https://img.shields.io/badge/Throughput-1.91%20Gbps%20Full--Duplex%20(0%25%20Loss)-brightgreen.svg)](#hardware-verification--benchmarks)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A **production-ready, pure-VHDL, zero-license 1000/100/10 Mbps Ethernet + ARP + ICMP Ping + UDP/IPv4 IP core** designed for the **Realtek RTL8211F(I)** RGMII PHY on Xilinx/AMD 7-Series and Zynq-7000 FPGAs.

Hardware-verified on a **Xilinx Zynq-7020 (`xc7z020clg400-1`)** sustaining **1912.7 Mbps combined full-duplex UDP throughput** (`956.4 Mbps RX` / `1063.7 Mbps TX`) across 20,000 unpaced 1472-byte packets with **0% packet loss, 0 bit errors, and 0 out-of-order frames**.

---

## Key Features

- **100% Pure RTL — Zero Paid IP Licenses**: No Xilinx TEMAC, AXI Ethernet, or soft-CPU required. Uses only standard Xilinx UNISIM primitives (`ODDR`, `IDDR`, `IDELAYE2`, `IDELAYCTRL`, `BUFG`, `IOBUF`).
- **Xilinx UG949 / UG901 Compliant & Vivado IPI Ready**: Clock-only sensitivity lists, active-high synchronous resets (`FDRE`/`FDSE`), zero variables, zero custom functions, zero booleans, and 100% integer/positive generics.
- **Tri-Speed Automatic Operation**: Automatically polls RTL8211F PHY registers over MDIO (`PHYID1/2`, `BMSR`, `PHYSR`) and dynamically switches RGMII TX/RX between **1000 Mbps**, **100 Mbps**, and **10 Mbps**.
- **Single-Clock Decoupled User Interface**: `rtl8211f_udp_core` exposes completely decoupled 8-bit AXI4-Stream **UDP RX** and **UDP TX** ports, both synchronous to a single `125 MHz` clock (`i_tx_clk_125m`) with synchronized reset (`o_user_rst`).
- **Built-in Hardware Networking Stack**:
  - **RFC 826 ARP Responder** (automatic IP-to-MAC resolution)
  - **RFC 792 / 1624 ICMP Ping Responder** (supports ping frames up to 1518B with incremental checksum)
  - **RFC 791 / 768 UDP/IPv4 RX & TX** (automatic Ethernet padding strip on RX, 6-cycle pipelined IPv4 header checksum on TX, 2-to-1 packet-atomic TX arbiter)
- **Industrial Store-and-Forward Async CDC FIFO**: Infers Xilinx BRAM (`RAMB18E1`), safely crosses asynchronous `RXC -> 125 MHz` clock domains via toggle/Gray handshakes, and automatically rolls back/drops CRC-corrupted or overflowed frames.
- **Board-Flexible RGMII Timing**: Supports both `TXDLY=0` / `TXDLY=1` and `RXDLY=0` / `RXDLY=1` hardware straps via configurable `IDELAYE2` taps and optional `RXC` inversion.
- **Ultra-Compact Footprint**: Core synthesizes to just **1,315 LUTs, 1,420 FFs, 1.5 BRAMs, and 0 DSPs**.

---

## System Architecture

```mermaid
flowchart LR
    subgraph PHY["Realtek RTL8211F(I) PHY"]
        P_RST["PHYRSTB / MDC / MDIO"]
        P_TX["RGMII TX (TXC, TXCTL, TXD[3:0])"]
        P_RX["RGMII RX (RXC, RXCTL, RXD[3:0])"]
    end

    subgraph CORE["rtl8211f_udp_core (Pure VHDL)"]
        B1["Block 1: phy_clk_rst_top\nReset Sequencer + Multi-Speed TX Clk"]
        B2["Block 2: phy_mdio_ctrl\nMDIO Master + PHYID + Auto Speed Poll"]
        B3["Block 3: rgmii_if_top\nODDR + IDDR + IDELAYE2 + BUFG"]
        B4["Block 4: eth_mac_top\nIEEE 802.3 TX/RX MAC + Parallel CRC-32"]
        B5A["Block 5A: eth_axis_async_fifo\n8 KB BRAM Packet CDC (Drops Bad CRC)"]
        B5B["Block 5B: eth_arp_ping_responder\nHardware ARP + ICMP Ping"]
        B6A["Block 6A: eth_udp_rx\nHeader + Padding Strip"]
        B6B["Block 6B: eth_udp_tx\nPipelined IPv4 Csum + Packetizer"]
        B6C["Block 6C: eth_axis_tx_arbiter\n2-to-1 Packet-Atomic TX Arbiter"]
    end

    subgraph USER["User Application Logic (125 MHz)"]
        U_RX["m_udp_rx_* (AXIS + Src MAC/IP/Port/Len)"]
        U_TX["s_udp_tx_* (AXIS + Dst MAC/IP/Port/Len)"]
    end

    B1 <--> P_RST
    B2 <--> P_RST
    B2 -- "o_link_speed" --> B1
    B2 -- "o_link_speed" --> B3

    P_RX --> B3
    B3 --> B4
    B4 -- "RX AXIS (rx_clk)" --> B5A
    B5A -- "CRC-OK Frames (125 MHz)" --> B5B
    B5A -- "CRC-OK Frames (125 MHz)" --> B6A
    B6A --> U_RX

    U_TX --> B6B
    B5B -- "Port 0 (Priority)" --> B6C
    B6B -- "Port 1" --> B6C
    B6C --> B4
    B4 --> B3
    B3 --> P_TX
```

---

## Hardware Verification & Benchmarks

### Test Platform
- **FPGA**: Xilinx Zynq-7020 (`xc7z020clg400-1`)
- **PHY**: Realtek RTL8211F(I) Gigabit RGMII PHY (`G_RX_IDELAY_EN = 1`, `G_RX_IDELAY_TAPS = 18`)
- **Toolchain**: AMD/Xilinx Vivado 2025
- **Design Under Test**: `eth_stage6_hw_udp_top` (Full UDP Echo + ARP + ICMP Ping stack)
- **Host Benchmark Script**: [`test.py`](test.py) (direct Gigabit Ethernet link, Host `192.168.1.10` ↔ FPGA `192.168.1.50:5000`)

### Hardware Benchmark Results (`test.py` on Real Hardware)

![Hardware UDP Verification & Gigabit Full-Duplex Benchmark Output](image/hardware_benchmark_results.png)

| Test Suite | Configuration | Result |
| :--- | :--- | :--- |
| **[1] Boundary & Padding Strip** | 14 sizes (`1 B` .. `1472 B`) | **PASS** — exact length & bit match on all 14 sizes |
| **[2] RGMII DDR Pattern Integrity** | 7 worst-case patterns (`0x00`, `0xFF`, `0x55`, `0xAA`, `0x55AA`, `00..FF`, PRNG) × 50 pkts (`1472 B`) | **PASS** — **0 bit errors** across 350 frames |
| **[3] RTT Latency Distribution** | 1,000 × `64 B` UDP echo round-trips (OS socket ↔ FPGA ↔ OS socket) | **min `29.8 µs`** \| **median `49.9 µs`** \| **p99 `172.0 µs`** \| max `558.1 µs` |
| **[4a] Full-Duplex Burst (512 B)** | 20,000 × `512 B` unpaced (MAX BLAST) | **0 lost (`0.00%`)**, 0 bit errors, 0 out-of-order — **TX `379.2 Mbps` / RX `379.0 Mbps` / Combined `758.1 Mbps`** |
| **[4b] Full-Duplex Burst (1472 B)** | 20,000 × `1472 B` unpaced (MAX BLAST) | **0 lost (`0.00%`)**, 0 bit errors, 0 out-of-order — **TX `1063.7 Mbps` / RX `956.4 Mbps` / Combined `1912.7 Mbps`** |

```text
=== [4] Dual-Thread Throughput: 20000 x 1472B | MAX BLAST (no pacing) ===
  Sent: 20000 | Recv OK: 20000 | Lost: 0 (0.00%)
  Bit Errors: 0 | Out-of-Order: 0
  TX Rate: 1063.7 Mbps | RX Rate: 956.4 Mbps | Combined: 1912.7 Mbps
```

> **Note**: In `1472 B` UDP payload mode (`1518 B` Ethernet frame + preamble/SFD/IFG = `1538 B` on wire), the theoretical Gigabit Ethernet UDP payload ceiling is ~`957.1 Mbps` per direction (`1914.2 Mbps` full duplex). Sustaining **`956.4 Mbps RX`** / **`1912.7 Mbps combined`** with **0.00% packet loss** and **0 bit errors** confirms true full-duplex line-rate operation.

### Resource Utilization & Timing Closure (`xc7z020clg400-1`)

![Vivado 2025 Synthesis & Implementation Timing and Utilization Summary](image/vivado_timing_utilization.png)

| Stage (Vivado 2025) | WNS (ns) | TNS (ns) | WHS (ns) | THS (ns) | Failed Routes | Total Power (W) | LUT | FF | BRAM | DSP |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Synthesis (Ethernet Stack Core)** | — | — | — | — | — | — | **1,315** | **1,420** | **1.5** | **0** |
| **Implementation (with Vivado ILA Debug Hub)** | **+0.278** | **0.000** | **+0.018** | **0.000** | **0** | **0.356** | 9,647 | 15,079 | 6.0 | 0 |

> The implementation row includes the on-chip `ila_0` (15-probe Vivado ILA + Debug Hub) instantiated inside `eth_stage6_hw_udp_top.vhd` for hardware bring-up. Removing `ila_0` for production builds brings implemented utilization down to the ~`1.3k LUT / 1.4k FF / 1.5–4.5 BRAM` core footprint (depending on `G_RX_FIFO_ADDR_W`).

### On-Chip Power Analysis (`xc7z020clg400-1`)

![Vivado 2025 Post-Implementation On-Chip Power Summary](image/vivado_power_report.png)

- **Total On-Chip Power**: **`0.356 W`** (**Dynamic**: `0.246 W` [69%] — MMCM `0.107 W`, Clocks `0.077 W`, I/O `0.024 W`, Signals `0.017 W`, Logic `0.016 W`, BRAM `0.004 W`; **Device Static**: `0.110 W` [31%])
- **Junction Temperature**: **`29.1 °C`** (`55.9 °C` thermal margin at `25.0 °C` ambient)

---

## Repository Structure

```text
Ethernet_RTL8211F/
├── README.md                                  # Complete documentation & reuse guide
├── LICENSE                                    # MIT License
├── .gitignore                                 # Vivado / Python / IDE ignore rules
├── test.py                                    # Hardware UDP validation & Gigabit benchmark suite
├── image/
│   ├── hardware_benchmark_results.png         # Hardware Python stress-test & throughput output
│   ├── vivado_timing_utilization.png          # Vivado 2025 synthesis/implementation timing & LUT/FF/BRAM
│   └── vivado_power_report.png                # Vivado 2025 post-implementation power report (0.356 W)
└── vivado/
    ├── src/
    │   ├── rtl8211f_udp_core.vhd              # ★ Production reusable top-level IP core
    │   ├── rst_sync.vhd                       # Block 1: Sync reset synchronizer
    │   ├── phy_reset_ctrl.vhd                 # Block 1: RTL8211F hardware reset sequencer
    │   ├── rgmii_tx_clk_gen.vhd               # Block 1: Multi-speed TX clock enable & DDR gen
    │   ├── phy_clk_rst_top.vhd                # Block 1: Clock & reset top-level
    │   ├── mdio_master.vhd                    # Block 2: IEEE 802.3 Clause 22 MDIO master
    │   ├── phy_mdio_ctrl.vhd                  # Block 2: PHYID check, auto link/speed poll, user port
    │   ├── rgmii_tx.vhd                       # Block 3: RGMII v2.0 TX (Xilinx ODDR)
    │   ├── rgmii_rx.vhd                       # Block 3: RGMII v2.0 RX (IDDR + IDELAYE2/IDELAYCTRL)
    │   ├── rgmii_if_top.vhd                   # Block 3: RGMII PHY interface top-level
    │   ├── eth_crc32.vhd                      # Block 4: Parallel 8-bit IEEE 802.3 CRC-32
    │   ├── eth_mac_tx.vhd                     # Block 4: IEEE 802.3 TX MAC (Preamble, Pad, FCS, IFG)
    │   ├── eth_mac_rx.vhd                     # Block 4: IEEE 802.3 RX MAC (SFD, FCS check & strip)
    │   ├── eth_mac_top.vhd                    # Block 4: Ethernet MAC top-level
    │   ├── eth_axis_async_fifo.vhd            # Block 5A: Packet-mode BRAM Async CDC FIFO
    │   ├── eth_arp_ping_responder.vhd         # Block 5B: Hardware ARP & ICMP Ping responder
    │   ├── eth_udp_rx.vhd                     # Block 6A: IPv4/UDP RX parser & padding stripper
    │   ├── eth_udp_tx.vhd                     # Block 6B: IPv4/UDP TX packetizer (pipelined csum)
    │   ├── eth_axis_tx_arbiter.vhd            # Block 6C: 2-to-1 packet-atomic TX arbiter
    │   ├── eth_stage2_hw_test_top.vhd         # Bring-up Stage 2: Reset + MDIO test top
    │   ├── eth_stage3_hw_test_top.vhd         # Bring-up Stage 3: RGMII + IDELAY test top
    │   ├── eth_stage4_hw_test_top.vhd         # Bring-up Stage 4: Live CRC-32 MAC RX test top
    │   ├── eth_stage5_hw_ping_top.vhd         # Bring-up Stage 5: ARP + ICMP Ping hardware top
    │   └── eth_stage6_hw_udp_top.vhd          # Bring-up Stage 6: Full UDP Echo hardware top
    ├── sim/
    │   ├── tb_phy_clk_rst_top.vhd             # Self-checking TB: Block 1
    │   ├── tb_phy_mdio_ctrl.vhd               # Self-checking TB: Block 2 (with RTL8211F MDIO model)
    │   ├── tb_rgmii_if_top.vhd                # Self-checking TB: Block 3 (RXDLY=0 & RXDLY=1)
    │   ├── tb_eth_mac_top.vhd                 # Self-checking TB: Block 4 (CRC-32, padding, 1G/100M)
    │   ├── tb_eth_stage5_system.vhd           # Self-checking TB: Async CDC + ARP + ICMP Ping
    │   └── tb_eth_stage6_udp.vhd              # Self-checking TB: Full UDP Echo + Arbiter + ARP
    ├── constrs/
    │   └── xc7z020_rtl8211f_rgmii.xdc         # Verified Zynq-7020 pinout & RGMII/CDC timing constraints
    └── scripts/
        └── add_rtl8211f_core.tcl              # One-command Vivado Tcl source import script
```

---

## Quick-Start Reuse Guide (For Future FPGA Projects)

To drop the Ethernet + UDP core into any new Xilinx 7-Series / Zynq-7000 Vivado project, use **`rtl8211f_udp_core.vhd`** — it is completely self-contained and decouples your user UDP TX and RX streams from all PHY/MAC/ARP/Ping internals.

### Step 1: Add Core RTL Sources in Vivado

Run the included Tcl script from the Vivado Tcl Console to import all 19 core RTL files:

```tcl
source <path-to-repo>/vivado/scripts/add_rtl8211f_core.tcl
```

### Step 2: Create a Vivado Clocking Wizard (`clk_wiz_0`)

Configure an MMCM/PLL (`clk_wiz_0`) from your board oscillator with the following outputs:

| Output Port | Frequency | Phase | Purpose |
| :--- | :---: | :---: | :--- |
| `sys_clk` | `100 MHz` | `0°` | Management / MDIO / Reset sequencer (`G_SYS_CLK_FREQ_HZ`) |
| `tx_clk_125m` | `125 MHz` | `0°` | RGMII TX data + MAC + ARP/Ping + **User UDP RX/TX clock** |
| `tx_clk_125m_90` | `125 MHz` | `+90°` | RGMII TXC clock (when PHY `TXDLY = 0`; tie to `0°` if `TXDLY = 1`) |
| `ref_clk_200m` | `200 MHz` | `0°` | `IDELAYCTRL` calibration clock (needed when `G_RX_IDELAY_EN = 1`) |
| `locked` | — | — | Connect to `i_pll_locked` |

### Step 3: Instantiate `rtl8211f_udp_core`

```vhdl
u_eth_udp_core : entity work.rtl8211f_udp_core
    generic map (
        G_SYS_CLK_FREQ_HZ => 100_000_000,
        G_EXT_RST_ACTIVE  => 0,          -- 0 = Active-Low external reset, 1 = Active-High
        G_PHY_ADDR        => 0,          -- 0 = RTL8211F broadcast, or board strap 1..7

        -- Verified board RX IDELAY settings (see RGMII Delay Tuning below)
        G_RX_IDELAY_EN    => 1,
        G_RX_IDELAY_TAPS  => 18,
        G_RXC_INVERT      => 0,
        G_INST_IDELAYCTRL => 1,

        -- Industrial RX Packet Buffer: 13 -> 8 KB (holds 5+ full 1522B frames)
        G_RX_FIFO_ADDR_W  => 13,

        -- FPGA Network Identity: MAC 02:00:00:11:22:33 | IP 192.168.1.50
        G_FPGA_MAC_B0     => 16#02#, G_FPGA_MAC_B1 => 16#00#, G_FPGA_MAC_B2 => 16#00#,
        G_FPGA_MAC_B3     => 16#11#, G_FPGA_MAC_B4 => 16#22#, G_FPGA_MAC_B5 => 16#33#,
        G_FPGA_IP_B0      => 192,    G_FPGA_IP_B1  => 168,
        G_FPGA_IP_B2      => 1,      G_FPGA_IP_B3  => 50,

        -- UDP RX Port Filter (set 0 to accept ANY destination UDP port)
        G_UDP_RX_PORT     => 5000,
        G_UDP_ALLOW_BCAST => 1
    )
    port map (
        -- Clocks & Reset
        i_sys_clk        => sys_clk,
        i_tx_clk_125m    => tx_clk_125m,
        i_tx_clk_125m_90 => tx_clk_125m_90,
        i_ref_clk_200m   => ref_clk_200m,
        i_pll_locked     => pll_locked,
        i_ext_rst        => i_ext_rst_n,
        i_phy_reinit_req => '0',
        o_sys_rst        => s_sys_rst,
        o_user_rst       => s_user_rst,  -- Active-High sync reset in tx_clk_125m domain

        -- User UDP RX Interface (tx_clk_125m domain)
        m_udp_rx_tdata   => s_rx_tdata,
        m_udp_rx_tvalid  => s_rx_tvalid,
        m_udp_rx_tlast   => s_rx_tlast,
        o_rx_src_mac     => s_rx_src_mac,
        o_rx_src_ip      => s_rx_src_ip,
        o_rx_src_port    => s_rx_src_port,
        o_rx_pay_len     => s_rx_pay_len,
        o_udp_rx_done    => s_udp_rx_done,

        -- User UDP TX Interface (tx_clk_125m domain)
        i_tx_dst_mac     => s_tx_dst_mac,
        i_tx_dst_ip      => s_tx_dst_ip,
        i_tx_src_port    => x"1388",     -- Source UDP port (5000)
        i_tx_dst_port    => s_tx_dst_port,
        i_tx_pay_len     => s_tx_pay_len,-- Exact payload byte count (1..1472)
        s_udp_tx_tdata   => s_tx_tdata,
        s_udp_tx_tvalid  => s_tx_tvalid,
        s_udp_tx_tlast   => s_tx_tlast,
        s_udp_tx_tready  => s_tx_tready,
        o_udp_tx_done    => s_udp_tx_done,

        -- Optional Manual MDIO Port (tie inputs to '0' if unused)
        i_mdio_usr_req   => '0',
        i_mdio_usr_wr    => '0',
        i_mdio_usr_reg   => (others => '0'),
        i_mdio_usr_wdata => (others => '0'),
        o_mdio_usr_rdata => open,
        o_mdio_usr_busy  => open,
        o_mdio_usr_done  => open,
        o_mdio_usr_err   => open,

        -- Diagnostics
        o_phy_id_ok      => open,
        o_link_up        => o_led_link_up,
        o_link_duplex    => open,
        o_link_speed     => open,
        o_arp_reply      => open,
        o_ping_reply     => open,
        o_tx_underrun    => open,
        o_rx_clk_dbg     => open,
        o_rx_pkt_good    => open,
        o_rx_pkt_bad     => open,
        o_rx_fifo_ovf    => open,

        -- Physical RTL8211F Pins
        o_phy_rst_n      => o_phy_rst_n,
        o_phy_mdc        => o_phy_mdc,
        io_phy_mdio      => io_phy_mdio,
        o_rgmii_txc      => o_rgmii_txc,
        o_rgmii_txctl    => o_rgmii_txctl,
        o_rgmii_txd      => o_rgmii_txd,
        i_rgmii_rxc      => i_rgmii_rxc,
        i_rgmii_rxctl    => i_rgmii_rxctl,
        i_rgmii_rxd      => i_rgmii_rxd
    );
```

### User UDP Handshake Contract

- **Receiving UDP (`m_udp_rx_*`)**:
  - Outputs **pure UDP payload bytes** with the 42-byte Ethernet/IPv4/UDP header and any trailing Ethernet minimum-frame zero-padding already stripped.
  - `o_rx_src_mac`, `o_rx_src_ip`, `o_rx_src_port`, and `o_rx_pay_len` are valid throughout the payload transfer and latched until the next valid UDP packet.
  - Note: `m_udp_rx_*` does not have a `tready` backpressure input — downstream user logic should accept 1 byte/clock (or buffer into a BRAM FIFO such as `eth_axis_async_fifo`).
- **Transmitting UDP (`s_udp_tx_*`)**:
  - Assert `s_udp_tx_tvalid = '1'` with `i_tx_dst_mac`, `i_tx_dst_ip`, `i_tx_src_port`, `i_tx_dst_port`, and `i_tx_pay_len` (`1..1472` bytes) stable.
  - The core latches header metadata on entry, streams the 42-byte Ethernet/IPv4/UDP header (with pipelined IPv4 header checksum), then raises `s_udp_tx_tready = '1'` to stream the exact payload without bubbles.
  - Assert `s_udp_tx_tlast = '1'` on the final byte of the payload.

### Step 4: Constraints (`XDC`)

Add [`vivado/constrs/xc7z020_rtl8211f_rgmii.xdc`](vivado/constrs/xc7z020_rtl8211f_rgmii.xdc) to your Vivado project. It includes the verified `xc7z020clg400-1` board pin assignments, `clk_phy_rxc` 8.000 ns clock constraint, `SLEW FAST` on RGMII TX pins, asynchronous CDC clock groups, and management/LED false paths. When porting to another board, simply update the `PACKAGE_PIN` and `IOSTANDARD` entries.

---

## RGMII Delay Tuning (`TXDLY` / `RXDLY`)

Realtek RTL8211F(I) boards differ in their PCB hardware strap configuration for internal 2 ns RGMII clock delays (`TXDLY` and `RXDLY`):

| Direction | Board PHY Strap | Core Configuration |
| :--- | :--- | :--- |
| **TX** | `TXDLY = 0` (Edge-aligned, RTL8211F default) | Connect `i_tx_clk_125m_90` to **125 MHz +90°** from Clocking Wizard |
| **TX** | `TXDLY = 1` (PHY adds internal 2 ns delay) | Tie `i_tx_clk_125m_90` to the same **125 MHz 0°** clock as `i_tx_clk_125m` |
| **RX** | `RXDLY = 1` (PHY outputs center-aligned RXC) | Set `G_RX_IDELAY_EN => 0` (or fine-tune `G_RX_IDELAY_TAPS` for eye center) |
| **RX** | `RXDLY = 0` (PHY outputs edge-aligned RXC) | Set `G_RX_IDELAY_EN => 1`, `G_RX_IDELAY_TAPS => 18` (~2.0 ns @ 200 MHz refclk), sweep taps `0..31` to find center of error-free eye |

> On the verified Zynq-7020 board, **`G_RX_IDELAY_EN = 1`**, **`G_RX_IDELAY_TAPS = 18`**, **`G_RXC_INVERT = 0`** achieved zero CRC errors and 0% loss at full Gigabit line rate.

---

## Simulation Testbenches

All testbenches in [`vivado/sim/`](vivado/sim/) are **self-checking** and verify both functional correctness and cross-domain timing edge cases:

| Testbench | Scope | Key Checks |
| :--- | :--- | :--- |
| [`tb_phy_clk_rst_top.vhd`](vivado/sim/tb_phy_clk_rst_top.vhd) | Block 1 | Power-on PHY reset duration, post-reset settle delay, multi-speed `1000M/100M/10M` ODDR TXC generation |
| [`tb_phy_mdio_ctrl.vhd`](vivado/sim/tb_phy_mdio_ctrl.vhd) | Block 2 | Realistic RTL8211F MDIO slave model, `PHYID1=0x001C` / `PHYID2=0xC916`, live speed change polling, user R/W, No-ACK error |
| [`tb_rgmii_if_top.vhd`](vivado/sim/tb_rgmii_if_top.vhd) | Block 3 | Real UNISIM `ODDR`/`IDDR`/`IDELAYE2`/`IDELAYCTRL` loopback for both `RXDLY=1` and `RXDLY=0` across 1000M/100M/10M |
| [`tb_eth_mac_top.vhd`](vivado/sim/tb_eth_mac_top.vhd) | Block 4 | IEEE 802.3 CRC-32 test vector (`"123456789"` → `0xCBF43926`), auto-padding, 12B IFG, single-bit wire corruption rejection |
| [`tb_eth_stage5_system.vhd`](vivado/sim/tb_eth_stage5_system.vhd) | Blocks 1–5 | Asynchronous TX (`125.00 MHz`) vs RX (`123.46 MHz`) CDC stress test, ARP Reply, ICMP Ping Reply, bad-CRC drop |
| [`tb_eth_stage6_udp.vhd`](vivado/sim/tb_eth_stage6_udp.vhd) | Blocks 1–6 | End-to-end 1B / 11B / 100B UDP echo, padding strip, IPv4 checksum (`0xFFFF`), wrong-port rejection, ARP/UDP arbitration |

---

## Running the Hardware Verification Suite (`test.py`)

### 1. Configure Host Ethernet Adapter
Assign a static IPv4 address on the same subnet as the FPGA (`192.168.1.50/24`):
- **Host IP**: `192.168.1.10`
- **Subnet Mask**: `255.255.255.0`

### 2. Verify ARP & ICMP Ping
```powershell
ping 192.168.1.50
arp -a
```
You should see sub-millisecond ping replies and MAC `02-00-00-11-22-33` resolved in the ARP table.

### 3. Run the Python Stress & Throughput Suite
```powershell
# Default (FPGA 192.168.1.50:5000, Host 192.168.1.10)
python test.py

# Custom IP / port / burst length
python test.py --fpga-ip 192.168.1.50 --local-ip 192.168.1.10 --port 5000 --burst-count 20000
```

`test.py` executes 4 automated test stages (uses only the Python standard library — no `pip` dependencies):
1. **Boundary & Padding Strip Test**: Random payloads from `1 B` to `1472 B` (verifies exact length & zero-pad removal).
2. **RGMII DDR Worst-Case Pattern Integrity**: `0x00`, `0xFF`, `0x55`, `0xAA`, `0x55AA`, `0x00..FF` ramp, and PRNG × 50 frames each (`1472 B`).
3. **RTT Latency Distribution**: 1,000 round-trip packets reporting `min`, `median`, `p99`, and `max` latency in µs.
4. **Dual-Thread Full-Duplex Burst Throughput**: Unpaced 20,000-packet stress tests at `512 B` and `1472 B`, checking sequence numbers, bit integrity, packet loss, and full-duplex Mbps.

---

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Amirh_M.
