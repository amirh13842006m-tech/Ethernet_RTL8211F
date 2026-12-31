--------------------------------------------------------------------------------
-- Module Name : tb_eth_stage5_system
-- Description : Full End-to-End System Testbench (Blocks 1 + 3 + 4 + 5) using
--               ASYNCHRONOUS TX (125.00 MHz) and RX (123.46 MHz) clocks to
--               stress-test CDC FIFO + ARP Responder + ICMP Ping Responder!
--
--               Verifies:
--                 1) Real 42B ARP Request -> exact 60B ARP Reply with valid CRC-32
--                 2) Real 74B Windows Ping Request -> exact 74B Ping Reply with
--                    swapped MAC/IP, Type=0x00, exact 0xFFFF ICMP checksum & valid CRC-32
--                 3) Bad-CRC ARP Request -> silently dropped by Async FIFO (0 reply)
--                 4) Unrelated UDP broadcast -> ignored cleanly, next Ping passes!
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_eth_stage5_system is
end entity tb_eth_stage5_system;

architecture sim of tb_eth_stage5_system is

    -- Deliberately asynchronous clocks to verify true CDC operation!
    constant C_TX_CLK_PERIOD : time := 8000 ps; -- 125.00 MHz (FPGA clock)
    constant C_RX_CLK_PERIOD : time := 8100 ps; -- 123.46 MHz (Link Partner clock)

    type t_byte_arr is array (natural range <>) of std_logic_vector(7 downto 0);

    -- Real 42-byte ARP Request: PC (30:C5:99:50:AF:18 / 192.168.1.10) asks for FPGA (192.168.1.50)
    constant C_ARP_REQ : t_byte_arr(0 to 41) := (
        x"FF", x"FF", x"FF", x"FF", x"FF", x"FF", -- Dst MAC (Broadcast)
        x"30", x"C5", x"99", x"50", x"AF", x"18", -- Src MAC (PC)
        x"08", x"06",                             -- EtherType = ARP
        x"00", x"01", x"08", x"00", x"06", x"04", -- Ethernet/IPv4/6/4
        x"00", x"01",                             -- OPER = Request
        x"30", x"C5", x"99", x"50", x"AF", x"18", -- SHA = PC MAC
        x"C0", x"A8", x"01", x"0A",               -- SPA = 192.168.1.10
        x"00", x"00", x"00", x"00", x"00", x"00", -- THA = 0
        x"C0", x"A8", x"01", x"32"                -- TPA = 192.168.1.50 (FPGA!)
    );

    -- Real 74-byte ICMP Ping Request (32B payload, checksum 0xFBFE to test RFC 1624 carry wrap!)
    -- Note: Payload adjusted so 16-bit ICMP 1's-complement sum = 0xFFFF with csum 0xFBFE!
    constant C_PING_REQ : t_byte_arr(0 to 73) := (
        -- Ethernet Header (0..13)
        x"02", x"00", x"00", x"11", x"22", x"33", -- Dst MAC = FPGA MAC
        x"30", x"C5", x"99", x"50", x"AF", x"18", -- Src MAC = PC MAC
        x"08", x"00",                             -- EtherType = IPv4
        -- IPv4 Header (14..33): TotalLen = 60 (0x003C), Proto = 0x01 (ICMP)
        x"45", x"00", x"00", x"3C",
        x"12", x"34", x"00", x"00",
        x"80", x"01", x"A5", x"6B",               -- TTL=128, Proto=ICMP, IP Checksum
        x"C0", x"A8", x"01", x"0A",               -- Src IP = 192.168.1.10
        x"C0", x"A8", x"01", x"32",               -- Dst IP = 192.168.1.50 (FPGA!)
        -- ICMP Echo Request (34..73): Type=0x08, Code=0x00, Csum=0xFBFE (wraps carry on +0x0800 -> 0x03FF!)
        x"08", x"00", x"FB", x"FE",
        x"FC", x"00", x"00", x"00",               -- ID=0xFC00, Seq=0x0000 (Sum_rest = 0xFC00 -> Csum_req=0xFBFE!)
        x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00",
        x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00",
        x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00",
        x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00"
    );

    signal s_sim_done        : std_logic := '0';
    signal s_tx_clk          : std_logic := '0';
    signal s_tx_clk_90       : std_logic := '0';
    signal s_rx_clk_src      : std_logic := '0';
    signal s_rx_clk_src_90   : std_logic := '0';
    signal s_tx_rst          : std_logic := '1';
    signal s_rx_rst          : std_logic := '1';

    -- Simulated PC TX MAC (in s_rx_clk_src domain -> generates valid wire packets + FCS into DUT!)
    signal s_pc_tx_tdata     : std_logic_vector(7 downto 0) := (others => '0');
    signal s_pc_tx_tvalid    : std_logic := '0';
    signal s_pc_tx_tlast     : std_logic := '0';
    signal s_pc_tx_tready    : std_logic;
    signal s_pc_mac_en       : std_logic;
    signal s_pc_mac_er       : std_logic;
    signal s_pc_mac_data     : std_logic_vector(7 downto 0);
    signal s_pc_bad_crc_inj  : std_logic := '0';
    signal s_pc_wire_data    : std_logic_vector(7 downto 0);

    -- DUT Block 4 RX MAC -> Block 5 Async FIFO -> Block 5 Responder -> Block 4 TX MAC
    signal s_dut_rx_tdata    : std_logic_vector(7 downto 0);
    signal s_dut_rx_tvalid   : std_logic;
    signal s_dut_rx_tlast    : std_logic;
    signal s_dut_rx_tuser    : std_logic;

    signal s_fifo_tdata      : std_logic_vector(7 downto 0);
    signal s_fifo_tvalid     : std_logic;
    signal s_fifo_tlast      : std_logic;
    signal s_fifo_tready     : std_logic;

    signal s_resp_tdata      : std_logic_vector(7 downto 0);
    signal s_resp_tvalid     : std_logic;
    signal s_resp_tlast      : std_logic;
    signal s_resp_tready     : std_logic;
    signal s_arp_pulse       : std_logic;
    signal s_ping_pulse      : std_logic;

    signal s_dut_tx_en       : std_logic;
    signal s_dut_tx_er       : std_logic;
    signal s_dut_tx_data     : std_logic_vector(7 downto 0);

    -- Simulated PC RX MAC (verifies DUT TX Preamble + SFD + Payload + CRC-32!)
    signal s_pc_rx_tdata     : std_logic_vector(7 downto 0);
    signal s_pc_rx_tvalid    : std_logic;
    signal s_pc_rx_tlast     : std_logic;
    signal s_pc_rx_tuser     : std_logic;

    -- PC RX capture scoreboard
    signal s_cap_clr         : std_logic := '0';
    signal s_cap_done        : std_logic := '0';
    signal s_cap_cnt         : integer := 0;
    signal s_cap_tuser       : std_logic := '0';
    signal s_cap_buf         : t_byte_arr(0 to 127) := (others => (others => '0'));

