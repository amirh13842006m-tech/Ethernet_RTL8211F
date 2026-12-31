################################################################################
# File        : add_rtl8211f_core.tcl
# Description : Adds all 19 reusable pure-RTL VHDL sources of rtl8211f_udp_core
#               to the currently open Vivado project.
#
# Usage (from Vivado Tcl Console):
#   source <path-to-repo>/vivado/scripts/add_rtl8211f_core.tcl
################################################################################

set script_dir [file dirname [file normalize [info script]]]
set src_dir    [file normalize [file join $script_dir ".." "src"]]

set core_files [list \
    "rst_sync.vhd" \
    "phy_reset_ctrl.vhd" \
    "rgmii_tx_clk_gen.vhd" \
    "phy_clk_rst_top.vhd" \
    "mdio_master.vhd" \
    "phy_mdio_ctrl.vhd" \
    "rgmii_tx.vhd" \
    "rgmii_rx.vhd" \
    "rgmii_if_top.vhd" \
    "eth_crc32.vhd" \
    "eth_mac_tx.vhd" \
    "eth_mac_rx.vhd" \
    "eth_mac_top.vhd" \
    "eth_axis_async_fifo.vhd" \
    "eth_arp_ping_responder.vhd" \
    "eth_udp_rx.vhd" \
    "eth_udp_tx.vhd" \
    "eth_axis_tx_arbiter.vhd" \
    "rtl8211f_udp_core.vhd" \
]

set full_paths [list]
foreach f $core_files {
    lappend full_paths [file join $src_dir $f]
}

add_files -norecurse $full_paths
update_compile_order -fileset sources_1

puts "INFO: Added [llength $full_paths] RTL8211F Gigabit Ethernet UDP Core files from $src_dir"
