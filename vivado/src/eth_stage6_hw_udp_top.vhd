--------------------------------------------------------------------------------
-- Module Name : eth_stage6_hw_udp_top
-- Description : Complete Hardware Gigabit/100M/10M Ethernet + ARP + Ping +
--               UDP Echo Stack for Realtek RTL8211F on Xilinx FPGAs.
--               ZERO variables, ZERO custom functions, ZERO booleans!
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity eth_stage6_hw_udp_top is
    generic (
        G_SYS_CLK_FREQ_HZ : positive                 := 100_000_000;
        G_EXT_RST_ACTIVE  : integer range 0 to 1     := 0;
        G_PHY_ADDR        : integer range 0 to 31    := 0;

        -- Verified board RX IDELAY settings
        G_RX_IDELAY_EN    : integer range 0 to 1     := 1;
        G_RX_IDELAY_TAPS  : integer range 0 to 31    := 18;
        G_RXC_INVERT      : integer range 0 to 1     := 0;
        G_INST_IDELAYCTRL : integer range 0 to 1     := 1;

        -- FPGA MAC & IPv4 Address (Default: 02:00:00:11:22:33 / 192.168.1.50)
        G_FPGA_MAC_B0     : integer range 0 to 255   := 16#02#;
        G_FPGA_MAC_B1     : integer range 0 to 255   := 16#00#;
        G_FPGA_MAC_B2     : integer range 0 to 255   := 16#00#;
        G_FPGA_MAC_B3     : integer range 0 to 255   := 16#11#;
        G_FPGA_MAC_B4     : integer range 0 to 255   := 16#22#;
        G_FPGA_MAC_B5     : integer range 0 to 255   := 16#33#;

        G_FPGA_IP_B0      : integer range 0 to 255   := 192;
        G_FPGA_IP_B1      : integer range 0 to 255   := 168;
        G_FPGA_IP_B2      : integer range 0 to 255   := 1;
        G_FPGA_IP_B3      : integer range 0 to 255   := 50;

        G_UDP_PORT        : integer range 1 to 65535 := 5000 -- FPGA UDP Echo Port
    );
    port (
        i_sys_clk        : in    std_logic;
        -- i_tx_clk_125m    : in    std_logic;
        -- i_tx_clk_125m_90 : in    std_logic;
        -- i_ref_clk_200m   : in    std_logic;
        -- i_pll_locked     : in    std_logic;
        -- i_ext_rst        : in    std_logic;
        -- i_btn_reinit     : in    std_logic;

        -- Physical RTL8211F Pins
        -- o_phy_rst_n      : out   std_logic;
        o_phy_mdc        : out   std_logic;
        io_phy_mdio      : inout std_logic;
        o_rgmii_txc      : out   std_logic;
        o_rgmii_txctl    : out   std_logic;
        o_rgmii_txd      : out   std_logic_vector(3 downto 0);
        i_rgmii_rxc      : in    std_logic;
        i_rgmii_rxctl    : in    std_logic;
        i_rgmii_rxd      : in    std_logic_vector(3 downto 0);

        -- Diagnostic LEDs
        -- o_led_link_up    : out   std_logic; -- ON when Ethernet link is UP
        -- o_led_ping_reply : out   std_logic; -- Toggles on every ICMP Ping Reply
        o_led_udp_rx     : out   std_logic; -- Toggles on every valid UDP packet received
        o_led_udp_tx     : out   std_logic  -- Toggles on every UDP Echo packet transmitted
    );
end entity eth_stage6_hw_udp_top;

