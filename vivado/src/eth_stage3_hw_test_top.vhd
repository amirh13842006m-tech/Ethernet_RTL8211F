--------------------------------------------------------------------------------
-- Module Name : eth_stage3_hw_test_top
-- Description : Hardware Bring-Up Top-Level integrating Blocks 1, 2, and 3
--               with full generic support for both RXDLY=1 and RXDLY=0 boards.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity eth_stage3_hw_test_top is
    generic (
        G_SYS_CLK_FREQ_HZ : positive              := 100_000_000;
        G_EXT_RST_ACTIVE  : integer range 0 to 1  := 0;  -- 0=Active-Low, 1=Active-High
        G_PHY_ADDR        : integer range 0 to 31 := 0;  -- 0=RTL8211F broadcast, or strap 1..7
        G_RX_IDELAY_EN    : integer range 0 to 1  := 1;  -- 0=Bypass (RXDLY=1), 1=Enable IDELAYE2
        G_RX_IDELAY_TAPS  : integer range 0 to 31 := 18; -- Tap value (0..31) when G_RX_IDELAY_EN=1
        G_RXC_INVERT      : integer range 0 to 1  := 0;  -- 0=Normal RXC, 1=Invert RXC at IDDR
        G_INST_IDELAYCTRL : integer range 0 to 1  := 1   -- 1=Instantiate IDELAYCTRL, 0=External
    );
    port (
        -- Clocks & Reset (from Vivado Clocking Wizard + Board Reset)
        i_sys_clk        : in    std_logic; -- e.g., 100 MHz
        -- i_tx_clk_125m    : in    std_logic; -- 125 MHz (0 deg)
        -- i_tx_clk_125m_90 : in    std_logic; -- 125 MHz (+90 deg if TXDLY=0, else tie to i_tx_clk_125m)
        -- i_ref_clk_200m   : in    std_logic; -- 200 MHz for IDELAYCTRL (tie '0' if G_RX_IDELAY_EN=0)
        -- i_pll_locked     : in    std_logic;
        -- i_ext_rst        : in    std_logic;
        -- i_btn_reinit     : in    std_logic;

        -- Physical RTL8211F Management & Reset Pins
        -- o_phy_rst_n      : out   std_logic;
        o_phy_mdc        : out   std_logic;
        io_phy_mdio      : inout std_logic;

        -- Physical RTL8211F RGMII Pins
        o_rgmii_txc      : out   std_logic;
        o_rgmii_txctl    : out   std_logic;
        o_rgmii_txd      : out   std_logic_vector(3 downto 0);
        i_rgmii_rxc      : in    std_logic;
        i_rgmii_rxctl    : in    std_logic;
        i_rgmii_rxd      : in    std_logic_vector(3 downto 0);

        -- Board Diagnostic LEDs
        -- o_led_phy_id_ok  : out   std_logic;
        o_led_link_up    : out   std_logic;
        -- o_led_speed      : out   std_logic_vector(1 downto 0);
        o_led_rx_pkt     : out   std_logic

        -- Optional Debug Outputs for Vivado ILA (clocked by o_dbg_rx_clk)
        -- o_dbg_rx_clk     : out   std_logic;
        -- o_dbg_rx_dv      : out   std_logic;
        -- o_dbg_rx_en      : out   std_logic;
        -- o_dbg_rx_er      : out   std_logic;
        -- o_dbg_rx_data    : out   std_logic_vector(7 downto 0)
    );
end entity eth_stage3_hw_test_top;

architecture rtl of eth_stage3_hw_test_top is

    signal s_sys_rst    : std_logic;
    signal sys_clk    : std_logic;
    signal tx_clk_125m    : std_logic;
    signal tx_clk_125m_90    : std_logic;
    signal ref_clk_200m    : std_logic;
    signal pll_locked   : std_logic;
    signal s_tx_rst     : std_logic;
    signal s_rx_rst     : std_logic;
    signal s_rx_clk     : std_logic;
    signal s_phy_ready  : std_logic;
    signal s_link_speed : std_logic_vector(1 downto 0);

    signal s_tx_clk_en  : std_logic;
    signal s_txc_ddr_h  : std_logic;
    signal s_txc_ddr_l  : std_logic;

    signal s_mdio_i     : std_logic;
    signal s_mdio_o     : std_logic;
    signal s_mdio_t     : std_logic;

    signal s_mac_rx_dv  : std_logic;
    signal s_mac_rx_en  : std_logic;
    signal s_mac_rx_er  : std_logic;
    signal s_mac_rx_dat : std_logic_vector(7 downto 0);

    signal r_prev_55    : std_logic := '0';
    signal r_pkt_toggle : std_logic := '0';

    -- component clk_wiz_0
    -- port(-- Clock in ports
    --     -- Clock out ports
    --     sys_clk          : out    std_logic;
    --     tx_clk_125m          : out    std_logic;
    --     tx_clk_125m_90          : out    std_logic;
    --     ref_clk_200m          : out    std_logic;
    --     -- Status and control signals
    --     locked            : out    std_logic;
    --     clk_in1           : in     std_logic
    -- );
    -- end component;

    -- COMPONENT ila_0

    -- PORT (
    --     clk : IN STD_LOGIC;

    --     probe0 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe1 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe2 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe3 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe4 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe5 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe6 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe7 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe8 : IN STD_LOGIC_VECTOR(1 DOWNTO 0); 
    --     probe9 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe10 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe11 : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe12 : IN STD_LOGIC_VECTOR(7 DOWNTO 0); 
    --     probe13 : IN STD_LOGIC_VECTOR(15 DOWNTO 0);
    --     probe14 : IN STD_LOGIC_VECTOR(15 DOWNTO 0)
    -- );
