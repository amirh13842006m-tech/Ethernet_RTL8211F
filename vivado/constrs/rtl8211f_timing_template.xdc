################################################################################
# File        : rtl8211f_timing_template.xdc
# Description : Reusable Timing & I/O Constraints Template for rtl8211f_udp_core
#               on Xilinx 7-Series / Zynq-7000 (verified on xc7z020clg400-1)
#               with Realtek RTL8211F(I) RGMII PHY.
#
# Usage:
#   1. Copy this file to your project constraints folder.
#   2. Fill in the PACKAGE_PIN and IOSTANDARD values matching your board
#      schematic (e.g., LVCMOS33 or LVCMOS25/LVCMOS18 per FPGA bank VCCO).
#   3. Adjust i_sys_clk period and Clocking Wizard net names if different.
################################################################################

# ==============================================================================
# 1. Primary Input Clocks
# ==============================================================================
# Board oscillator input (example: 50 MHz -> 20.000 ns; adjust for 100 MHz -> 10.000 ns)
# create_clock -period 20.000 -name sys_clk_in [get_ports i_sys_clk]

# RGMII RX Clock from RTL8211F PHY (125 MHz @ 1000 Mbps -> 8.000 ns)
create_clock -period 8.000 -name rgmii_rxc [get_ports i_rgmii_rxc]

# ==============================================================================
# 2. Asynchronous Clock Domain Crossings (CDC)
# ==============================================================================
# i_rgmii_rxc comes from the link partner via the RTL8211F PHY and is
# plesiochronous/asynchronous to the local FPGA TX/System MMCM clocks.
# Safe CDC is handled internally by eth_axis_async_fifo (BRAM + toggle/Gray)
# and rst_sync / 2-FF synchronizers.
set_clock_groups -asynchronous \
    -group [get_clocks rgmii_rxc] \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *clk_wiz*/*CLKOUT*}]]

# ==============================================================================
# 3. False Paths on Low-Speed / Asynchronous Management & Diagnostic I/Os
# ==============================================================================
set_false_path -to   [get_ports -quiet o_phy_rst_n]
set_false_path -to   [get_ports -quiet o_phy_mdc]
set_false_path -to   [get_ports -quiet io_phy_mdio]
set_false_path -from [get_ports -quiet io_phy_mdio]
set_false_path -to   [get_ports -quiet o_led_*]
set_false_path -from [get_ports -quiet i_ext_rst]
set_false_path -from [get_ports -quiet i_phy_reinit_req]

# ==============================================================================
# 4. RGMII Output Slew & Drive Strength (Required for Clean 125 MHz DDR Edges)
# ==============================================================================
set_property SLEW FAST [get_ports {o_rgmii_txc o_rgmii_txctl o_rgmii_txd[*]}]

# Ensure ODDR / IDDR primitives pack directly into IOBs for deterministic skew
set_property IOB TRUE [get_ports {o_rgmii_txc o_rgmii_txctl o_rgmii_txd[*]}]
set_property IOB TRUE [get_ports {i_rgmii_rxctl i_rgmii_rxd[*]}]

# ==============================================================================
# 5. Board-Specific Pin Assignments (UNCOMMENT & EDIT FOR YOUR BOARD)
# ==============================================================================
# Adjust IOSTANDARD (LVCMOS33 / LVCMOS25 / LVCMOS18) to match your FPGA I/O bank VCCO.
#
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports i_sys_clk]
#
# # RTL8211F Reset & MDIO
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports o_phy_rst_n]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports o_phy_mdc]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports io_phy_mdio]
#
# # RTL8211F RGMII TX
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports o_rgmii_txc]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports o_rgmii_txctl]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {o_rgmii_txd[0]}]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {o_rgmii_txd[1]}]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {o_rgmii_txd[2]}]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {o_rgmii_txd[3]}]
#
# # RTL8211F RGMII RX
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports i_rgmii_rxc]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports i_rgmii_rxctl]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {i_rgmii_rxd[0]}]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {i_rgmii_rxd[1]}]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {i_rgmii_rxd[2]}]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS33} [get_ports {i_rgmii_rxd[3]}]