architecture rtl of eth_stage6_hw_udp_top is

    constant C_UDP_PORT_VEC : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(G_UDP_PORT, 16));

    signal sys_clk        : std_logic;
    signal tx_clk_125m    : std_logic;
    signal tx_clk_125m_90 : std_logic;
    signal ref_clk_200m   : std_logic;
    signal pll_locked     : std_logic;
    signal led_link_up    : std_logic;
    signal led_ping_reply : std_logic;
    signal s_sys_rst      : std_logic;
    signal s_tx_rst       : std_logic;
    signal s_rx_rst       : std_logic;
    signal s_rx_clk       : std_logic;
    signal s_phy_ready    : std_logic;
    signal s_link_speed   : std_logic_vector(1 downto 0);

    signal s_tx_clk_en    : std_logic;
    signal s_txc_ddr_h    : std_logic;
    signal s_txc_ddr_l    : std_logic;

    signal s_mdio_i       : std_logic;
    signal s_mdio_o       : std_logic;
    signal s_mdio_t       : std_logic;

    signal s_rgmii_tx_stb : std_logic;
    signal s_mac_tx_en    : std_logic;
    signal s_mac_tx_er    : std_logic;
    signal s_mac_tx_data  : std_logic_vector(7 downto 0);

    signal s_mac_rx_dv    : std_logic;
    signal s_mac_rx_en    : std_logic;
    signal s_mac_rx_er    : std_logic;
    signal s_mac_rx_data  : std_logic_vector(7 downto 0);

    -- RX MAC -> Async CDC FIFO -> ARP/Ping & UDP RX
    signal s_rx_tdata     : std_logic_vector(7 downto 0);
    signal s_rx_tvalid    : std_logic;
    signal s_rx_tlast     : std_logic;
    signal s_rx_tuser     : std_logic;

    signal s_fifo_tdata   : std_logic_vector(7 downto 0);
    signal s_fifo_tvalid  : std_logic;
    signal s_fifo_tlast   : std_logic;
    signal s_fifo_tready  : std_logic;
    signal s_rx_bus_fire  : std_logic;

    -- ARP/Ping TX port -> Arbiter Port 0
    signal s_arp_tx_d     : std_logic_vector(7 downto 0);
    signal s_arp_tx_v     : std_logic;
    signal s_arp_tx_l     : std_logic;
    signal s_arp_tx_r     : std_logic;

    -- UDP RX -> Echo FIFO -> UDP TX -> Arbiter Port 1
    signal s_udp_rx_d     : std_logic_vector(7 downto 0);
    signal s_udp_rx_v     : std_logic;
    signal s_udp_rx_l     : std_logic;
    signal s_udp_src_mac  : std_logic_vector(47 downto 0);
    signal s_udp_src_ip   : std_logic_vector(31 downto 0);
    signal s_udp_src_port : std_logic_vector(15 downto 0);
    signal s_udp_pay_len  : std_logic_vector(15 downto 0);

    signal s_echo_d       : std_logic_vector(7 downto 0);
    signal s_echo_v       : std_logic;
    signal s_echo_l       : std_logic;
    signal s_echo_r       : std_logic;

    signal s_udp_tx_d     : std_logic_vector(7 downto 0);
    signal s_udp_tx_v     : std_logic;
    signal s_udp_tx_l     : std_logic;
    signal s_udp_tx_r     : std_logic;

    -- Arbiter -> TX MAC
    signal s_arb_d        : std_logic_vector(7 downto 0);
    signal s_arb_v        : std_logic;
    signal s_arb_l        : std_logic;
    signal s_arb_r        : std_logic;

    signal s_ping_pulse   : std_logic;
    signal s_udp_rx_done  : std_logic;
    signal s_udp_tx_done  : std_logic;

    signal r_ping_tog     : std_logic := '0';
    signal r_udp_rx_tog   : std_logic := '0';
    signal r_udp_tx_tog   : std_logic := '0';

    COMPONENT ila_0

    PORT (
        clk : IN STD_LOGIC;

        probe0 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe1 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe2 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe3 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe4 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe5 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe6 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe7 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe8 : IN STD_LOGIC_VECTOR(1 DOWNTO 0); 
        probe9 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe10 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe11 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
        probe12 : IN STD_LOGIC_VECTOR(7 DOWNTO 0); 
        probe13 : IN STD_LOGIC_VECTOR(15 DOWNTO 0);
        probe14 : IN STD_LOGIC_VECTOR(15 DOWNTO 0)
    );
    END COMPONENT  ;

    component clk_wiz_0
    port(-- Clock in ports
        -- Clock out ports
        sys_clk          : out    std_logic;
        tx_clk_125m          : out    std_logic;
        tx_clk_125m_90          : out    std_logic;
        ref_clk_200m          : out    std_logic;
        -- Status and control signals
        locked            : out    std_logic;
        clk_in1           : in     std_logic
    );
    end component;

