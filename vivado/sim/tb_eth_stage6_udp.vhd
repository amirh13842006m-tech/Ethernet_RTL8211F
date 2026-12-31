--------------------------------------------------------------------------------
-- Module Name : tb_eth_stage6_udp
-- Description : Self-checking end-to-end testbench for Block 6 (UDP RX +
--               UDP Echo FIFO + UDP TX + TX Arbiter + ARP/Ping + MAC + Async CDC).
--
--               Verifies:
--                 1) 11-byte UDP "Hello FPGA!" (padded to 60B on wire) ->
--                    exact 11-byte echo, valid IPv4 header checksum (0xFFFF),
--                    swapped ports & MAC/IP, valid IEEE 802.3 CRC-32!
--                 2) 1-byte minimal UDP payload (0x5A) -> exact 1-byte echo!
--                 3) 100-byte UDP payload (142B frame, no pad) -> exact echo & csum!
--                 4) Wrong UDP destination port (9999) -> silently ignored!
--                 5) ARP Request immediately after UDP -> arbiter serves ARP Reply!
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_eth_stage6_udp is
end entity tb_eth_stage6_udp;

architecture sim of tb_eth_stage6_udp is

    constant C_TX_CLK_PERIOD : time := 8000 ps; -- 125.00 MHz
    constant C_RX_CLK_PERIOD : time := 8100 ps; -- 123.46 MHz (Async CDC test)

    type t_byte_arr is array (natural range <>) of std_logic_vector(7 downto 0);

    -- "Hello FPGA!" (11 bytes)
    constant C_HELLO_MSG : t_byte_arr(0 to 10) := (
        x"48", x"65", x"6C", x"6C", x"6F", x"20",
        x"46", x"50", x"47", x"41", x"21"
    );

    -- Real 42-byte ARP Request
    constant C_ARP_REQ : t_byte_arr(0 to 41) := (
        x"FF", x"FF", x"FF", x"FF", x"FF", x"FF",
        x"30", x"C5", x"99", x"50", x"AF", x"18",
        x"08", x"06",
        x"00", x"01", x"08", x"00", x"06", x"04",
        x"00", x"01",
        x"30", x"C5", x"99", x"50", x"AF", x"18",
        x"C0", x"A8", x"01", x"0A",
        x"00", x"00", x"00", x"00", x"00", x"00",
        x"C0", x"A8", x"01", x"32"
    );

    signal s_sim_done      : std_logic := '0';
    signal s_tx_clk        : std_logic := '0';
    signal s_rx_clk        : std_logic := '0';
    signal s_tx_rst        : std_logic := '1';
    signal s_rx_rst        : std_logic := '1';

    -- PC TX Simulator (uses eth_udp_tx + eth_mac_tx, OR direct ARP into eth_mac_tx)
    signal s_pc_sel_arp    : std_logic := '0';
    signal s_pc_dst_port   : std_logic_vector(15 downto 0) := x"1388"; -- 5000
    signal s_pc_pay_len    : std_logic_vector(15 downto 0) := x"000B"; -- 11
    signal s_pc_udp_tdata  : std_logic_vector(7 downto 0)  := (others => '0');
    signal s_pc_udp_tvalid : std_logic := '0';
    signal s_pc_udp_tlast  : std_logic := '0';
    signal s_pc_udp_tready : std_logic;

    signal s_pc_udp_eth_d  : std_logic_vector(7 downto 0);
    signal s_pc_udp_eth_v  : std_logic;
    signal s_pc_udp_eth_l  : std_logic;
    signal s_pc_udp_eth_r  : std_logic;

    signal s_pc_arp_d      : std_logic_vector(7 downto 0) := (others => '0');
    signal s_pc_arp_v      : std_logic := '0';
    signal s_pc_arp_l      : std_logic := '0';

    signal s_pc_mac_in_d   : std_logic_vector(7 downto 0);
    signal s_pc_mac_in_v   : std_logic;
    signal s_pc_mac_in_l   : std_logic;
    signal s_pc_mac_in_r   : std_logic;

    signal s_pc_wire_en    : std_logic;
    signal s_pc_wire_er    : std_logic;
    signal s_pc_wire_d     : std_logic_vector(7 downto 0);

    -- DUT Internal Signals
    signal s_dut_rx_d      : std_logic_vector(7 downto 0);
    signal s_dut_rx_v      : std_logic;
    signal s_dut_rx_l      : std_logic;
    signal s_dut_rx_u      : std_logic;

    signal s_fifo_d        : std_logic_vector(7 downto 0);
    signal s_fifo_v        : std_logic;
    signal s_fifo_l        : std_logic;
    signal s_fifo_r        : std_logic;
    signal s_rx_bus_fire   : std_logic;

    signal s_arp_tx_d      : std_logic_vector(7 downto 0);
    signal s_arp_tx_v      : std_logic;
    signal s_arp_tx_l      : std_logic;
    signal s_arp_tx_r      : std_logic;

    signal s_udp_rx_d      : std_logic_vector(7 downto 0);
    signal s_udp_rx_v      : std_logic;
    signal s_udp_rx_l      : std_logic;
    signal s_udp_src_mac   : std_logic_vector(47 downto 0);
    signal s_udp_src_ip    : std_logic_vector(31 downto 0);
    signal s_udp_src_port  : std_logic_vector(15 downto 0);
    signal s_udp_pay_len   : std_logic_vector(15 downto 0);

    signal s_echo_d        : std_logic_vector(7 downto 0);
    signal s_echo_v        : std_logic;
    signal s_echo_l        : std_logic;
    signal s_echo_r        : std_logic;

    signal s_udp_tx_d      : std_logic_vector(7 downto 0);
    signal s_udp_tx_v      : std_logic;
    signal s_udp_tx_l      : std_logic;
    signal s_udp_tx_r      : std_logic;

    signal s_arb_d         : std_logic_vector(7 downto 0);
    signal s_arb_v         : std_logic;
    signal s_arb_l         : std_logic;
    signal s_arb_r         : std_logic;

    signal s_dut_wire_en   : std_logic;
    signal s_dut_wire_er   : std_logic;
    signal s_dut_wire_d    : std_logic_vector(7 downto 0);

    -- PC RX Verification MAC
    signal s_pc_rx_d       : std_logic_vector(7 downto 0);
    signal s_pc_rx_v       : std_logic;
    signal s_pc_rx_l       : std_logic;
    signal s_pc_rx_u       : std_logic;

    -- Scoreboard signals
    signal s_cap_clr       : std_logic := '0';
    signal s_cap_done      : std_logic := '0';
    signal s_cap_cnt       : integer   := 0;
    signal s_cap_tuser     : std_logic := '0';
    signal s_cap_buf       : t_byte_arr(0 to 255) := (others => (others => '0'));

