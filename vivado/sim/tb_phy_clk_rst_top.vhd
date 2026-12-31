--------------------------------------------------------------------------------
-- Module Name : tb_phy_clk_rst_top
-- Description : Self-checking testbench for Block 1 (phy_clk_rst_top).
--               Includes glitch-free Xilinx SAME_EDGE ODDR model and timeouts.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_phy_clk_rst_top is
end entity tb_phy_clk_rst_top;

architecture sim of tb_phy_clk_rst_top is

    constant C_SYS_CLK_PERIOD : time := 10 ns; -- 100 MHz
    constant C_TX_CLK_PERIOD  : time := 8 ns;  -- 125 MHz
    constant C_RX_CLK_PERIOD  : time := 8 ns;  -- 125 MHz (simulated PHY RXC)

    -- Shortened timings for fast simulation (exact cycle verification)
    constant C_SIM_ASSERT_US  : positive := 2; -- 2 us = 200 cycles @ 100 MHz
    constant C_SIM_WAIT_US    : positive := 3; -- 3 us = 300 cycles @ 100 MHz

    signal s_sim_done         : std_logic := '0';

    signal s_sys_clk          : std_logic := '0';
    signal s_tx_clk_125m      : std_logic := '0';
    signal s_rx_clk           : std_logic := '0';
    signal s_ext_rst          : std_logic := '0';
    signal s_pll_locked       : std_logic := '0';
    signal s_phy_reinit_req   : std_logic := '0';
    signal s_speed            : std_logic_vector(1 downto 0) := "10";

    signal s_sys_rst          : std_logic;
    signal s_tx_rst           : std_logic;
    signal s_rx_rst           : std_logic;
    signal s_phy_rst_n        : std_logic;
    signal s_phy_ready        : std_logic;
    signal s_tx_clk_en        : std_logic;
    signal s_txc_ddr_h        : std_logic;
    signal s_txc_ddr_l        : std_logic;
    signal s_rx_clk_heartbeat : std_logic;

    signal s_rgmii_txc        : std_logic := '0';