begin

    clk_wizard_inst : clk_wiz_0
    port map ( 
        -- Clock out ports  
        sys_clk => sys_clk,
        tx_clk_125m => tx_clk_125m,
        tx_clk_125m_90 => tx_clk_125m_90,
        ref_clk_200m => ref_clk_200m,
        -- Status and control signals                
        locked => pll_locked,
        -- Clock in ports
        clk_in1 => i_sys_clk
    );

    -- Block 1: Clock & Reset Management
    u_clk_rst : entity work.phy_clk_rst_top
        generic map (
            G_SYS_CLK_FREQ_HZ => G_SYS_CLK_FREQ_HZ,
            G_RST_ASSERT_US   => 15_000,
            G_POST_WAIT_US    => 35_000,
            G_EXT_RST_ACTIVE  => G_EXT_RST_ACTIVE,
            G_PHY_RST_ACTIVE  => 0,
            G_RST_SYNC_STAGES => 3,
            G_DEFAULT_SPEED   => 2,
            G_HEARTBEAT_BITS  => 25
        )
        port map (
            i_sys_clk => sys_clk, i_tx_clk_125m => tx_clk_125m, i_rx_clk => s_rx_clk,
            i_ext_rst => '1', i_pll_locked => pll_locked,
            i_phy_reinit_req => '0', i_speed => s_link_speed,
            o_sys_rst => s_sys_rst, o_tx_rst => s_tx_rst, o_rx_rst => s_rx_rst,
            o_phy_rst => open, o_phy_ready => s_phy_ready,
            o_tx_clk_en => s_tx_clk_en, o_txc_ddr_h => s_txc_ddr_h, o_txc_ddr_l => s_txc_ddr_l,
            o_rx_clk_heartbeat => open
        );

    -- Block 2: MDIO Master & Auto Speed Detection
    u_mdio_ctrl : entity work.phy_mdio_ctrl
        generic map (
            G_CLK_FREQ_HZ => G_SYS_CLK_FREQ_HZ, G_MDC_FREQ_HZ => 2_000_000,
            G_PHY_ADDR => G_PHY_ADDR, G_EXPECTED_PHYID1 => 16#001C#,
            G_STATUS_REG_ADDR => 26, G_POLL_ENABLE => 1, G_POLL_INTERVAL_US => 100_000
        )
        port map (
            i_clk => sys_clk, i_rst => s_sys_rst, i_phy_ready => s_phy_ready,
            i_usr_req => '0', i_usr_wr_rd_n => '0', i_usr_reg_addr => (others => '0'), i_usr_wdata => (others => '0'),
            o_usr_rdata => open, o_usr_busy => open, o_usr_done => open, o_usr_ack_err => open,
            o_phy_id1 => open, o_phy_id2 => open, o_phy_id_ok => open, o_aneg_done => open,
            o_link_up => led_link_up, o_link_duplex => open, o_link_speed => s_link_speed,
            o_mdc => o_phy_mdc, i_mdio_i => s_mdio_i, o_mdio_o => s_mdio_o, o_mdio_t => s_mdio_t
        );

    u_mdio_iobuf : IOBUF
        port map (I => s_mdio_o, O => s_mdio_i, T => s_mdio_t, IO => io_phy_mdio);

    -- Block 3: RGMII Physical Layer
    u_rgmii_if : entity work.rgmii_if_top
        generic map (
            G_DEFAULT_SPEED => 2, G_RX_IDELAY_EN => G_RX_IDELAY_EN, G_RX_IDELAY_TAPS => G_RX_IDELAY_TAPS,
            G_RXC_INVERT => G_RXC_INVERT, G_IDELAY_REFCLK_MHZ => 200, G_INST_IDELAYCTRL => G_INST_IDELAYCTRL
        )
        port map (
            i_tx_clk => tx_clk_125m, i_tx_clk_90 => tx_clk_125m_90, i_tx_rst => s_tx_rst,
            o_rx_clk => s_rx_clk, i_rx_rst => s_rx_rst,
            i_ref_clk_200m => ref_clk_200m, i_ref_rst => s_sys_rst, o_idelay_rdy => open,
            i_speed => s_link_speed, i_tx_clk_en => s_tx_clk_en,
            i_txc_ddr_h => s_txc_ddr_h, i_txc_ddr_l => s_txc_ddr_l,
            o_mac_tx_en => s_rgmii_tx_stb, i_mac_tx_en => s_mac_tx_en, i_mac_tx_er => s_mac_tx_er, i_mac_tx_data => s_mac_tx_data,
            o_mac_rx_dv => s_mac_rx_dv, o_mac_rx_en => s_mac_rx_en, o_mac_rx_er => s_mac_rx_er, o_mac_rx_data => s_mac_rx_data,
            o_rgmii_txc => o_rgmii_txc, o_rgmii_txctl => o_rgmii_txctl, o_rgmii_txd => o_rgmii_txd,
            i_rgmii_rxc => i_rgmii_rxc, i_rgmii_rxctl => i_rgmii_rxctl, i_rgmii_rxd => i_rgmii_rxd
        );

    -- Block 4: Ethernet MAC (TX + RX + CRC-32)
    u_eth_mac : entity work.eth_mac_top
        generic map (G_MIN_PAYLOAD_BYTES => 60, G_MAX_FRAME_BYTES => 1522, G_IFG_BYTES => 12)
        port map (
            i_tx_clk => tx_clk_125m, i_tx_rst => s_tx_rst,
            i_rx_clk => s_rx_clk, i_rx_rst => s_rx_rst,
            s_axis_tdata => s_arb_d, s_axis_tvalid => s_arb_v, s_axis_tlast => s_arb_l, s_axis_tready => s_arb_r,
            m_axis_tdata => s_rx_tdata, m_axis_tvalid => s_rx_tvalid, m_axis_tlast => s_rx_tlast, m_axis_tuser => s_rx_tuser,
            i_mac_tx_en => s_rgmii_tx_stb, o_mac_tx_en => s_mac_tx_en, o_mac_tx_er => s_mac_tx_er, o_mac_tx_data => s_mac_tx_data,
            i_mac_rx_dv => s_mac_rx_dv, i_mac_rx_en => s_mac_rx_en, i_mac_rx_er => s_mac_rx_er, i_mac_rx_data => s_mac_rx_data,
            o_tx_pkt_done => open, o_tx_underrun => open, o_rx_pkt_good => open, o_rx_pkt_bad => open
        );

    -- Block 5A: RX Packet-Mode Async CDC FIFO (s_rx_clk -> i_tx_clk_125m)
    u_rx_cdc_fifo : entity work.eth_axis_async_fifo
        generic map (G_ADDR_WIDTH => 11)
        port map (
            i_wr_clk => s_rx_clk, i_wr_rst => s_rx_rst,
            s_axis_tdata => s_rx_tdata, s_axis_tvalid => s_rx_tvalid, s_axis_tlast => s_rx_tlast, s_axis_tuser => s_rx_tuser,
            o_wr_drop_ovf => open,
            i_rd_clk => tx_clk_125m, i_rd_rst => s_tx_rst,
            m_axis_tdata => s_fifo_tdata, m_axis_tvalid => s_fifo_tvalid, m_axis_tlast => s_fifo_tlast, m_axis_tready => s_fifo_tready
        );

    s_rx_bus_fire <= s_fifo_tvalid and s_fifo_tready;

    -- Block 5B: ARP & ICMP Ping Responder (Arbiter Port 0)
    u_arp_ping : entity work.eth_arp_ping_responder
        generic map (
            G_FPGA_MAC_B0 => G_FPGA_MAC_B0, G_FPGA_MAC_B1 => G_FPGA_MAC_B1, G_FPGA_MAC_B2 => G_FPGA_MAC_B2,
            G_FPGA_MAC_B3 => G_FPGA_MAC_B3, G_FPGA_MAC_B4 => G_FPGA_MAC_B4, G_FPGA_MAC_B5 => G_FPGA_MAC_B5,
            G_FPGA_IP_B0  => G_FPGA_IP_B0,  G_FPGA_IP_B1  => G_FPGA_IP_B1,
            G_FPGA_IP_B2  => G_FPGA_IP_B2,  G_FPGA_IP_B3  => G_FPGA_IP_B3,
            G_BUF_ADDR_W  => 11
        )
        port map (
            i_clk => tx_clk_125m, i_rst => s_tx_rst,
            s_axis_tdata => s_fifo_tdata, s_axis_tvalid => s_fifo_tvalid, s_axis_tlast => s_fifo_tlast, s_axis_tready => s_fifo_tready,
            m_axis_tdata => s_arp_tx_d, m_axis_tvalid => s_arp_tx_v, m_axis_tlast => s_arp_tx_l, m_axis_tready => s_arp_tx_r,
            o_arp_reply => open, o_ping_reply => s_ping_pulse
        );

    -- Block 6A: Hardware UDP Receiver (Port G_UDP_PORT)
    u_udp_rx : entity work.eth_udp_rx
        generic map (
            G_FPGA_MAC_B0 => G_FPGA_MAC_B0, G_FPGA_MAC_B1 => G_FPGA_MAC_B1, G_FPGA_MAC_B2 => G_FPGA_MAC_B2,
            G_FPGA_MAC_B3 => G_FPGA_MAC_B3, G_FPGA_MAC_B4 => G_FPGA_MAC_B4, G_FPGA_MAC_B5 => G_FPGA_MAC_B5,
            G_FPGA_IP_B0  => G_FPGA_IP_B0,  G_FPGA_IP_B1  => G_FPGA_IP_B1,
            G_FPGA_IP_B2  => G_FPGA_IP_B2,  G_FPGA_IP_B3  => G_FPGA_IP_B3,
            G_UDP_RX_PORT => G_UDP_PORT,    G_ALLOW_BCAST => 1
        )
        port map (
            i_clk => tx_clk_125m, i_rst => s_tx_rst,
            s_axis_tdata => s_fifo_tdata, s_axis_tvalid => s_rx_bus_fire, s_axis_tlast => s_fifo_tlast,
            m_udp_tdata => s_udp_rx_d, m_udp_tvalid => s_udp_rx_v, m_udp_tlast => s_udp_rx_l,
            o_rx_src_mac => s_udp_src_mac, o_rx_src_ip => s_udp_src_ip,
            o_rx_src_port => s_udp_src_port, o_rx_pay_len => s_udp_pay_len,
            o_udp_rx_done => s_udp_rx_done
        );

    -- UDP Payload Echo Buffer (reuses our BRAM packet FIFO; replace with your ADC/DSP logic later!)
    u_udp_echo_fifo : entity work.eth_axis_async_fifo
        generic map (G_ADDR_WIDTH => 11)
        port map (
            i_wr_clk => tx_clk_125m, i_wr_rst => s_tx_rst,
            s_axis_tdata => s_udp_rx_d, s_axis_tvalid => s_udp_rx_v, s_axis_tlast => s_udp_rx_l, s_axis_tuser => '0',
            o_wr_drop_ovf => open,
            i_rd_clk => tx_clk_125m, i_rd_rst => s_tx_rst,
            m_axis_tdata => s_echo_d, m_axis_tvalid => s_echo_v, m_axis_tlast => s_echo_l, m_axis_tready => s_echo_r
        );

    -- Block 6B: Hardware UDP Transmitter (Arbiter Port 1)
    u_udp_tx : entity work.eth_udp_tx
        generic map (
            G_FPGA_MAC_B0 => G_FPGA_MAC_B0, G_FPGA_MAC_B1 => G_FPGA_MAC_B1, G_FPGA_MAC_B2 => G_FPGA_MAC_B2,
            G_FPGA_MAC_B3 => G_FPGA_MAC_B3, G_FPGA_MAC_B4 => G_FPGA_MAC_B4, G_FPGA_MAC_B5 => G_FPGA_MAC_B5,
            G_FPGA_IP_B0  => G_FPGA_IP_B0,  G_FPGA_IP_B1  => G_FPGA_IP_B1,
            G_FPGA_IP_B2  => G_FPGA_IP_B2,  G_FPGA_IP_B3  => G_FPGA_IP_B3
        )
        port map (
            i_clk => tx_clk_125m, i_rst => s_tx_rst,
            i_dst_mac => s_udp_src_mac, i_dst_ip => s_udp_src_ip,
            i_src_port => C_UDP_PORT_VEC, i_dst_port => s_udp_src_port,
            i_payload_len => s_udp_pay_len,
            s_udp_tdata => s_echo_d, s_udp_tvalid => s_echo_v, s_udp_tlast => s_echo_l, s_udp_tready => s_echo_r,
            m_axis_tdata => s_udp_tx_d, m_axis_tvalid => s_udp_tx_v, m_axis_tlast => s_udp_tx_l, m_axis_tready => s_udp_tx_r,
            o_udp_tx_done => s_udp_tx_done
        );

    -- Block 6C: 2-to-1 Packet TX Arbiter (Port 0 = ARP/Ping, Port 1 = UDP TX)
    u_tx_arb : entity work.eth_axis_tx_arbiter
        port map (
            i_clk => tx_clk_125m, i_rst => s_tx_rst,
            s0_axis_tdata => s_arp_tx_d, s0_axis_tvalid => s_arp_tx_v, s0_axis_tlast => s_arp_tx_l, s0_axis_tready => s_arp_tx_r,
            s1_axis_tdata => s_udp_tx_d, s1_axis_tvalid => s_udp_tx_v, s1_axis_tlast => s_udp_tx_l, s1_axis_tready => s_udp_tx_r,
            m_axis_tdata => s_arb_d, m_axis_tvalid => s_arb_v, m_axis_tlast => s_arb_l, m_axis_tready => s_arb_r
        );

    -- Diagnostic LED Toggles (clock-only sensitivity, zero variables)
    p_leds : process(tx_clk_125m)
    begin
        if rising_edge(tx_clk_125m) then
            if s_tx_rst = '1' then
                r_ping_tog   <= '0';
                r_udp_rx_tog <= '0';
                r_udp_tx_tog <= '0';
            else
                if s_ping_pulse = '1' then
                    r_ping_tog <= not r_ping_tog;
                end if;
                if s_udp_rx_done = '1' then
                    r_udp_rx_tog <= not r_udp_rx_tog;
                end if;
                if s_udp_tx_done = '1' then
                    r_udp_tx_tog <= not r_udp_tx_tog;
                end if;
            end if;
        end if;
    end process p_leds;

    -- o_led_ping_reply <= r_ping_tog;
    o_led_udp_rx     <= r_udp_rx_tog;
    o_led_udp_tx     <= r_udp_tx_tog;

    ilaa_inst : ila_0
    PORT MAP (
	clk => s_rx_clk,

	probe0(0) => led_link_up, 
	probe1(0) => r_ping_tog, 
	probe2(0) => s_rx_tuser, 
	probe3(0) => s_udp_tx_v, 
	probe4(0) => s_arp_tx_v, 
	probe5(0) => s_fifo_tvalid, 
	probe6(0) => s_fifo_tready, 
	probe7(0) => '0', 
	probe8 => s_link_speed, 
	probe9 => (others=>'0'), 
	probe10 => (others=>'0'), 
	probe11 => (others=>'0'), 
	probe12 => s_udp_tx_d, 
	probe13 => X"00" & s_arp_tx_d,
	probe14 => X"00" & s_echo_d
);

end architecture rtl;