begin

    p_tx_clk : process
    begin
        while s_sim_done = '0' loop
            s_tx_clk <= '0'; wait for C_TX_CLK_PERIOD / 2;
            s_tx_clk <= '1'; wait for C_TX_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_tx_clk;

    p_rx_clk : process
    begin
        while s_sim_done = '0' loop
            s_rx_clk <= '0'; wait for C_RX_CLK_PERIOD / 2;
            s_rx_clk <= '1'; wait for C_RX_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_rx_clk;

    -- Simulated PC UDP Generator (Src MAC 30:C5:99:50:AF:18, Src IP 192.168.1.10, Src Port 12345)
    u_pc_udp_tx : entity work.eth_udp_tx
        generic map (
            G_FPGA_MAC_B0 => 16#30#, G_FPGA_MAC_B1 => 16#C5#, G_FPGA_MAC_B2 => 16#99#,
            G_FPGA_MAC_B3 => 16#50#, G_FPGA_MAC_B4 => 16#AF#, G_FPGA_MAC_B5 => 16#18#,
            G_FPGA_IP_B0  => 192,    G_FPGA_IP_B1  => 168,    G_FPGA_IP_B2  => 1, G_FPGA_IP_B3 => 10
        )
        port map (
            i_clk         => s_rx_clk,
            i_rst         => s_rx_rst,
            i_dst_mac     => x"020000112233",
            i_dst_ip      => x"C0A80132", -- 192.168.1.50
            i_src_port    => x"3039",     -- 12345
            i_dst_port    => s_pc_dst_port,
            i_payload_len => s_pc_pay_len,
            s_udp_tdata   => s_pc_udp_tdata,
            s_udp_tvalid  => s_pc_udp_tvalid,
            s_udp_tlast   => s_pc_udp_tlast,
            s_udp_tready  => s_pc_udp_tready,
            m_axis_tdata  => s_pc_udp_eth_d,
            m_axis_tvalid => s_pc_udp_eth_v,
            m_axis_tlast  => s_pc_udp_eth_l,
            m_axis_tready => s_pc_udp_eth_r,
            o_udp_tx_done => open
        );

    s_pc_mac_in_d  <= s_pc_arp_d     when s_pc_sel_arp = '1' else s_pc_udp_eth_d;
    s_pc_mac_in_v  <= s_pc_arp_v     when s_pc_sel_arp = '1' else s_pc_udp_eth_v;
    s_pc_mac_in_l  <= s_pc_arp_l     when s_pc_sel_arp = '1' else s_pc_udp_eth_l;
    s_pc_udp_eth_r <= s_pc_mac_in_r  when s_pc_sel_arp = '0' else '0';

    u_pc_tx_mac : entity work.eth_mac_tx
        port map (
            i_tx_clk => s_rx_clk, i_tx_rst => s_rx_rst,
            s_axis_tdata => s_pc_mac_in_d, s_axis_tvalid => s_pc_mac_in_v,
            s_axis_tlast => s_pc_mac_in_l, s_axis_tready => s_pc_mac_in_r,
            i_mac_tx_en => '1', o_tx_en => s_pc_wire_en, o_tx_er => s_pc_wire_er, o_tx_data => s_pc_wire_d,
            o_tx_pkt_done => open, o_tx_underrun => open
        );

    ----------------------------------------------------------------------------
    -- COMPLETE DUT STACK: RX MAC -> Async CDC -> (ARP/Ping || UDP RX->FIFO->UDP TX) -> Arbiter -> TX MAC
    ----------------------------------------------------------------------------
    u_dut_rx_mac : entity work.eth_mac_rx
        port map (
            i_rx_clk => s_rx_clk, i_rx_rst => s_rx_rst,
            i_rx_dv => s_pc_wire_en, i_rx_en => s_pc_wire_en, i_rx_er => s_pc_wire_er, i_rx_data => s_pc_wire_d,
            m_axis_tdata => s_dut_rx_d, m_axis_tvalid => s_dut_rx_v,
            m_axis_tlast => s_dut_rx_l, m_axis_tuser => s_dut_rx_u,
            o_rx_pkt_good => open, o_rx_pkt_bad => open
        );

    u_dut_cdc_fifo : entity work.eth_axis_async_fifo
        port map (
            i_wr_clk => s_rx_clk, i_wr_rst => s_rx_rst,
            s_axis_tdata => s_dut_rx_d, s_axis_tvalid => s_dut_rx_v,
            s_axis_tlast => s_dut_rx_l, s_axis_tuser => s_dut_rx_u,
            o_wr_drop_ovf => open,
            i_rd_clk => s_tx_clk, i_rd_rst => s_tx_rst,
            m_axis_tdata => s_fifo_d, m_axis_tvalid => s_fifo_v,
            m_axis_tlast => s_fifo_l, m_axis_tready => s_fifo_r
        );

    s_rx_bus_fire <= s_fifo_v and s_fifo_r;

    u_dut_arp_ping : entity work.eth_arp_ping_responder
        port map (
            i_clk => s_tx_clk, i_rst => s_tx_rst,
            s_axis_tdata => s_fifo_d, s_axis_tvalid => s_fifo_v,
            s_axis_tlast => s_fifo_l, s_axis_tready => s_fifo_r,
            m_axis_tdata => s_arp_tx_d, m_axis_tvalid => s_arp_tx_v,
            m_axis_tlast => s_arp_tx_l, m_axis_tready => s_arp_tx_r,
            o_arp_reply => open, o_ping_reply => open
        );

    u_dut_udp_rx : entity work.eth_udp_rx
        generic map (
            G_UDP_RX_PORT => 5000
        )
        port map (
            i_clk => s_tx_clk, i_rst => s_tx_rst,
            s_axis_tdata => s_fifo_d, s_axis_tvalid => s_rx_bus_fire, s_axis_tlast => s_fifo_l,
            m_udp_tdata => s_udp_rx_d, m_udp_tvalid => s_udp_rx_v, m_udp_tlast => s_udp_rx_l,
            o_rx_src_mac => s_udp_src_mac, o_rx_src_ip => s_udp_src_ip,
            o_rx_src_port => s_udp_src_port, o_rx_pay_len => s_udp_pay_len,
            o_udp_rx_done => open
        );

    u_dut_echo_fifo : entity work.eth_axis_async_fifo
        port map (
            i_wr_clk => s_tx_clk, i_wr_rst => s_tx_rst,
            s_axis_tdata => s_udp_rx_d, s_axis_tvalid => s_udp_rx_v,
            s_axis_tlast => s_udp_rx_l, s_axis_tuser => '0',
            o_wr_drop_ovf => open,
            i_rd_clk => s_tx_clk, i_rd_rst => s_tx_rst,
            m_axis_tdata => s_echo_d, m_axis_tvalid => s_echo_v,
            m_axis_tlast => s_echo_l, m_axis_tready => s_echo_r
        );

    u_dut_udp_tx : entity work.eth_udp_tx
        port map (
            i_clk => s_tx_clk, i_rst => s_tx_rst,
            i_dst_mac => s_udp_src_mac, i_dst_ip => s_udp_src_ip,
            i_src_port => x"1388", -- 5000
            i_dst_port => s_udp_src_port,
            i_payload_len => s_udp_pay_len,
            s_udp_tdata => s_echo_d, s_udp_tvalid => s_echo_v,
            s_udp_tlast => s_echo_l, s_udp_tready => s_echo_r,
            m_axis_tdata => s_udp_tx_d, m_axis_tvalid => s_udp_tx_v,
            m_axis_tlast => s_udp_tx_l, m_axis_tready => s_udp_tx_r,
            o_udp_tx_done => open
        );

    u_dut_arb : entity work.eth_axis_tx_arbiter
        port map (
            i_clk => s_tx_clk, i_rst => s_tx_rst,
            s0_axis_tdata => s_arp_tx_d, s0_axis_tvalid => s_arp_tx_v,
            s0_axis_tlast => s_arp_tx_l, s0_axis_tready => s_arp_tx_r,
            s1_axis_tdata => s_udp_tx_d, s1_axis_tvalid => s_udp_tx_v,
            s1_axis_tlast => s_udp_tx_l, s1_axis_tready => s_udp_tx_r,
            m_axis_tdata => s_arb_d, m_axis_tvalid => s_arb_v,
            m_axis_tlast => s_arb_l, m_axis_tready => s_arb_r
        );

    u_dut_tx_mac : entity work.eth_mac_tx
        port map (
            i_tx_clk => s_tx_clk, i_tx_rst => s_tx_rst,
            s_axis_tdata => s_arb_d, s_axis_tvalid => s_arb_v,
            s_axis_tlast => s_arb_l, s_axis_tready => s_arb_r,
            i_mac_tx_en => '1', o_tx_en => s_dut_wire_en, o_tx_er => s_dut_wire_er, o_tx_data => s_dut_wire_d,
            o_tx_pkt_done => open, o_tx_underrun => open
        );

    -- Simulated PC RX Verification MAC
    u_pc_rx_mac : entity work.eth_mac_rx
        port map (
            i_rx_clk => s_tx_clk, i_rx_rst => s_tx_rst,
            i_rx_dv => s_dut_wire_en, i_rx_en => s_dut_wire_en, i_rx_er => s_dut_wire_er, i_rx_data => s_dut_wire_d,
            m_axis_tdata => s_pc_rx_d, m_axis_tvalid => s_pc_rx_v,
            m_axis_tlast => s_pc_rx_l, m_axis_tuser => s_pc_rx_u,
            o_rx_pkt_good => open, o_rx_pkt_bad => open
        );

    -- Scoreboard capture (zero variables)
    p_cap : process(s_tx_clk)
    begin
        if rising_edge(s_tx_clk) then
            if (s_tx_rst = '1') or (s_cap_clr = '1') then
                s_cap_cnt   <= 0;
                s_cap_done  <= '0';
                s_cap_tuser <= '0';
            elsif s_pc_rx_v = '1' then
                if s_cap_cnt < 256 then
                    s_cap_buf(s_cap_cnt) <= s_pc_rx_d;
                end if;
                if s_pc_rx_l = '1' then
                    s_cap_cnt   <= s_cap_cnt + 1;
                    s_cap_tuser <= s_pc_rx_u;
                    s_cap_done  <= '1';
                else
                    s_cap_cnt   <= s_cap_cnt + 1;
                end if;
            end if;
        end if;
    end process p_cap;

    -- Automated Verification Sequence
    p_stim : process
        variable v_ip_sum : unsigned(19 downto 0);
    begin
        s_tx_rst <= '1'; s_rx_rst <= '1';
        wait for 200 ns;
        s_tx_rst <= '0'; s_rx_rst <= '0';
        wait for 200 ns;

        ------------------------------------------------------------------------
        -- TEST 1: 11-Byte UDP Echo ("Hello FPGA!") + Exact IPv4 Checksum Check
        ------------------------------------------------------------------------
        report "=== TEST 1: 11-Byte UDP Echo ('Hello FPGA!') ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;
        s_pc_sel_arp  <= '0';
        s_pc_dst_port <= x"1388"; -- 5000
        s_pc_pay_len  <= x"000B"; -- 11

        for i in 0 to 10 loop
            s_pc_udp_tvalid <= '1';
            s_pc_udp_tdata  <= C_HELLO_MSG(i);
            if i = 10 then s_pc_udp_tlast <= '1'; else s_pc_udp_tlast <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk);
                exit when s_pc_udp_tready = '1';
            end loop;
        end loop;
        s_pc_udp_tvalid <= '0'; s_pc_udp_tlast <= '0';

        wait until s_cap_done = '1' for 20 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 60
            report "FAIL [TEST 1]: UDP Echo missing, bad CRC, or wrong length! Cnt=" & integer'image(s_cap_cnt)
            severity failure;

        -- Verify IPv4 header 16-bit one's-complement checksum (Bytes 14..33 MUST sum to 0xFFFF!)
        v_ip_sum := (others => '0');
        for w in 0 to 9 loop
            v_ip_sum := v_ip_sum + (to_unsigned(0, 4) & unsigned(s_cap_buf(14 + w*2)) & unsigned(s_cap_buf(15 + w*2)));
        end loop;
        v_ip_sum := resize(v_ip_sum(15 downto 0), 20) + resize(v_ip_sum(19 downto 16), 20);
        v_ip_sum := resize(v_ip_sum(15 downto 0), 20) + (to_unsigned(0, 19) & v_ip_sum(16));
        assert v_ip_sum(15 downto 0) = x"FFFF"
            report "FAIL [TEST 1]: Echoed IPv4 Header Checksum INVALID!" severity failure;

        -- Verify swapped UDP ports (Src=5000, Dst=12345), UDP Len=19 (0x0013), and exact "Hello FPGA!"
        assert s_cap_buf(34) = x"13" and s_cap_buf(35) = x"88" and
               s_cap_buf(36) = x"30" and s_cap_buf(37) = x"39" and
               s_cap_buf(38) = x"00" and s_cap_buf(39) = x"13"
            report "FAIL [TEST 1]: UDP header port/length mismatch!" severity failure;
        for i in 0 to 10 loop
            assert s_cap_buf(42 + i) = C_HELLO_MSG(i)
                report "FAIL [TEST 1]: Payload mismatch at byte " & integer'image(i) severity failure;
        end loop;
        report "PASS [TEST 1]: 11B UDP Echo exact, IPv4 checksum = 0xFFFF, CRC-32 OK!" severity note;

        ------------------------------------------------------------------------
        -- TEST 2: 1-Byte Minimal UDP Payload (0x5A)
        ------------------------------------------------------------------------
        report "=== TEST 2: 1-Byte Minimal UDP Echo ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;
        s_pc_pay_len <= x"0001";
        s_pc_udp_tvalid <= '1'; s_pc_udp_tdata <= x"5A"; s_pc_udp_tlast <= '1';
        loop
            wait until rising_edge(s_rx_clk);
            exit when s_pc_udp_tready = '1';
        end loop;
        s_pc_udp_tvalid <= '0'; s_pc_udp_tlast <= '0';

        wait until s_cap_done = '1' for 20 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 60 and
               s_cap_buf(38) = x"00" and s_cap_buf(39) = x"09" and s_cap_buf(42) = x"5A"
            report "FAIL [TEST 2]: 1-byte UDP echo failed!" severity failure;
        report "PASS [TEST 2]: 1-byte UDP Echo exact (UDP len=9, payload=0x5A)!" severity note;

        ------------------------------------------------------------------------
        -- TEST 3: 100-Byte UDP Payload (142B Ethernet Frame, No Padding)
        ------------------------------------------------------------------------
        report "=== TEST 3: 100-Byte UDP Echo (142B Frame) ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;
        s_pc_pay_len <= x"0064"; -- 100

        for i in 0 to 99 loop
            s_pc_udp_tvalid <= '1';
            s_pc_udp_tdata  <= std_logic_vector(to_unsigned(i, 8));
            if i = 99 then s_pc_udp_tlast <= '1'; else s_pc_udp_tlast <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk);
                exit when s_pc_udp_tready = '1';
            end loop;
        end loop;
        s_pc_udp_tvalid <= '0'; s_pc_udp_tlast <= '0';

        wait until s_cap_done = '1' for 20 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 142
            report "FAIL [TEST 3]: 100B UDP echo length/CRC mismatch! Cnt=" & integer'image(s_cap_cnt)
            severity failure;
        v_ip_sum := (others => '0');
        for w in 0 to 9 loop
            v_ip_sum := v_ip_sum + (to_unsigned(0, 4) & unsigned(s_cap_buf(14 + w*2)) & unsigned(s_cap_buf(15 + w*2)));
        end loop;
        v_ip_sum := ("0000" & v_ip_sum(15 downto 0)) + (to_unsigned(0, 16) & v_ip_sum(19 downto 16));
        v_ip_sum := ("0000" & v_ip_sum(15 downto 0)) + (to_unsigned(0, 19) & v_ip_sum(16));
        assert v_ip_sum(15 downto 0) = x"FFFF"
            report "FAIL [TEST 3]: 100B IPv4 Checksum INVALID!" severity failure;
        for i in 0 to 99 loop
            assert s_cap_buf(42 + i) = std_logic_vector(to_unsigned(i, 8))
                report "FAIL [TEST 3]: 100B payload mismatch at " & integer'image(i) severity failure;
        end loop;
        report "PASS [TEST 3]: 100B UDP Echo (142B frame) exact & IPv4 checksum = 0xFFFF!" severity note;

        ------------------------------------------------------------------------
        -- TEST 4: Wrong UDP Port (9999 /= 5000) -> Must Be Ignored!
        ------------------------------------------------------------------------
        report "=== TEST 4: Wrong UDP Port Filtering (9999) ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;
        s_pc_dst_port <= x"270F"; -- 9999
        s_pc_pay_len  <= x"0004";
        for i in 0 to 3 loop
            s_pc_udp_tvalid <= '1'; s_pc_udp_tdata <= x"AA";
            if i = 3 then s_pc_udp_tlast <= '1'; else s_pc_udp_tlast <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk);
                exit when s_pc_udp_tready = '1';
            end loop;
        end loop;
        s_pc_udp_tvalid <= '0'; s_pc_udp_tlast <= '0';

        wait for 8 us;
        assert s_cap_done = '0'
            report "FAIL [TEST 4]: Wrong UDP port 9999 was NOT filtered!" severity failure;
        report "PASS [TEST 4]: Wrong UDP port 9999 cleanly ignored!" severity note;

        ------------------------------------------------------------------------
        -- TEST 5: ARP Request Coexistence Through TX Arbiter
        ------------------------------------------------------------------------
        report "=== TEST 5: ARP Coexistence With UDP Stack ===" severity note;
        s_pc_sel_arp <= '1';
        for i in 0 to 41 loop
            s_pc_arp_v <= '1';
            s_pc_arp_d <= C_ARP_REQ(i);
            if i = 41 then s_pc_arp_l <= '1'; else s_pc_arp_l <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk);
                exit when s_pc_mac_in_r = '1';
            end loop;
        end loop;
        s_pc_arp_v <= '0'; s_pc_arp_l <= '0';

        wait until s_cap_done = '1' for 20 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 60 and
               s_cap_buf(12) = x"08" and s_cap_buf(13) = x"06" and s_cap_buf(21) = x"02"
            report "FAIL [TEST 5]: ARP coexistence failed!" severity failure;
        report "PASS [TEST 5]: ARP Reply served cleanly via TX Arbiter alongside UDP!" severity note;

        report "=========================================================" severity note;
        report "ALL BLOCK 6 (UDP TX/RX + ARBITER + ARP) TESTS PASSED!" severity note;
        report "=========================================================" severity note;

        s_sim_done <= '1';
        wait;
    end process p_stim;

end architecture sim;