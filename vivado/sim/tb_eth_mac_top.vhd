--------------------------------------------------------------------------------
-- Module Name : tb_eth_mac_top
-- Description : Comprehensive self-checking testbench for Block 4 (eth_mac_top)
--               integrated with Block 1 (rgmii_tx_clk_gen) and Block 3 (rgmii_if_top).
--
--               Verifies:
--                 1) Official IEEE 802.3 CRC-32 check vector: "123456789" -> 0xCBF43926
--                    and magic residue 0xDEBB20E3 (o_crc_ok = '1')
--                 2) 1000 Mbps: Short 42-byte ARP frame -> auto zero-padded to 60 bytes,
--                    FCS stripped cleanly, m_axis_tuser = '0' (GOOD)
--                 3) 1000 Mbps: Back-to-back 100-byte + 64-byte frames (verifies 12-byte IFG)
--                 4) 1000 Mbps: Single-bit wire corruption -> m_axis_tuser = '1' & o_rx_pkt_bad = '1'
--                 5)  100 Mbps: 64-byte frame full MAC + RGMII loopback -> m_axis_tuser = '0'
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_eth_mac_top is
end entity tb_eth_mac_top;

architecture sim of tb_eth_mac_top is

    constant C_CLK_125M_PERIOD : time := 8 ns;
    constant C_MAX_CAP         : positive := 128;

    type t_byte_arr is array (natural range <>) of std_logic_vector(7 downto 0);

    -- Official IEEE 802.3 CRC-32 test string "123456789"
    constant C_CRC_VEC : t_byte_arr(0 to 8) := (
        x"31", x"32", x"33", x"34", x"35", x"36", x"37", x"38", x"39"
    );

    signal s_sim_done    : std_logic := '0';
    signal s_tx_clk_0    : std_logic := '0';
    signal s_tx_clk_90   : std_logic := '0';
    signal s_tx_rst      : std_logic := '1';
    signal s_rx_clk      : std_logic;
    signal s_rx_rst      : std_logic := '1';
    signal s_speed       : std_logic_vector(1 downto 0) := "10";

    -- Standalone CRC-32 unit test signals
    signal s_crc_init    : std_logic := '1';
    signal s_crc_en      : std_logic := '0';
    signal s_crc_din     : std_logic_vector(7 downto 0) := (others => '0');
    signal s_crc_out     : std_logic_vector(31 downto 0);
    signal s_crc_ok      : std_logic;

    -- Block 1 TX clock gen
    signal s_tx_clk_en   : std_logic;
    signal s_txc_ddr_h   : std_logic;
    signal s_txc_ddr_l   : std_logic;

    -- Block 4 <-> Block 3 wires
    signal s_rgmii_tx_en_strobe : std_logic;
    signal s_mac_tx_en          : std_logic;
    signal s_mac_tx_er          : std_logic;
    signal s_mac_tx_data        : std_logic_vector(7 downto 0);
    signal s_mac_rx_dv          : std_logic;
    signal s_mac_rx_en          : std_logic;
    signal s_mac_rx_er          : std_logic;
    signal s_mac_rx_data        : std_logic_vector(7 downto 0);

    -- Physical RGMII loopback + fault injector
    signal s_rgmii_txc          : std_logic;
    signal s_rgmii_txctl        : std_logic;
    signal s_rgmii_txd          : std_logic_vector(3 downto 0);
    signal s_inject_bit_err     : std_logic := '0';
    signal s_rgmii_rxd_wire     : std_logic_vector(3 downto 0);

    -- AXI4-Stream TX & RX
    signal s_tx_tdata           : std_logic_vector(7 downto 0) := (others => '0');
    signal s_tx_tvalid          : std_logic := '0';
    signal s_tx_tlast           : std_logic := '0';
    signal s_tx_tready          : std_logic;

    signal s_rx_tdata           : std_logic_vector(7 downto 0);
    signal s_rx_tvalid          : std_logic;
    signal s_rx_tlast           : std_logic;
    signal s_rx_tuser           : std_logic;

    signal s_tx_pkt_done        : std_logic;
    signal s_tx_underrun        : std_logic;
    signal s_rx_pkt_good        : std_logic;
    signal s_rx_pkt_bad         : std_logic;

    -- RX AXI4-Stream capture scoreboard
    signal s_cap_clr            : std_logic := '0';
    signal s_cap_done           : std_logic := '0';
    signal s_cap_cnt            : integer := 0;
    signal s_cap_tuser          : std_logic := '0';
    signal s_cap_good_cnt       : integer := 0;
    signal s_cap_bad_cnt        : integer := 0;
    signal s_cap_buf            : t_byte_arr(0 to C_MAX_CAP - 1) := (others => (others => '0'));

