--------------------------------------------------------------------------------
-- Module Name : tb_rgmii_if_top
-- Description : Self-checking RGMII Loopback testbench verifying BOTH board
--               RXDLY configurations using real Xilinx UNISIM primitives:
--                 - DUT_A (RXDLY=1, center-aligned): Bypass IDELAYE2 (1000M, ER, 100M, 10M)
--                 - DUT_B (RXDLY=0, edge-aligned)  : Active IDELAYE2 (18 taps) +
--                   IDELAYCTRL @ 200 MHz + RXC_INVERT=1 (1000M & 100M)
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_rgmii_if_top is
end entity tb_rgmii_if_top;

architecture sim of tb_rgmii_if_top is

    constant C_CLK_125M_PERIOD : time := 8 ns; -- 125 MHz
    constant C_CLK_200M_PERIOD : time := 5 ns; -- 200 MHz (IDELAYCTRL REFCLK)
    constant C_FRAME_LEN       : positive := 16;

    type t_byte_array is array (0 to C_FRAME_LEN - 1) of std_logic_vector(7 downto 0);
    constant C_TEST_FRAME : t_byte_array := (
        0  => x"55", 1  => x"55", 2  => x"55", 3  => x"55",
        4  => x"55", 5  => x"55", 6  => x"55", 7  => x"D5",
        8  => x"FF", 9  => x"12", 10 => x"34", 11 => x"56",
        12 => x"78", 13 => x"9A", 14 => x"BC", 15 => x"DE"
    );

    signal s_sim_done       : std_logic := '0';
    signal s_tx_clk_0       : std_logic := '0';
    signal s_tx_clk_90      : std_logic := '0';
    signal s_ref_clk_200m   : std_logic := '0';
    signal s_tx_rst         : std_logic := '1';
    signal s_rx_rst         : std_logic := '1';
    signal s_ref_rst        : std_logic := '1';
    signal s_speed          : std_logic_vector(1 downto 0) := "10";

    -- Block 1 TX clock generator outputs
    signal s_tx_clk_en      : std_logic;
    signal s_txc_ddr_h      : std_logic;
    signal s_txc_ddr_l      : std_logic;

    -- Shared MAC TX stimulus signals
    signal s_mac_tx_en_a    : std_logic;
    signal s_mac_tx_en_b    : std_logic;
    signal s_tx_en          : std_logic := '0';
    signal s_tx_er          : std_logic := '0';
    signal s_tx_data        : std_logic_vector(7 downto 0) := (others => '0');

    -- DUT_A (RXDLY=1, center-aligned, IDELAY bypassed)
    signal s_rx_clk_a       : std_logic;
    signal s_rx_dv_a        : std_logic;
    signal s_rx_en_a        : std_logic;
    signal s_rx_er_a        : std_logic;
    signal s_rx_data_a      : std_logic_vector(7 downto 0);
    signal s_rgmii_txc_a    : std_logic;
    signal s_rgmii_txctl_a  : std_logic;
    signal s_rgmii_txd_a    : std_logic_vector(3 downto 0);

    -- DUT_B (RXDLY=0, edge-aligned, IDELAYE2 18 taps + IDELAYCTRL + RXC_INVERT=1)
    signal s_rx_clk_b       : std_logic;
    signal s_idelay_rdy_b   : std_logic;
    signal s_rx_dv_b        : std_logic;
    signal s_rx_en_b        : std_logic;
    signal s_rx_er_b        : std_logic;
    signal s_rx_data_b      : std_logic_vector(7 downto 0);
    signal s_rgmii_txc_b    : std_logic;
    signal s_rgmii_txctl_b  : std_logic;
    signal s_rgmii_txd_b    : std_logic_vector(3 downto 0);

    -- RX capture scoreboards
    signal s_cap_clr        : std_logic := '0';
    signal s_cap_done_a     : std_logic := '0';
    signal s_cap_cnt_a      : integer   := 0;
    signal s_cap_buf_a      : t_byte_array := (others => (others => '0'));
    signal s_cap_err_a      : std_logic_vector(0 to C_FRAME_LEN - 1) := (others => '0');

    signal s_cap_done_b     : std_logic := '0';
    signal s_cap_cnt_b      : integer   := 0;
    signal s_cap_buf_b      : t_byte_array := (others => (others => '0'));
    signal s_cap_err_b      : std_logic_vector(0 to C_FRAME_LEN - 1) := (others => '0');