-- END COMPONENT  ;

begin


    -- your_instance_name : clk_wiz_0
    -- port map ( 
    --     -- Clock out ports  
    --     sys_clk => sys_clk,
    --     tx_clk_125m => tx_clk_125m,
    --     tx_clk_125m_90 => tx_clk_125m_90,
    --     ref_clk_200m => ref_clk_200m,
    --     -- Status and control signals                
    --     locked => pll_locked,
    --     -- Clock in ports
    --     clk_in1 => i_sys_clk
    -- );

    -- u_clk_rst : entity work.phy_clk_rst_top
    --     generic map (
    --         G_SYS_CLK_FREQ_HZ => G_SYS_CLK_FREQ_HZ,
    --         G_RST_ASSERT_US   => 15_000,
    --         G_POST_WAIT_US    => 35_000,
    --         G_EXT_RST_ACTIVE  => G_EXT_RST_ACTIVE,
    --         G_PHY_RST_ACTIVE  => 0,
    --         G_RST_SYNC_STAGES => 3,
    --         G_DEFAULT_SPEED   => 2,
    --         G_HEARTBEAT_BITS  => 25
    --     )
    --     port map (
    --         i_sys_clk          => sys_clk,
    --         i_tx_clk_125m      => tx_clk_125m,
    --         i_rx_clk           => s_rx_clk,
    --         i_ext_rst          => '1',--i_ext_rst,
    --         i_pll_locked       => pll_locked,
    --         i_phy_reinit_req   => '0',--i_btn_reinit,
    --         i_speed            => s_link_speed,
    --         o_sys_rst          => s_sys_rst,
    --         o_tx_rst           => s_tx_rst,
    --         o_rx_rst           => s_rx_rst,
    --         o_phy_rst          => open,--o_phy_rst_n,
    --         o_phy_ready        => s_phy_ready,
    --         o_tx_clk_en        => s_tx_clk_en,
    --         o_txc_ddr_h        => s_txc_ddr_h,
    --         o_txc_ddr_l        => s_txc_ddr_l,
    --         o_rx_clk_heartbeat => open
    --     );

    -- u_mdio_ctrl : entity work.phy_mdio_ctrl
    --     generic map (
    --         G_CLK_FREQ_HZ      => G_SYS_CLK_FREQ_HZ,
    --         G_MDC_FREQ_HZ      => 2_000_000,
    --         G_PHY_ADDR         => G_PHY_ADDR,
    --         G_EXPECTED_PHYID1  => 16#001C#,
    --         G_STATUS_REG_ADDR  => 26,
    --         G_POLL_ENABLE      => 1,
    --         G_POLL_INTERVAL_US => 100_000
    --     )
    --     port map (
    --         i_clk          => sys_clk,
    --         i_rst          => s_sys_rst,
    --         i_phy_ready    => s_phy_ready,
    --         i_usr_req      => '0',
    --         i_usr_wr_rd_n  => '0',
    --         i_usr_reg_addr => (others => '0'),
    --         i_usr_wdata    => (others => '0'),
    --         o_usr_rdata    => open,
    --         o_usr_busy     => open,
    --         o_usr_done     => open,
    --         o_usr_ack_err  => open,
    --         o_phy_id1      => open,
    --         o_phy_id2      => open,
    --         o_phy_id_ok    => open,--o_led_phy_id_ok,
    --         o_aneg_done    => open,
    --         o_link_up      => o_led_link_up,
    --         o_link_duplex  => open,
    --         o_link_speed   => s_link_speed,
    --         o_mdc          => o_phy_mdc,
    --         i_mdio_i       => s_mdio_i,
    --         o_mdio_o       => s_mdio_o,
    --         o_mdio_t       => s_mdio_t
    --     );

    -- u_mdio_iobuf : IOBUF
    --     port map (
    --         I  => s_mdio_o,
    --         O  => s_mdio_i,
    --         T  => s_mdio_t,
    --         IO => io_phy_mdio
    --     );

    -- u_rgmii_if : entity work.rgmii_if_top
    --     generic map (
    --         G_DEFAULT_SPEED     => 2,
    --         G_RX_IDELAY_EN      => G_RX_IDELAY_EN,
    --         G_RX_IDELAY_TAPS    => G_RX_IDELAY_TAPS,
    --         G_RXC_INVERT        => G_RXC_INVERT,
    --         G_IDELAY_REFCLK_MHZ => 200,
    --         G_INST_IDELAYCTRL   => G_INST_IDELAYCTRL
    --     )
    --     port map (
    --         i_tx_clk       => tx_clk_125m,
    --         i_tx_clk_90    => tx_clk_125m_90,
    --         i_tx_rst       => s_tx_rst,
    --         o_rx_clk       => s_rx_clk,
    --         i_rx_rst       => s_rx_rst,
    --         i_ref_clk_200m => ref_clk_200m,
    --         i_ref_rst      => s_sys_rst,
    --         o_idelay_rdy   => open,
    --         i_speed        => s_link_speed,
    --         i_tx_clk_en    => s_tx_clk_en,
    --         i_txc_ddr_h    => s_txc_ddr_h,
    --         i_txc_ddr_l    => s_txc_ddr_l,
    --         o_mac_tx_en    => open,
    --         i_mac_tx_en    => '0',
    --         i_mac_tx_er    => '0',
    --         i_mac_tx_data  => (others => '0'),
    --         o_mac_rx_dv    => s_mac_rx_dv,
    --         o_mac_rx_en    => s_mac_rx_en,
    --         o_mac_rx_er    => s_mac_rx_er,
    --         o_mac_rx_data  => s_mac_rx_dat,
    --         o_rgmii_txc    => o_rgmii_txc,
    --         o_rgmii_txctl  => o_rgmii_txctl,
    --         o_rgmii_txd    => o_rgmii_txd,
    --         i_rgmii_rxc    => i_rgmii_rxc,
    --         i_rgmii_rxctl  => i_rgmii_rxctl,
    --         i_rgmii_rxd    => i_rgmii_rxd
    --     );

    -- p_sfd_detect : process(s_rx_clk)
    -- begin
    --     if rising_edge(s_rx_clk) then
    --         if s_rx_rst = '1' then
    --             r_prev_55    <= '0';
    --             r_pkt_toggle <= '0';
    --         else
    --             if s_mac_rx_dv = '0' then
    --                 r_prev_55 <= '0';
    --             elsif (s_mac_rx_en = '1') and (s_mac_rx_er = '0') then
    --                 if (r_prev_55 = '1') and (s_mac_rx_dat = x"D5") then
    --                     r_pkt_toggle <= not r_pkt_toggle;
    --                     r_prev_55    <= '0';
    --                 elsif s_mac_rx_dat = x"55" then
    --                     r_prev_55 <= '1';
    --                 else
    --                     r_prev_55 <= '0';
    --                 end if;
    --             end if;
    --         end if;
    --     end if;
    -- end process p_sfd_detect;

    -- o_led_speed   <= s_link_speed;
    -- o_led_rx_pkt  <= r_pkt_toggle;

    -- o_dbg_rx_clk  <= s_rx_clk;
    -- o_dbg_rx_dv   <= s_mac_rx_dv;
    -- o_dbg_rx_en   <= s_mac_rx_en;
    -- o_dbg_rx_er   <= s_mac_rx_er;
    -- o_dbg_rx_data <= s_mac_rx_dat;

--     ilaa_inst : ila_0
-- PORT MAP (
-- 	clk => s_rx_clk,



-- 	probe0 => (others=>'0'), 
-- 	probe1(0) => r_pkt_toggle, 
-- 	probe2(0) => s_mac_rx_dv, 
-- 	probe3(0) => s_mac_rx_en, 
-- 	probe4(0) => s_mac_rx_er, 
-- 	probe5 => (others=>'0'), 
-- 	probe6 => (others=>'0'), 
-- 	probe7 => (others=>'0'), 
-- 	probe8 => s_link_speed, 
-- 	probe9 => (others=>'0'), 
-- 	probe10 => (others=>'0'), 
-- 	probe11 => (others=>'0'), 
-- 	probe12 => s_mac_rx_dat, 
-- 	probe13 => (others=>'0'),
-- 	probe14 => (others=>'0')
-- );


end architecture rtl;