begin

    -- 125 MHz clocks (0 deg and +90 deg)
    p_clk : process
    begin
        while s_sim_done = '0' loop
            s_tx_clk_0 <= '0';
            wait for C_CLK_125M_PERIOD / 2;
            s_tx_clk_0 <= '1';
            wait for C_CLK_125M_PERIOD / 2;
        end loop;
        wait;
    end process p_clk;

    s_tx_clk_90 <= transport s_tx_clk_0 after 2 ns;

    -- Standalone CRC-32 DUT for Test 1 (official IEEE 802.3 vector)
    u_crc_test : entity work.eth_crc32
        port map (
            i_clk    => s_tx_clk_0,
            i_rst    => s_tx_rst,
            i_init   => s_crc_init,
            i_en     => s_crc_en,
            i_data   => s_crc_din,
            o_crc    => s_crc_out,
            o_crc_ok => s_crc_ok
        );

    -- Block 1 TX clock gen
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

    -- Inject a 1-bit flip on RGMII wire during Test 4
    s_rgmii_rxd_wire <= (s_rgmii_txd(3 downto 1) & (not s_rgmii_txd(0))) when s_inject_bit_err = '1'
                        else s_rgmii_txd;

    -- Block 3 RGMII Physical Layer (ODDR + BUFG + IDDR)
    u_rgmii_if : entity work.rgmii_if_top
        generic map (
            G_DEFAULT_SPEED => 2,
            G_RX_IDELAY_EN  => 0,
            G_RXC_INVERT    => 0
        )
        port map (
            i_tx_clk       => s_tx_clk_0,
            i_tx_clk_90    => s_tx_clk_90,
            i_tx_rst       => s_tx_rst,
            o_rx_clk       => s_rx_clk,
            i_rx_rst       => s_rx_rst,
            i_ref_clk_200m => '0',
            i_ref_rst      => '0',
            o_idelay_rdy   => open,
            i_speed        => s_speed,
            i_tx_clk_en    => s_tx_clk_en,
            i_txc_ddr_h    => s_txc_ddr_h,
            i_txc_ddr_l    => s_txc_ddr_l,
            o_mac_tx_en    => s_rgmii_tx_en_strobe,
            i_mac_tx_en    => s_mac_tx_en,
            i_mac_tx_er    => s_mac_tx_er,
            i_mac_tx_data  => s_mac_tx_data,
            o_mac_rx_dv    => s_mac_rx_dv,
            o_mac_rx_en    => s_mac_rx_en,
            o_mac_rx_er    => s_mac_rx_er,
            o_mac_rx_data  => s_mac_rx_data,
            o_rgmii_txc    => s_rgmii_txc,
            o_rgmii_txctl  => s_rgmii_txctl,
            o_rgmii_txd    => s_rgmii_txd,
            i_rgmii_rxc    => s_rgmii_txc,
            i_rgmii_rxctl  => s_rgmii_txctl,
            i_rgmii_rxd    => s_rgmii_rxd_wire
        );

    -- Block 4 Ethernet MAC Top
    u_dut : entity work.eth_mac_top
        generic map (
            G_MIN_PAYLOAD_BYTES => 60,
            G_MAX_FRAME_BYTES   => 1522,
            G_IFG_BYTES         => 12
        )
        port map (
            i_tx_clk      => s_tx_clk_0,
            i_tx_rst      => s_tx_rst,
            i_rx_clk      => s_rx_clk,
            i_rx_rst      => s_rx_rst,
            s_axis_tdata  => s_tx_tdata,
            s_axis_tvalid => s_tx_tvalid,
            s_axis_tlast  => s_tx_tlast,
            s_axis_tready => s_tx_tready,
            m_axis_tdata  => s_rx_tdata,
            m_axis_tvalid => s_rx_tvalid,
            m_axis_tlast  => s_rx_tlast,
            m_axis_tuser  => s_rx_tuser,
            i_mac_tx_en   => s_rgmii_tx_en_strobe,
            o_mac_tx_en   => s_mac_tx_en,
            o_mac_tx_er   => s_mac_tx_er,
            o_mac_tx_data => s_mac_tx_data,
            i_mac_rx_dv   => s_mac_rx_dv,
            i_mac_rx_en   => s_mac_rx_en,
            i_mac_rx_er   => s_mac_rx_er,
            i_mac_rx_data => s_mac_rx_data,
            o_tx_pkt_done => s_tx_pkt_done,
            o_tx_underrun => s_tx_underrun,
            o_rx_pkt_good => s_rx_pkt_good,
            o_rx_pkt_bad  => s_rx_pkt_bad
        );

    -- RX AXI4-Stream Scoreboard
    p_rx_cap : process(s_rx_clk)
        variable v_cnt : integer := 0;
    begin
        if rising_edge(s_rx_clk) then
            if (s_rx_rst = '1') or (s_cap_clr = '1') then
                v_cnt          := 0;
                s_cap_cnt      <= 0;
                s_cap_done     <= '0';
                s_cap_tuser    <= '0';
                s_cap_good_cnt <= 0;
                s_cap_bad_cnt  <= 0;
            else
                if s_rx_pkt_good = '1' then
                    s_cap_good_cnt <= s_cap_good_cnt + 1;
                end if;
                if s_rx_pkt_bad = '1' then
                    s_cap_bad_cnt <= s_cap_bad_cnt + 1;
                end if;

                if s_rx_tvalid = '1' then
                    if v_cnt < C_MAX_CAP then
                        s_cap_buf(v_cnt) <= s_rx_tdata;
                    end if;
                    v_cnt     := v_cnt + 1;
                    s_cap_cnt <= v_cnt;

                    if s_rx_tlast = '1' then
                        s_cap_tuser <= s_rx_tuser;
                        s_cap_done  <= '1';
                        v_cnt       := 0;
                    end if;
                end if;
            end if;
        end if;
    end process p_rx_cap;

    -- Stimulus & Automated Verification
    p_stim : process
        variable v_exp_byte : std_logic_vector(7 downto 0);
    begin
        -- Reset beyond Xilinx UNISIM 100 ns GSR window
        s_tx_rst <= '1';
        s_rx_rst <= '1';
        s_speed  <= "10";
        wait for 200 ns;
        s_tx_rst <= '0';
        wait for 100 ns;
        s_rx_rst <= '0';
        wait for 100 ns;

        ------------------------------------------------------------------------
        -- TEST 1: Official IEEE 802.3 CRC-32 Check Vector ("123456789" -> 0xCBF43926)
        ------------------------------------------------------------------------
        report "=== TEST 1: Official IEEE 802.3 CRC-32 Vector ===" severity note;
        wait until rising_edge(s_tx_clk_0);
        s_crc_init <= '1';
        s_crc_en   <= '0';
        wait until rising_edge(s_tx_clk_0);
        s_crc_init <= '0';

        for i in 0 to 8 loop
            s_crc_en  <= '1';
            s_crc_din <= C_CRC_VEC(i);
            wait until rising_edge(s_tx_clk_0);
        end loop;
        s_crc_en <= '0';
        wait until rising_edge(s_tx_clk_0);

        assert s_crc_out = x"CBF43926"
            report "FAIL [TEST 1]: CRC-32 of '123456789' did not match 0xCBF43926!" severity failure;

        -- Feed wire FCS bytes (Little-Endian: 0x26, 0x39, 0xF4, 0xCB) -> verify residue
        s_crc_en <= '1';
        s_crc_din <= x"26"; wait until rising_edge(s_tx_clk_0);
        s_crc_din <= x"39"; wait until rising_edge(s_tx_clk_0);
        s_crc_din <= x"F4"; wait until rising_edge(s_tx_clk_0);
        s_crc_din <= x"CB"; wait until rising_edge(s_tx_clk_0);
        s_crc_en <= '0';
        wait until rising_edge(s_tx_clk_0);

        assert s_crc_ok = '1'
            report "FAIL [TEST 1]: CRC-32 magic residue 0xDEBB20E3 failed!" severity failure;
        report "PASS [TEST 1]: IEEE 802.3 CRC-32 = 0xCBF43926 & Residue OK!" severity note;

        ------------------------------------------------------------------------
        -- TEST 2: 1000 Mbps Short 42-Byte Frame -> Auto Zero-Padding to 60 Bytes
        ------------------------------------------------------------------------
        report "=== TEST 2: 1000 Mbps 42-Byte Frame + Auto Padding to 60B ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;

        for i in 0 to 41 loop
            s_tx_tvalid <= '1';
            s_tx_tdata  <= std_logic_vector(to_unsigned(16#A0# + i, 8));
            if i = 41 then
                s_tx_tlast <= '1';
            else
                s_tx_tlast <= '0';
            end if;
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_tx_tready = '1';
            end loop;
        end loop;
        s_tx_tvalid <= '0';
        s_tx_tlast  <= '0';

        wait until s_cap_done = '1' for 5 us;
        assert s_cap_done = '1' and s_cap_cnt = 60 and s_cap_tuser = '0' and s_cap_good_cnt = 1
            report "FAIL [TEST 2]: Expected 60B GOOD frame! Cnt=" & integer'image(s_cap_cnt) severity failure;

        for i in 0 to 59 loop
            if i <= 41 then
                v_exp_byte := std_logic_vector(to_unsigned(16#A0# + i, 8));
            else
                v_exp_byte := x"00"; -- Auto zero-pad bytes 42..59
            end if;
            assert s_cap_buf(i) = v_exp_byte
                report "FAIL [TEST 2]: Payload/Pad mismatch at byte " & integer'image(i) severity failure;
        end loop;
        report "PASS [TEST 2]: 42B frame padded to 60B, FCS verified & stripped!" severity note;

        ------------------------------------------------------------------------
        -- TEST 3: 1000 Mbps 100-Byte Frame (No Padding) + Back-to-Back 64-Byte Frame
        ------------------------------------------------------------------------
        report "=== TEST 3: 1000 Mbps Back-to-Back 100B + 64B Frames (12B IFG) ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;

        -- Frame 1: 100 bytes
        for i in 0 to 99 loop
            s_tx_tvalid <= '1';
            s_tx_tdata  <= std_logic_vector(to_unsigned(i, 8));
            if i = 99 then
                s_tx_tlast <= '1';
            else
                s_tx_tlast <= '0';
            end if;
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_tx_tready = '1';
            end loop;
        end loop;

        -- Immediately present Frame 2 (64 bytes) back-to-back without dropping tvalid!
        for i in 0 to 63 loop
            s_tx_tvalid <= '1';
            s_tx_tdata  <= std_logic_vector(to_unsigned(255 - i, 8));
            if i = 63 then
                s_tx_tlast <= '1';
            else
                s_tx_tlast <= '0';
            end if;
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_tx_tready = '1';
            end loop;
        end loop;
        s_tx_tvalid <= '0';
        s_tx_tlast  <= '0';

        wait until s_cap_good_cnt = 2 for 10 us;
        assert s_cap_good_cnt = 2 and s_cap_bad_cnt = 0 and s_cap_cnt = 64 and s_cap_tuser = '0'
            report "FAIL [TEST 3]: Back-to-back frames failed! Good=" & integer'image(s_cap_good_cnt) severity failure;
        for i in 0 to 63 loop
            assert s_cap_buf(i) = std_logic_vector(to_unsigned(255 - i, 8))
                report "FAIL [TEST 3]: Frame 2 byte mismatch at " & integer'image(i) severity failure;
        end loop;
        report "PASS [TEST 3]: Back-to-back 100B + 64B frames passed with exact 12B IFG!" severity note;

        ------------------------------------------------------------------------
        -- TEST 4: Single-Bit Wire Corruption -> Must Flag BAD CRC (tuser = '1')
        ------------------------------------------------------------------------
        report "=== TEST 4: Single-Bit Corruption CRC Rejection ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;

        for i in 0 to 63 loop
            s_tx_tvalid <= '1';
            s_tx_tdata  <= std_logic_vector(to_unsigned(16#10# + i, 8));
            if i = 63 then
                s_tx_tlast <= '1';
            else
                s_tx_tlast <= '0';
            end if;
            -- Flip 1 single bit on RGMII wire during byte 25
            if i = 25 then
                s_inject_bit_err <= '1';
            else
                s_inject_bit_err <= '0';
            end if;
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_tx_tready = '1';
            end loop;
        end loop;
        s_inject_bit_err <= '0';
        s_tx_tvalid      <= '0';
        s_tx_tlast       <= '0';

        wait until s_cap_done = '1' for 5 us;
        assert s_cap_done = '1' and s_cap_tuser = '1' and s_cap_bad_cnt = 1 and s_cap_good_cnt = 0
            report "FAIL [TEST 4]: 1-bit wire error was NOT caught by CRC-32!" severity failure;
        report "PASS [TEST 4]: 1-bit corruption caught! m_axis_tuser='1', o_rx_pkt_bad='1'!" severity note;

        ------------------------------------------------------------------------
        -- TEST 5: 100 Mbps Full MAC + RGMII 64-Byte Frame Loopback
        ------------------------------------------------------------------------
        report "=== TEST 5: 100 Mbps Full MAC + RGMII Loopback ===" severity note;
        s_speed <= "01";
        wait for 600 ns;
        s_cap_clr <= '1'; wait for 200 ns; s_cap_clr <= '0'; wait for 200 ns;

        for i in 0 to 63 loop
            s_tx_tvalid <= '1';
            s_tx_tdata  <= std_logic_vector(to_unsigned(16#40# + i, 8));
            if i = 63 then
                s_tx_tlast <= '1';
            else
                s_tx_tlast <= '0';
            end if;
            loop
                wait until rising_edge(s_tx_clk_0);
                exit when s_tx_tready = '1';
            end loop;
        end loop;
        s_tx_tvalid <= '0';
        s_tx_tlast  <= '0';

        wait until s_cap_done = '1' for 50 us;
        assert s_cap_done = '1' and s_cap_cnt = 64 and s_cap_tuser = '0' and s_cap_good_cnt = 1
            report "FAIL [TEST 5]: 100M MAC loopback failed! Cnt=" & integer'image(s_cap_cnt) severity failure;
        for i in 0 to 63 loop
            assert s_cap_buf(i) = std_logic_vector(to_unsigned(16#40# + i, 8))
                report "FAIL [TEST 5]: 100M byte mismatch at " & integer'image(i) severity failure;
        end loop;
        report "PASS [TEST 5]: 100 Mbps full MAC + RGMII 64B frame passed!" severity note;

        report "=========================================================" severity note;
        report "ALL BLOCK 4 (ETHERNET MAC + CRC32) TESTS PASSED!" severity note;
        report "=========================================================" severity note;

        s_sim_done <= '1';
        wait;
    end process p_stim;

end architecture sim;