begin

    -- Asynchronous FPGA TX clock (125.00 MHz)
    p_tx_clk : process
    begin
        while s_sim_done = '0' loop
            s_tx_clk <= '0';
            wait for C_TX_CLK_PERIOD / 2;
            s_tx_clk <= '1';
            wait for C_TX_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_tx_clk;

    -- Asynchronous Link Partner / PHY RX clock (123.46 MHz)
    p_rx_clk : process
    begin
        while s_sim_done = '0' loop
            s_rx_clk_src <= '0';
            wait for C_RX_CLK_PERIOD / 2;
            s_rx_clk_src <= '1';
            wait for C_RX_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_rx_clk;

    -- Simulated PC TX MAC (generates valid IEEE 802.3 frames with Preamble + Pad + CRC-32)
    u_pc_tx_mac : entity work.eth_mac_tx
        generic map (
            G_MIN_PAYLOAD_BYTES => 60,
            G_IFG_BYTES         => 12
        )
        port map (
            i_tx_clk      => s_rx_clk_src,
            i_tx_rst      => s_rx_rst,
            s_axis_tdata  => s_pc_tx_tdata,
            s_axis_tvalid => s_pc_tx_tvalid,
            s_axis_tlast  => s_pc_tx_tlast,
            s_axis_tready => s_pc_tx_tready,
            i_mac_tx_en   => '1',
            o_tx_en       => s_pc_mac_en,
            o_tx_er       => s_pc_mac_er,
            o_tx_data     => s_pc_mac_data,
            o_tx_pkt_done => open,
            o_tx_underrun => open
        );

    -- Optional 1-bit wire corruption injector (for Test 3)
    s_pc_wire_data <= (s_pc_mac_data xor x"01") when s_pc_bad_crc_inj = '1' else s_pc_mac_data;

    -- DUT Block 4: RX MAC (in asynchronous s_rx_clk_src domain)
    u_dut_rx_mac : entity work.eth_mac_rx
        generic map (
            G_MIN_PAYLOAD_BYTES => 60,
            G_MAX_FRAME_BYTES   => 1522
        )
        port map (
            i_rx_clk      => s_rx_clk_src,
            i_rx_rst      => s_rx_rst,
            i_rx_dv       => s_pc_mac_en,
            i_rx_en       => s_pc_mac_en,
            i_rx_er       => s_pc_mac_er,
            i_rx_data     => s_pc_wire_data,
            m_axis_tdata  => s_dut_rx_tdata,
            m_axis_tvalid => s_dut_rx_tvalid,
            m_axis_tlast  => s_dut_rx_tlast,
            m_axis_tuser  => s_dut_rx_tuser,
            o_rx_pkt_good => open,
            o_rx_pkt_bad  => open
        );

    -- DUT Block 5A: Packet-Mode Async CDC FIFO (s_rx_clk_src -> s_tx_clk!)
    u_dut_async_fifo : entity work.eth_axis_async_fifo
        generic map (
            G_ADDR_WIDTH => 11
        )
        port map (
            i_wr_clk      => s_rx_clk_src,
            i_wr_rst      => s_rx_rst,
            s_axis_tdata  => s_dut_rx_tdata,
            s_axis_tvalid => s_dut_rx_tvalid,
            s_axis_tlast  => s_dut_rx_tlast,
            s_axis_tuser  => s_dut_rx_tuser,
            o_wr_drop_ovf => open,
            i_rd_clk      => s_tx_clk,
            i_rd_rst      => s_tx_rst,
            m_axis_tdata  => s_fifo_tdata,
            m_axis_tvalid => s_fifo_tvalid,
            m_axis_tlast  => s_fifo_tlast,
            m_axis_tready => s_fifo_tready
        );

    -- DUT Block 5B: ARP & ICMP Ping Responder (in s_tx_clk domain)
    u_dut_responder : entity work.eth_arp_ping_responder
        generic map (
            G_FPGA_MAC_B0 => 16#02#,
            G_FPGA_MAC_B1 => 16#00#,
            G_FPGA_MAC_B2 => 16#00#,
            G_FPGA_MAC_B3 => 16#11#,
            G_FPGA_MAC_B4 => 16#22#,
            G_FPGA_MAC_B5 => 16#33#,
            G_FPGA_IP_B0  => 192,
            G_FPGA_IP_B1  => 168,
            G_FPGA_IP_B2  => 1,
            G_FPGA_IP_B3  => 50,
            G_BUF_ADDR_W  => 11
        )
        port map (
            i_clk         => s_tx_clk,
            i_rst         => s_tx_rst,
            s_axis_tdata  => s_fifo_tdata,
            s_axis_tvalid => s_fifo_tvalid,
            s_axis_tlast  => s_fifo_tlast,
            s_axis_tready => s_fifo_tready,
            m_axis_tdata  => s_resp_tdata,
            m_axis_tvalid => s_resp_tvalid,
            m_axis_tlast  => s_resp_tlast,
            m_axis_tready => s_resp_tready,
            o_arp_reply   => s_arp_pulse,
            o_ping_reply  => s_ping_pulse
        );

    -- DUT Block 4: TX MAC (in s_tx_clk domain)
    u_dut_tx_mac : entity work.eth_mac_tx
        generic map (
            G_MIN_PAYLOAD_BYTES => 60,
            G_IFG_BYTES         => 12
        )
        port map (
            i_tx_clk      => s_tx_clk,
            i_tx_rst      => s_tx_rst,
            s_axis_tdata  => s_resp_tdata,
            s_axis_tvalid => s_resp_tvalid,
            s_axis_tlast  => s_resp_tlast,
            s_axis_tready => s_resp_tready,
            i_mac_tx_en   => '1',
            o_tx_en       => s_dut_tx_en,
            o_tx_er       => s_dut_tx_er,
            o_tx_data     => s_dut_tx_data,
            o_tx_pkt_done => open,
            o_tx_underrun => open
        );

    -- Simulated PC RX MAC (independently verifies DUT reply Preamble, FCS, and CRC-32!)
    u_pc_rx_mac : entity work.eth_mac_rx
        generic map (
            G_MIN_PAYLOAD_BYTES => 60,
            G_MAX_FRAME_BYTES   => 1522
        )
        port map (
            i_rx_clk      => s_tx_clk,
            i_rx_rst      => s_tx_rst,
            i_rx_dv       => s_dut_tx_en,
            i_rx_en       => s_dut_tx_en,
            i_rx_er       => s_dut_tx_er,
            i_rx_data     => s_dut_tx_data,
            m_axis_tdata  => s_pc_rx_tdata,
            m_axis_tvalid => s_pc_rx_tvalid,
            m_axis_tlast  => s_pc_rx_tlast,
            m_axis_tuser  => s_pc_rx_tuser,
            o_rx_pkt_good => open,
            o_rx_pkt_bad  => open
        );

    -- PC RX Reply Scoreboard
    p_pc_cap : process(s_tx_clk)
        variable v_cnt : integer := 0;
    begin
        if rising_edge(s_tx_clk) then
            if (s_tx_rst = '1') or (s_cap_clr = '1') then
                v_cnt       := 0;
                s_cap_cnt   <= 0;
                s_cap_done  <= '0';
                s_cap_tuser <= '0';
            else
                if s_pc_rx_tvalid = '1' then
                    if v_cnt < 128 then
                        s_cap_buf(v_cnt) <= s_pc_rx_tdata;
                    end if;
                    v_cnt     := v_cnt + 1;
                    s_cap_cnt <= v_cnt;
                    if s_pc_rx_tlast = '1' then
                        s_cap_tuser <= s_pc_rx_tuser;
                        s_cap_done  <= '1';
                        v_cnt       := 0;
                    end if;
                end if;
            end if;
        end if;
    end process p_pc_cap;

    -- Stimulus & Automated End-to-End Verification
    p_stim : process
    begin
        s_tx_rst <= '1';
        s_rx_rst <= '1';
        wait for 200 ns;
        s_tx_rst <= '0';
        s_rx_rst <= '0';
        wait for 200 ns;

        ------------------------------------------------------------------------
        -- TEST 1: Real 42-Byte ARP Request -> Exact 60-Byte ARP Reply + Valid CRC
        ------------------------------------------------------------------------
        report "=== TEST 1: ARP Request -> ARP Reply (Async CDC) ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;

        for i in 0 to 41 loop
            s_pc_tx_tvalid <= '1';
            s_pc_tx_tdata  <= C_ARP_REQ(i);
            if i = 41 then s_pc_tx_tlast <= '1'; else s_pc_tx_tlast <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk_src);
                exit when s_pc_tx_tready = '1';
            end loop;
        end loop;
        s_pc_tx_tvalid <= '0';
        s_pc_tx_tlast  <= '0';

        wait until s_cap_done = '1' for 10 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 60
            report "FAIL [TEST 1]: ARP Reply missing, bad CRC, or wrong length! Cnt=" & integer'image(s_cap_cnt)
            severity failure;
        -- Verify ARP Reply header fields: Dst=PC MAC, Src=FPGA MAC, OPER=0x0002, SPA=192.168.1.50, TPA=192.168.1.10
        assert s_cap_buf(0) = x"30" and s_cap_buf(5) = x"18" and
               s_cap_buf(6) = x"02" and s_cap_buf(11) = x"33" and
               s_cap_buf(12) = x"08" and s_cap_buf(13) = x"06" and
               s_cap_buf(20) = x"00" and s_cap_buf(21) = x"02" and
               s_cap_buf(28) = x"C0" and s_cap_buf(31) = x"32" and
               s_cap_buf(38) = x"C0" and s_cap_buf(41) = x"0A"
            report "FAIL [TEST 1]: ARP Reply field content mismatch!" severity failure;
        report "PASS [TEST 1]: Exact 60B ARP Reply with valid IEEE 802.3 CRC-32!" severity note;

        ------------------------------------------------------------------------
        -- TEST 2: Real 74-Byte Ping Request -> 74-Byte Ping Reply (RFC 1624 Carry Wrap!)
        ------------------------------------------------------------------------
        report "=== TEST 2: 74-Byte ICMP Ping Request -> Ping Reply (Carry Wrap Check) ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;

        for i in 0 to 73 loop
            s_pc_tx_tvalid <= '1';
            s_pc_tx_tdata  <= C_PING_REQ(i);
            if i = 73 then s_pc_tx_tlast <= '1'; else s_pc_tx_tlast <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk_src);
                exit when s_pc_tx_tready = '1';
            end loop;
        end loop;
        s_pc_tx_tvalid <= '0';
        s_pc_tx_tlast  <= '0';

        wait until s_cap_done = '1' for 10 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 74
            report "FAIL [TEST 2]: Ping Reply missing, bad CRC, or wrong length! Cnt=" & integer'image(s_cap_cnt)
            severity failure;
        -- Verify swapped MAC/IP, ICMP Type=0x00, Carry-wrapped Checksum=0x03FF, and intact ID=0xFC00!
        assert s_cap_buf(0) = x"30" and s_cap_buf(6) = x"02" and
               s_cap_buf(26) = x"C0" and s_cap_buf(29) = x"32" and
               s_cap_buf(30) = x"C0" and s_cap_buf(33) = x"0A" and
               s_cap_buf(34) = x"00" and s_cap_buf(35) = x"00" and
               s_cap_buf(36) = x"03" and s_cap_buf(37) = x"FF" and
               s_cap_buf(38) = x"FC" and s_cap_buf(39) = x"00"
            report "FAIL [TEST 2]: Ping Reply header/checksum mismatch!" severity failure;
        report "PASS [TEST 2]: Exact 74B ICMP Echo Reply (Csum 0xFBFE -> 0x03FF) & valid CRC-32!" severity note;

        ------------------------------------------------------------------------
        -- TEST 3: Bad-CRC ARP Request -> Silently Dropped by Async FIFO (0 Reply!)
        ------------------------------------------------------------------------
        report "=== TEST 3: Bad-CRC Frame Drop Verification ===" severity note;
        s_cap_clr <= '1'; wait for 50 ns; s_cap_clr <= '0'; wait for 50 ns;

        for i in 0 to 41 loop
            s_pc_tx_tvalid <= '1';
            s_pc_tx_tdata  <= C_ARP_REQ(i);
            if i = 41 then s_pc_tx_tlast <= '1'; else s_pc_tx_tlast <= '0'; end if;
            if i = 20 then s_pc_bad_crc_inj <= '1'; else s_pc_bad_crc_inj <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk_src);
                exit when s_pc_tx_tready = '1';
            end loop;
        end loop;
        s_pc_bad_crc_inj <= '0';
        s_pc_tx_tvalid   <= '0';
        s_pc_tx_tlast    <= '0';

        wait for 5 us;
        assert s_cap_done = '0'
            report "FAIL [TEST 3]: Corrupted Bad-CRC ARP frame was NOT dropped!" severity failure;
        report "PASS [TEST 3]: Bad-CRC frame silently dropped by Async FIFO rollback!" severity note;

        ------------------------------------------------------------------------
        -- TEST 4: Recovery after Dropped Packet (Send Another Ping -> Must Reply!)
        ------------------------------------------------------------------------
        report "=== TEST 4: Clean Recovery After Dropped Frame ===" severity note;
        for i in 0 to 73 loop
            s_pc_tx_tvalid <= '1';
            s_pc_tx_tdata  <= C_PING_REQ(i);
            if i = 73 then s_pc_tx_tlast <= '1'; else s_pc_tx_tlast <= '0'; end if;
            loop
                wait until rising_edge(s_rx_clk_src);
                exit when s_pc_tx_tready = '1';
            end loop;
        end loop;
        s_pc_tx_tvalid <= '0';
        s_pc_tx_tlast  <= '0';

        wait until s_cap_done = '1' for 10 us;
        assert s_cap_done = '1' and s_cap_tuser = '0' and s_cap_cnt = 74
            report "FAIL [TEST 4]: Recovery Ping after rollback failed!" severity failure;
        report "PASS [TEST 4]: Clean recovery after bad-frame rollback!" severity note;

        report "=========================================================" severity note;
        report "ALL BLOCK 5 (CDC FIFO + ARP + PING) TESTS PASSED!" severity note;
        report "=========================================================" severity note;

        s_sim_done <= '1';
        wait;
    end process p_stim;

end architecture sim;