begin

    p_sys_clk : process
    begin
        while s_sim_done = '0' loop
            s_sys_clk <= '0';
            wait for C_SYS_CLK_PERIOD / 2;
            s_sys_clk <= '1';
            wait for C_SYS_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_sys_clk;

    p_tx_clk : process
    begin
        while s_sim_done = '0' loop
            s_tx_clk_125m <= '0';
            wait for C_TX_CLK_PERIOD / 2;
            s_tx_clk_125m <= '1';
            wait for C_TX_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_tx_clk;

    -- PHY RXC toggles when PHY is released from hardware reset
    p_rx_clk : process
    begin
        while s_sim_done = '0' loop
            if s_phy_rst_n = '1' then
                s_rx_clk <= '0';
                wait for C_RX_CLK_PERIOD / 2;
                s_rx_clk <= '1';
                wait for C_RX_CLK_PERIOD / 2;
            else
                s_rx_clk <= '0';
                wait for C_RX_CLK_PERIOD;
            end if;
        end loop;
        wait;
    end process p_rx_clk;

    u_dut : entity work.phy_clk_rst_top
        generic map (
            G_SYS_CLK_FREQ_HZ => 100_000_000,
            G_RST_ASSERT_US   => C_SIM_ASSERT_US,
            G_POST_WAIT_US    => C_SIM_WAIT_US,
            G_EXT_RST_ACTIVE  => 0, -- Active-Low external reset
            G_PHY_RST_ACTIVE  => 0, -- Active-Low PHYRSTB
            G_RST_SYNC_STAGES => 3,
            G_DEFAULT_SPEED   => 2, -- 1000 Mbps
            G_HEARTBEAT_BITS  => 4
        )
        port map (
            i_sys_clk          => s_sys_clk,
            i_tx_clk_125m      => s_tx_clk_125m,
            i_rx_clk           => s_rx_clk,
            i_ext_rst          => s_ext_rst,
            i_pll_locked       => s_pll_locked,
            i_phy_reinit_req   => s_phy_reinit_req,
            i_speed            => s_speed,
            o_sys_rst          => s_sys_rst,
            o_tx_rst           => s_tx_rst,
            o_rx_rst           => s_rx_rst,
            o_phy_rst          => s_phy_rst_n,
            o_phy_ready        => s_phy_ready,
            o_tx_clk_en        => s_tx_clk_en,
            o_txc_ddr_h        => s_txc_ddr_h,
            o_txc_ddr_l        => s_txc_ddr_l,
            o_rx_clk_heartbeat => s_rx_clk_heartbeat
        );

    -- Exact glitch-free behavioral model of Xilinx ODDR (DDR_CLK_EDGE = "SAME_EDGE")
    p_oddr_model : process(s_tx_clk_125m)
        variable v_d2_latched : std_logic := '0';
    begin
        if rising_edge(s_tx_clk_125m) then
            s_rgmii_txc  <= s_txc_ddr_h;
            v_d2_latched := s_txc_ddr_l;
        elsif falling_edge(s_tx_clk_125m) then
            s_rgmii_txc  <= v_d2_latched;
        end if;
    end process p_oddr_model;

    p_stim : process
        variable v_t1      : time;
        variable v_t2      : time;
        variable v_t3      : time;
        variable v_t_rise1 : time;
        variable v_t_fall1 : time;
        variable v_t_rise2 : time;
    begin
        ------------------------------------------------------------------------
        -- TEST 1: Power-on Reset & Post-Reset Settling Timing
        ------------------------------------------------------------------------
        report "=== TEST 1: Power-on Reset Sequence ===" severity note;
        s_ext_rst    <= '0'; -- Active-Low reset asserted
        s_pll_locked <= '0';
        wait for 100 ns;

        assert s_sys_rst = '1' and s_tx_rst = '1' and s_rx_rst = '1' and
               s_phy_rst_n = '0' and s_phy_ready = '0'
            report "FAIL: Outputs not in safe reset state during power-on!" severity failure;

        -- Release external reset while PLL is still unlocked -> must remain in reset
        s_ext_rst <= '1';
        wait for 100 ns;
        assert s_sys_rst = '1' and s_phy_rst_n = '0'
            report "FAIL: Reset released while PLL was still unlocked!" severity failure;

        -- PLL locks -> synchronize reset release and start PHY reset timer
        s_pll_locked <= '1';
        wait until s_sys_rst = '0' for 200 ns;
        assert s_sys_rst = '0' report "FAIL: Timeout waiting for s_sys_rst = 0" severity failure;
        v_t1 := now;

        wait until s_phy_rst_n = '1' for 5 us;
        assert s_phy_rst_n = '1' report "FAIL: Timeout waiting for s_phy_rst_n = 1" severity failure;
        v_t2 := now;
        assert (v_t2 - v_t1) = (C_SIM_ASSERT_US * 1 us)
            report "FAIL: PHYRSTB assert time mismatch! Measured=" & time'image(v_t2 - v_t1)
            severity failure;
        assert s_phy_ready = '0' and s_rx_rst = '1'
            report "FAIL: phy_ready or rx_rst released too early!" severity failure;

        wait until s_phy_ready = '1' for 5 us;
        assert s_phy_ready = '1' report "FAIL: Timeout waiting for s_phy_ready = 1" severity failure;
        v_t3 := now;
        assert (v_t3 - v_t2) = (C_SIM_WAIT_US * 1 us)
            report "FAIL: Post-reset wait time mismatch! Measured=" & time'image(v_t3 - v_t2)
            severity failure;

        wait until s_rx_rst = '0' for 200 ns;
        assert s_rx_rst = '0'
            report "FAIL: o_rx_rst did not release after PHY ready!" severity failure;
        report "PASS [TEST 1]: Reset assert & post-wait timings exact!" severity note;

        ------------------------------------------------------------------------
        -- TEST 2: Manual / Software PHY Re-Reset Request
        ------------------------------------------------------------------------
        report "=== TEST 2: Manual PHY Re-Reset Request ===" severity note;
        wait until rising_edge(s_sys_clk);
        s_phy_reinit_req <= '1';
        wait for 50 ns;
        s_phy_reinit_req <= '0';

        wait until s_phy_rst_n = '0' for 200 ns;
        assert s_phy_rst_n = '0' and s_phy_ready = '0'
            report "FAIL: Manual re-init did not assert PHYRSTB low!" severity failure;

        wait until s_phy_rst_n = '1' for 5 us;
        assert s_phy_rst_n = '1' report "FAIL: Timeout waiting for s_phy_rst_n = 1 (Test 2)" severity failure;
        v_t2 := now;

        -- Confirm RX reset re-asserts during post-reset wait once RXC resumes
        wait for 100 ns;
        assert s_rx_rst = '1'
            report "FAIL: o_rx_rst did not re-assert during PHY post-reset wait!" severity failure;

        wait until s_phy_ready = '1' for 5 us;
        assert s_phy_ready = '1' report "FAIL: Timeout waiting for s_phy_ready = 1 (Test 2)" severity failure;
        v_t3 := now;
        assert (v_t3 - v_t2) = (C_SIM_WAIT_US * 1 us)
            report "FAIL: Re-init post-reset wait mismatch!" severity failure;

        wait until s_rx_rst = '0' for 200 ns;
        assert s_rx_rst = '0'
            report "FAIL: o_rx_rst did not release after manual re-init!" severity failure;
        report "PASS [TEST 2]: Manual re-reset completed cleanly!" severity note;

        ------------------------------------------------------------------------
        -- TEST 3: PLL Unlock Fault & Synchronous Recovery
        ------------------------------------------------------------------------
        report "=== TEST 3: PLL Unlock Recovery ===" severity note;
        s_pll_locked <= '0';
        wait for 100 ns;
        assert s_sys_rst = '1' and s_tx_rst = '1' and
               s_phy_rst_n = '0' and s_phy_ready = '0'
            report "FAIL: PLL unlock did not assert synchronous resets!" severity failure;

        s_pll_locked <= '1';
        wait until s_phy_ready = '1' for 10 us;
        assert s_phy_ready = '1' report "FAIL: Timeout waiting for s_phy_ready = 1 (Test 3)" severity failure;
        wait until s_rx_rst = '0' for 200 ns;
        assert s_rx_rst = '0'
            report "FAIL: Recovery after PLL unlock failed!" severity failure;
        report "PASS [TEST 3]: PLL unlock recovery passed!" severity note;

        ------------------------------------------------------------------------
        -- TEST 4A: 1000 Mbps -> 125 MHz (Period = 8 ns, High = 4 ns)
        ------------------------------------------------------------------------
        report "=== TEST 4: Multi-Speed RGMII TXC Verification ===" severity note;
        s_speed <= "10";
        wait for 100 ns;
        wait until rising_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '1'
            report "FAIL [1000M]: Timeout waiting for TXC rising edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_rise1 := now;
        wait until falling_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '0'
            report "FAIL [1000M]: Timeout waiting for TXC falling edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_fall1 := now;
        wait until rising_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '1'
            report "FAIL [1000M]: Timeout waiting for 2nd TXC rising edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_rise2 := now;
        assert (v_t_rise2 - v_t_rise1) = 8 ns and (v_t_fall1 - v_t_rise1) = 4 ns
            report "FAIL [1000M]: Period=" & time'image(v_t_rise2 - v_t_rise1) &
                   " High=" & time'image(v_t_fall1 - v_t_rise1) severity failure;
        report "PASS [1000Mbps / 125MHz]: Period=8 ns, High=4 ns" severity note;

        ------------------------------------------------------------------------
        -- TEST 4B: 100 Mbps -> 25 MHz (Period = 40 ns, High = 20 ns)
        ------------------------------------------------------------------------
        s_speed <= "01";
        wait for 200 ns;
        wait until rising_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '1'
            report "FAIL [100M]: Timeout waiting for TXC rising edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_rise1 := now;
        wait until falling_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '0'
            report "FAIL [100M]: Timeout waiting for TXC falling edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_fall1 := now;
        wait until rising_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '1'
            report "FAIL [100M]: Timeout waiting for 2nd TXC rising edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_rise2 := now;
        assert (v_t_rise2 - v_t_rise1) = 40 ns and (v_t_fall1 - v_t_rise1) = 20 ns
            report "FAIL [100M]: Period=" & time'image(v_t_rise2 - v_t_rise1) &
                   " High=" & time'image(v_t_fall1 - v_t_rise1) severity failure;
        report "PASS [100Mbps / 25MHz]: Period=40 ns, High=20 ns" severity note;

        ------------------------------------------------------------------------
        -- TEST 4C: 10 Mbps -> 2.5 MHz (Period = 400 ns, High = 200 ns)
        ------------------------------------------------------------------------
        s_speed <= "00";
        wait for 200 ns;
        wait until rising_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '1'
            report "FAIL [10M]: Timeout waiting for TXC rising edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_rise1 := now;
        wait until falling_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '0'
            report "FAIL [10M]: Timeout waiting for TXC falling edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_fall1 := now;
        wait until rising_edge(s_rgmii_txc) for 2 us;
        assert s_rgmii_txc = '1'
            report "FAIL [10M]: Timeout waiting for 2nd TXC rising edge! Val=" & std_logic'image(s_rgmii_txc)
            severity failure;
        v_t_rise2 := now;
        assert (v_t_rise2 - v_t_rise1) = 400 ns and (v_t_fall1 - v_t_rise1) = 200 ns
            report "FAIL [10M]: Period=" & time'image(v_t_rise2 - v_t_rise1) &
                   " High=" & time'image(v_t_fall1 - v_t_rise1) severity failure;
        report "PASS [10Mbps / 2.5MHz]: Period=400 ns, High=200 ns" severity note;

        report "=========================================================" severity note;
        report "ALL BLOCK 1 TESTS PASSED SUCCESSFULLY!" severity note;
        report "=========================================================" severity note;

        s_sim_done <= '1';
        wait;
    end process p_stim;

end architecture sim;