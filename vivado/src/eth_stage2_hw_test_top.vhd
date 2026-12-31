--------------------------------------------------------------------------------
-- Module Name : eth_stage2_hw_test_top
-- Description : Hardware Bring-Up Top-Level combining Block 1 (Reset/Clock)
--               and Block 2 (MDIO/PHY Monitor) with Xilinx IOBUF primitive.
--               Connect i_sys_clk, i_tx_clk_125m, and i_pll_locked from
--               Vivado Clocking Wizard, and map outputs to RTL8211F & LEDs.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

entity eth_stage2_hw_test_top is
    generic (
        G_SYS_CLK_FREQ_HZ : positive              := 50_000_000; -- Clocking Wizard sys_clk (Hz)
        G_EXT_RST_ACTIVE  : integer range 0 to 1  := 0;           -- Board reset button: 0=Active-Low, 1=Active-High
        G_PHY_ADDR        : integer range 0 to 31 := 0            -- 0 = RTL8211F broadcast, or exact strap addr (1..7)
    );
    port (
        -- Clocks & Reset (from Clocking Wizard + Board Reset Button)
         i_sys_clk       : in    std_logic;
        -- i_tx_clk_125m   : in    std_logic;
        -- i_pll_locked    : in    std_logic;
        -- i_ext_rst       : in    std_logic;
    --    i_btn_reinit    : in    std_logic; -- Optional pushbutton to re-reset PHY (tie '0' if unused)

        -- Physical RTL8211F Pins
        i_phy_rxc       : in    std_logic; -- RTL8211F Pin 27 (RXC)
    --    o_phy_rst_n     : out   std_logic; -- RTL8211F Pin 12 (PHYRSTB)
        o_phy_mdc       : out   std_logic; -- RTL8211F Pin 13 (MDC)
        io_phy_mdio     : inout std_logic; -- RTL8211F Pin 14 (MDIO)

        -- Diagnostic Board LEDs (or Vivado ILA probes)
        -- o_led_phy_ready : out   std_logic; -- ON ~50ms after power-up (Block 1 OK)
        -- o_led_phy_id_ok : out   std_logic; -- ON when MDIO reads 0x001C from RTL8211F (Block 2 OK!)
        o_led_link_up   : out   std_logic; -- ON when Ethernet cable is plugged & link is UP
        -- o_led_speed     : out   std_logic_vector(1 downto 0); -- "00"=10M, "01"=100M, "10"=1000M
        o_led_rxc_hb    : out   std_logic  -- Blinks when RTL8211F RXC clock is running
    );
end entity eth_stage2_hw_test_top;

architecture rtl of eth_stage2_hw_test_top is

    signal s_sys_rst    : std_logic;
    signal s_tx_rst     : std_logic;
    signal s_rx_rst     : std_logic;
    signal s_phy_ready  : std_logic;
    signal s_link_speed : std_logic_vector(1 downto 0);

    signal s_tx_clk_en  : std_logic;
    signal s_txc_ddr_h  : std_logic;
    signal s_txc_ddr_l  : std_logic;

    signal sys_clk  : std_logic;
    signal tx_clk_125m  : std_logic;
    signal pll_locked  : std_logic;

    signal s_mdio_i     : std_logic;
    signal s_mdio_o     : std_logic;
    signal s_mdio_t     : std_logic;

    signal s_phy_id1    : std_logic_vector(15 downto 0);
    signal s_phy_id2    : std_logic_vector(15 downto 0);
    signal s_aneg_done  : std_logic;
    signal s_link_duplex: std_logic;

    component clk_wiz_0
    port
    (
    clk_out1          : out    std_logic;
    clk_out2          : out    std_logic;
    locked            : out    std_logic;

    clk_in1           : in     std_logic
    );
    end component;

    -- COMPONENT ila_0
    -- PORT (
    --     clk : IN STD_LOGIC;



    --     probe0  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe1  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe2  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe3  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe4  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe5  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe6  : IN STD_LOGIC_VECTOR(0 DOWNTO 0); 
    --     probe7  : IN STD_LOGIC_VECTOR(0 DOWNTO 0);
    --     probe8  : IN STD_LOGIC_VECTOR(1 DOWNTO 0);
    --     probe9  : IN STD_LOGIC_VECTOR(15 DOWNTO 0);
    --     probe10 : IN STD_LOGIC_VECTOR(15 DOWNTO 0)
    -- );
    -- END COMPONENT  ;