begin

    -- 125 MHz 0 deg clock
    p_clk_125 : process
    begin
        while s_sim_done = '0' loop
            s_tx_clk_0 <= '0';
            wait for C_CLK_125M_PERIOD / 2;
            s_tx_clk_0 <= '1';
            wait for C_CLK_125M_PERIOD / 2;
        end loop;
        wait;
    end process p_clk_125;

    -- 125 MHz +90 deg shifted clock (+2 ns)
    s_tx_clk_90 <= transport s_tx_clk_0 after 2 ns;

    -- 200 MHz reference clock for IDELAYCTRL
    p_clk_200 : process
    begin
        while s_sim_done = '0' loop
            s_ref_clk_200m <= '0';
            wait for C_CLK_200M_PERIOD / 2;
            s_ref_clk_200m <= '1';
            wait for C_CLK_200M_PERIOD / 2;
        end loop;
        wait;
    end process p_clk_200;

    -- Block 1 TX Clock Generator
    u_tx_clk_gen : entity work.rgmii_tx_clk_gen
        generic map (
            G_DEFAULT_SPEED => 2
        )
        port map (
            i_tx_clk_125m => s_tx_clk_0,
            i_tx_rst      => s_tx_rst,
            i_speed       => s_speed,
            o_tx_clk_en   => s_tx_clk_en,
            o_txc_ddr_h   => s_txc_ddr_h,
            o_txc_ddr_l   => s_txc_ddr_l
        );

    -- DUT_A: Center-aligned RX (simulates RXDLY = 1, IDELAY bypassed)
    u_dut_rxdly1 : entity work.rgmii_if_top
        generic map (
            G_DEFAULT_SPEED     => 2,
            G_RX_IDELAY_EN      => 0,
            G_RX_IDELAY_TAPS    => 0,
            G_RXC_INVERT        => 0,
            G_IDELAY_REFCLK_MHZ => 200,
            G_INST_IDELAYCTRL   => 0
        )
        port map (
            i_tx_clk       => s_tx_clk_0,
            i_tx_clk_90    => s_tx_clk_90, -- +2 ns center-aligned TXC -> RXC
            i_tx_rst       => s_tx_rst,
            o_rx_clk       => s_rx_clk_a,
            i_rx_rst       => s_rx_rst,
            i_ref_clk_200m => '0',
            i_ref_rst      => '0',
            o_idelay_rdy   => open,
            i_speed        => s_speed,
            i_tx_clk_en    => s_tx_clk_en,
            i_txc_ddr_h    => s_txc_ddr_h,
            i_txc_ddr_l    => s_txc_ddr_l,
            o_mac_tx_en    => s_mac_tx_en_a,
            i_mac_tx_en    => s_tx_en,
            i_mac_tx_er    => s_tx_er,
            i_mac_tx_data  => s_tx_data,
            o_mac_rx_dv    => s_rx_dv_a,
            o_mac_rx_en    => s_rx_en_a,
            o_mac_rx_er    => s_rx_er_a,
            o_mac_rx_data  => s_rx_data_a,
            o_rgmii_txc    => s_rgmii_txc_a,
            o_rgmii_txctl  => s_rgmii_txctl_a,
            o_rgmii_txd    => s_rgmii_txd_a,
            i_rgmii_rxc    => s_rgmii_txc_a,
            i_rgmii_rxctl  => s_rgmii_txctl_a,
            i_rgmii_rxd    => s_rgmii_txd_a
        );

    -- DUT_B: Edge-aligned RX (simulates RXDLY = 0 -> 0 ns skew TXC->RXC compensated by IDELAYE2 + RXC_INVERT=1!)
    u_dut_rxdly0 : entity work.rgmii_if_top
        generic map (
            G_DEFAULT_SPEED     => 2,
            G_RX_IDELAY_EN      => 1,   -- Real Xilinx IDELAYE2 enabled!
            G_RX_IDELAY_TAPS    => 18,  -- ~2.0 ns delay @ 200 MHz
            G_RXC_INVERT        => 1,   -- Shift capture edge to dead-center of delayed data eye!
            G_IDELAY_REFCLK_MHZ => 200,
            G_INST_IDELAYCTRL   => 1
        )
        port map (
            i_tx_clk       => s_tx_clk_0,
            i_tx_clk_90    => s_tx_clk_0, -- 0 deg EDGE-ALIGNED TXC -> simulates RXDLY = 0!
            i_tx_rst       => s_tx_rst,
            o_rx_clk       => s_rx_clk_b,
            i_rx_rst       => s_rx_rst,
            i_ref_clk_200m => s_ref_clk_200m,
            i_ref_rst      => s_ref_rst,
            o_idelay_rdy   => s_idelay_rdy_b,
            i_speed        => s_speed,
            i_tx_clk_en    => s_tx_clk_en,
            i_txc_ddr_h    => s_txc_ddr_h,
            i_txc_ddr_l    => s_txc_ddr_l,
            o_mac_tx_en    => s_mac_tx_en_b,
            i_mac_tx_en    => s_tx_en,
            i_mac_tx_er    => s_tx_er,
            i_mac_tx_data  => s_tx_data,
            o_mac_rx_dv    => s_rx_dv_b,
            o_mac_rx_en    => s_rx_en_b,
            o_mac_rx_er    => s_rx_er_b,
            o_mac_rx_data  => s_rx_data_b,
            o_rgmii_txc    => s_rgmii_txc_b,
            o_rgmii_txctl  => s_rgmii_txctl_b,
            o_rgmii_txd    => s_rgmii_txd_b,
            i_rgmii_rxc    => s_rgmii_txc_b,
            i_rgmii_rxctl  => s_rgmii_txctl_b,
            i_rgmii_rxd    => s_rgmii_txd_b
        );

    -- Scoreboard A (RXDLY = 1)
    p_cap_a : process(s_rx_clk_a)
        variable v_prev_dv : std_logic := '0';
        variable v_cnt     : integer   := 0;
    begin
        if rising_edge(s_rx_clk_a) then
            if (s_rx_rst = '1') or (s_cap_clr = '1') then
                v_prev_dv    := '0';
                v_cnt        := 0;
                s_cap_cnt_a  <= 0;
                s_cap_done_a <= '0';
                s_cap_buf_a  <= (others => (others => '0'));
                s_cap_err_a  <= (others => '0');
            else
                if (s_rx_dv_a = '1') and (s_rx_en_a = '1') then
                    if v_cnt < C_FRAME_LEN then
                        s_cap_buf_a(v_cnt) <= s_rx_data_a;
                        s_cap_err_a(v_cnt) <= s_rx_er_a;
                    end if;
                    v_cnt := v_cnt + 1;
                    s_cap_cnt_a <= v_cnt;
                end if;
                if (v_prev_dv = '1') and (s_rx_dv_a = '0') then
                    s_cap_done_a <= '1';
                end if;
                v_prev_dv := s_rx_dv_a;
            end if;
        end if;
    end process p_cap_a;

    -- Scoreboard B (RXDLY = 0 with IDELAYE2)
    p_cap_b : process(s_rx_clk_b)
        variable v_prev_dv : std_logic := '0';
        variable v_cnt     : integer   := 0;
    begin
        if rising_edge(s_rx_clk_b) then
            if (s_rx_rst = '1') or (s_cap_clr = '1') then
                v_prev_dv    := '0';
                v_cnt        := 0;
                s_cap_cnt_b  <= 0;
                s_cap_done_b <= '0';
                s_cap_buf_b  <= (others => (others => '0'));
                s_cap_err_b  <= (others => '0');
            else
                if (s_rx_dv_b = '1') and (s_rx_en_b = '1') then
                    if v_cnt < C_FRAME_LEN then
                        s_cap_buf_b(v_cnt) <= s_rx_data_b;
                        s_cap_err_b(v_cnt) <= s_rx_er_b;
                    end if;
                    v_cnt := v_cnt + 1;
                    s_cap_cnt_b <= v_cnt;
                end if;
                if (v_prev_dv = '1') and (s_rx_dv_b = '0') then
                    s_cap_done_b <= '1';
                end if;
                v_prev_dv := s_rx_dv_b;
            end if;
        end if;
    end process p_cap_b;

    -- Automated Stimulus & Dual-DUT Verification
    p_stim : process
    begin
        -- Hold resets beyond Xilinx UNISIM 100 ns GSR and IDELAYCTRL 52 ns min reset
        s_tx_rst  <= '1';
        s_rx_rst  <= '1';
        s_ref_rst <= '1';
        s_speed   <= "10";
        wait for 250 ns;

        s_ref_rst <= '0';
        s_tx_rst  <= '0';
        wait for 100 ns;
        s_rx_rst  <= '0';

        -- Wait for IDELAYCTRL calibration (~3.2 us in UNISIM)
        report "Waiting for Xilinx IDELAYCTRL calibration..." severity note;
        wait until s_idelay_rdy_b = '1' for 10 us;
        assert s_idelay_rdy_b = '1'
            report "FAIL: IDELAYCTRL did not assert RDY!" severity failure;
        report "PASS: IDELAYCTRL calibrated (o_idelay_rdy = 1)!" severity note;

        ------------------------------------------------------------------------
        -- TEST 1: 1000 Mbps BOTH RXDLY=1 (Bypass) AND RXDLY=0 (IDELAYE2)
        ------------------------------------------------------------------------
        report "=== TEST 1: 1000 Mbps Loopback (RXDLY=1 & RXDLY=0 IDELAYE2) ===" severity note;
        s_cap_clr <= '1';
        wait for 50 ns;
        s_cap_clr <= '0';
        wait for 50 ns;

        for idx in 0 to C_FRAME_LEN - 1 loop
            s_tx_en   <= '1';
            s_tx_er   <= '0';
            s_tx_data <= C_TEST_FRAME(idx);
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_mac_tx_en_a = '1';
            end loop;
        end loop;
        s_tx_en   <= '0';
        s_tx_er   <= '0';
        s_tx_data <= x"00";

        wait until (s_cap_done_a = '1') and (s_cap_done_b = '1') for 5 us;
        assert s_cap_done_a = '1' and s_cap_cnt_a = C_FRAME_LEN
            report "FAIL [TEST 1 - RXDLY=1]: Frame count mismatch! Cnt=" & integer'image(s_cap_cnt_a) severity failure;
        assert s_cap_done_b = '1' and s_cap_cnt_b = C_FRAME_LEN
            report "FAIL [TEST 1 - RXDLY=0]: Frame count mismatch! Cnt=" & integer'image(s_cap_cnt_b) severity failure;
        for idx in 0 to C_FRAME_LEN - 1 loop
            assert s_cap_buf_a(idx) = C_TEST_FRAME(idx) and s_cap_err_a(idx) = '0'
                report "FAIL [TEST 1 - RXDLY=1]: Byte mismatch at " & integer'image(idx) severity failure;
            assert s_cap_buf_b(idx) = C_TEST_FRAME(idx) and s_cap_err_b(idx) = '0'
                report "FAIL [TEST 1 - RXDLY=0]: Byte mismatch at " & integer'image(idx) severity failure;
        end loop;
        report "PASS [TEST 1]: 1000 Mbps exact bit-for-bit on BOTH RXDLY=1 and RXDLY=0!" severity note;

        ------------------------------------------------------------------------
        -- TEST 2: 1000 Mbps TX_ER -> RX_ER Propagation on Byte 10 (Both DUTs)
        ------------------------------------------------------------------------
        report "=== TEST 2: 1000 Mbps TX_ER -> RX_ER Propagation ===" severity note;
        s_cap_clr <= '1';
        wait for 50 ns;
        s_cap_clr <= '0';
        wait for 50 ns;

        for idx in 0 to C_FRAME_LEN - 1 loop
            s_tx_en   <= '1';
            if idx = 10 then
                s_tx_er <= '1';
            else
                s_tx_er <= '0';
            end if;
            s_tx_data <= C_TEST_FRAME(idx);
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_mac_tx_en_a = '1';
            end loop;
        end loop;
        s_tx_en   <= '0';
        s_tx_er   <= '0';
        s_tx_data <= x"00";

        wait until (s_cap_done_a = '1') and (s_cap_done_b = '1') for 5 us;
        for idx in 0 to C_FRAME_LEN - 1 loop
            if idx = 10 then
                assert s_cap_err_a(idx) = '1' and s_cap_err_b(idx) = '1'
                    report "FAIL [TEST 2]: Expected RX_ER=1 on byte 10!" severity failure;
            else
                assert s_cap_err_a(idx) = '0' and s_cap_err_b(idx) = '0'
                    report "FAIL [TEST 2]: Unexpected RX_ER at byte " & integer'image(idx) severity failure;
            end if;
        end loop;
        report "PASS [TEST 2]: TX_ER -> RX_ER exact on BOTH RXDLY=1 and RXDLY=0!" severity note;

        ------------------------------------------------------------------------
        -- TEST 3: 100 Mbps Loopback (BOTH RXDLY=1 AND RXDLY=0 IDELAYE2)
        ------------------------------------------------------------------------
        report "=== TEST 3: 100 Mbps Loopback (RXDLY=1 & RXDLY=0 IDELAYE2) ===" severity note;
        s_speed <= "01";
        wait for 500 ns;
        s_cap_clr <= '1';
        wait for 200 ns;
        s_cap_clr <= '0';
        wait for 200 ns;

        for idx in 0 to C_FRAME_LEN - 1 loop
            s_tx_en   <= '1';
            s_tx_er   <= '0';
            s_tx_data <= C_TEST_FRAME(idx);
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_mac_tx_en_a = '1';
            end loop;
        end loop;
        s_tx_en   <= '0';
        s_tx_er   <= '0';
        s_tx_data <= x"00";

        wait until (s_cap_done_a = '1') and (s_cap_done_b = '1') for 10 us;
        assert s_cap_done_a = '1' and s_cap_cnt_a = C_FRAME_LEN and
               s_cap_done_b = '1' and s_cap_cnt_b = C_FRAME_LEN
            report "FAIL [TEST 3]: 100M frame count mismatch!" severity failure;
        for idx in 0 to C_FRAME_LEN - 1 loop
            assert s_cap_buf_a(idx) = C_TEST_FRAME(idx) and s_cap_buf_b(idx) = C_TEST_FRAME(idx)
                report "FAIL [TEST 3]: 100M byte mismatch at " & integer'image(idx) severity failure;
        end loop;
        report "PASS [TEST 3]: 100 Mbps exact bit-for-bit on BOTH RXDLY=1 and RXDLY=0!" severity note;

        ------------------------------------------------------------------------
        -- TEST 4: 10 Mbps Loopback (BOTH RXDLY=1 AND RXDLY=0 IDELAYE2)
        ------------------------------------------------------------------------
        report "=== TEST 4: 10 Mbps Loopback (RXDLY=1 & RXDLY=0 IDELAYE2) ===" severity note;
        s_speed <= "00";
        wait for 3 us;
        s_cap_clr <= '1';
        wait for 1 us;
        s_cap_clr <= '0';
        wait for 1 us;

        for idx in 0 to C_FRAME_LEN - 1 loop
            s_tx_en   <= '1';
            s_tx_er   <= '0';
            s_tx_data <= C_TEST_FRAME(idx);
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_mac_tx_en_a = '1';
            end loop;
        end loop;
        s_tx_en   <= '0';
        s_tx_er   <= '0';
        s_tx_data <= x"00";

        wait until (s_cap_done_a = '1') and (s_cap_done_b = '1') for 30 us;
        assert s_cap_done_a = '1' and s_cap_cnt_a = C_FRAME_LEN and
               s_cap_done_b = '1' and s_cap_cnt_b = C_FRAME_LEN
            report "FAIL [TEST 4]: 10M frame count mismatch!" severity failure;
        for idx in 0 to C_FRAME_LEN - 1 loop
            assert s_cap_buf_a(idx) = C_TEST_FRAME(idx) and s_cap_buf_b(idx) = C_TEST_FRAME(idx)
                report "FAIL [TEST 4]: 10M byte mismatch at " & integer'image(idx) severity failure;
        end loop;
        report "PASS [TEST 4]: 10 Mbps exact bit-for-bit on BOTH RXDLY=1 and RXDLY=0!" severity note;

        report "=========================================================" severity note;
        report "ALL BLOCK 3 TESTS (RXDLY=1 & RXDLY=0) PASSED SUCCESSFULLY!" severity note;
        report "=========================================================" severity note;

        s_sim_done <= '1';
        wait;
    end process p_stim;

end architecture sim;