begin

    clk_wiz_inst : clk_wiz_0
    port map ( 
    -- Clock out ports  
    clk_out1 => sys_clk,
    clk_out2 => tx_clk_125m,
    -- Status and control signals                
    locked => pll_locked,
    -- Clock in ports
    clk_in1 => i_sys_clk
    );

    -- Block 1: Clock & Reset Management
    -- u_clk_rst : entity work.phy_clk_rst_top
    --     generic map (
    --         G_SYS_CLK_FREQ_HZ => G_SYS_CLK_FREQ_HZ,
    --         G_RST_ASSERT_US   => 15_000, -- 15 ms (>= 10 ms RTL8211F min)
    --         G_POST_WAIT_US    => 35_000, -- 35 ms (>= 30 ms RTL8211F min)
    --         G_EXT_RST_ACTIVE  => G_EXT_RST_ACTIVE,
    --         G_PHY_RST_ACTIVE  => 0,      -- PHYRSTB is Active-Low
    --         G_RST_SYNC_STAGES => 3,
    --         G_DEFAULT_SPEED   => 2,      -- 1000M default
    --         G_HEARTBEAT_BITS  => 25
    --     )
    --     port map (
    --         i_sys_clk          => sys_clk,
    --         i_tx_clk_125m      => tx_clk_125m,
    --         i_rx_clk           => i_phy_rxc,
    --         i_ext_rst          => '1',
    --         i_pll_locked       => pll_locked,
    --         i_phy_reinit_req   => '0',--i_btn_reinit,
    --         i_speed            => s_link_speed, -- Auto-fed from Block 2!
    --         o_sys_rst          => s_sys_rst,
    --         o_tx_rst           => s_tx_rst,
    --         o_rx_rst           => s_rx_rst,
    --         o_phy_rst          => open,--o_phy_rst_n,
    --         o_phy_ready        => s_phy_ready,
    --         o_tx_clk_en        => s_tx_clk_en,
    --         o_txc_ddr_h        => s_txc_ddr_h,
    --         o_txc_ddr_l        => s_txc_ddr_l,
    --         o_rx_clk_heartbeat => o_led_rxc_hb
    --     );

    -- Block 2: MDIO Master & RTL8211F Status Controller
    -- u_mdio_ctrl : entity work.phy_mdio_ctrl
    --     generic map (
    --         G_CLK_FREQ_HZ      => G_SYS_CLK_FREQ_HZ,
    --         G_MDC_FREQ_HZ      => 2_000_000, -- 2 MHz MDC
    --         G_PHY_ADDR         => G_PHY_ADDR,
    --         G_EXPECTED_PHYID1  => 16#001C#,  -- Realtek OUI
    --         G_STATUS_REG_ADDR  => 26,        -- RTL8211F PHYSR (0x1A)
    --         G_POLL_ENABLE      => 1,
    --         G_POLL_INTERVAL_US => 100_000    -- Poll every 100 ms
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
    --         o_phy_id1      => s_phy_id1,
    --         o_phy_id2      => s_phy_id2,
    --         o_phy_id_ok    => open,
    --         o_aneg_done    => s_aneg_done,
    --         o_link_up      => o_led_link_up,
    --         o_link_duplex  => s_link_duplex,
    --         o_link_speed   => s_link_speed,
    --         o_mdc          => o_phy_mdc,
    --         i_mdio_i       => s_mdio_i,
    --         o_mdio_o       => s_mdio_o,
    --         o_mdio_t       => s_mdio_t
    --     );

    -- Xilinx Hardware Bidirectional I/O Buffer for MDIO Pin
    -- u_mdio_iobuf : IOBUF
    --     port map (
    --         I  => s_mdio_o,
    --         O  => s_mdio_i,
    --         T  => s_mdio_t,
    --         IO => io_phy_mdio
    --     );

    -- o_led_phy_ready <= s_phy_ready;
    -- o_led_speed     <= s_link_speed;

--     your_instance_name : ila_0
-- PORT MAP (
-- 	clk => sys_clk,



-- 	probe0(0) => s_link_duplex, 
-- 	probe1(0) => s_aneg_done, 
-- 	probe2(0) => s_sys_rst, 
-- 	probe3(0) => s_mdio_o, 
-- 	probe4(0) => s_tx_clk_en, 
-- 	probe5(0) => '0', 
-- 	probe6(0) => '0', 
-- 	probe7(0) => s_mdio_i,
-- 	probe8    => s_link_speed,
--     probe9    => s_phy_id1,
--     probe10   => s_phy_id2
-- );

end architecture rtl;