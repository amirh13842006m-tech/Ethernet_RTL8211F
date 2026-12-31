--------------------------------------------------------------------------------
-- Module Name : tb_phy_mdio_ctrl
-- Description : Self-checking testbench for Block 2 (mdio_master + phy_mdio_ctrl).
--               Includes a realistic RTL8211F MDIO Slave model with t6 output
--               delay and external 1.5k pull-up resistor ('H').
--
--               Verifies:
--                 1) Auto PHYID1 (0x001C) & PHYID2 (0xC916) discovery
--                 2) Initial link status & speed (1000M Full-Duplex)
--                 3) Live periodic polling when link switches to 100M Half-Duplex
--                 4) Arbitrary user Write & Readback (Page Select Reg 0x1F)
--                 5) Missing-PHY / No-ACK error detection (o_usr_ack_err = '1')
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_phy_mdio_ctrl is
end entity tb_phy_mdio_ctrl;

architecture sim of tb_phy_mdio_ctrl is

    constant C_CLK_PERIOD : time := 10 ns; -- 100 MHz
    constant C_SLAVE_ADDR : integer := 1;  -- Real RTL8211F strap address (responds to 1 and broadcast 0)

    signal s_sim_done     : std_logic := '0';
    signal s_clk          : std_logic := '0';
    signal s_rst          : std_logic := '1';
    signal s_phy_ready    : std_logic := '0';

    -- User port signals
    signal s_usr_req      : std_logic := '0';
    signal s_usr_wr_rd_n  : std_logic := '0';
    signal s_usr_reg_addr : std_logic_vector(4 downto 0)  := (others => '0');
    signal s_usr_wdata    : std_logic_vector(15 downto 0) := (others => '0');
    signal s_usr_rdata    : std_logic_vector(15 downto 0);
    signal s_usr_busy     : std_logic;
    signal s_usr_done     : std_logic;
    signal s_usr_ack_err  : std_logic;

    -- PHY status outputs
    signal s_phy_id1      : std_logic_vector(15 downto 0);
    signal s_phy_id2      : std_logic_vector(15 downto 0);
    signal s_phy_id_ok    : std_logic;
    signal s_aneg_done    : std_logic;
    signal s_link_up      : std_logic;
    signal s_link_duplex  : std_logic;
    signal s_link_speed   : std_logic_vector(1 downto 0);

    -- Physical MDIO/MDC bus
    signal s_mdc          : std_logic;
    signal s_mdio_i       : std_logic;
    signal s_mdio_o       : std_logic;
    signal s_mdio_t       : std_logic;
    signal s_mdio_bus     : std_logic;

    -- RTL8211F Slave simulation controls
    signal s_phy_mdio_drv : std_logic := 'Z';
    signal s_slave_enable : std_logic := '1'; -- Set '0' to test missing-PHY ACK error
    signal s_sim_physr    : std_logic_vector(15 downto 0) := x"002C"; -- Link=1, FullDuplex=1, Speed="10"(1000M)

begin

    -- 100 MHz system clock
    p_clk : process
    begin
        while s_sim_done = '0' loop
            s_clk <= '0';
            wait for C_CLK_PERIOD / 2;
            s_clk <= '1';
            wait for C_CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_clk;

    -- Instantiate DUT (fast MDC = 5 MHz and poll interval = 20 us for brisk simulation)
    u_dut : entity work.phy_mdio_ctrl
        generic map (
            G_CLK_FREQ_HZ      => 100_000_000,
            G_MDC_FREQ_HZ      => 2_000_000, -- Real 2 MHz IEEE 802.3 MDC timing
            G_PHY_ADDR         => 0,         -- RTL8211F broadcast address (0)
            G_EXPECTED_PHYID1  => 16#001C#,
            G_STATUS_REG_ADDR  => 26,        -- 0x1A PHYSR
            G_POLL_ENABLE      => 1,
            G_POLL_INTERVAL_US => 20         -- 20 us for fast simulation
        )
        port map (
            i_clk          => s_clk,
            i_rst          => s_rst,
            i_phy_ready    => s_phy_ready,
            i_usr_req      => s_usr_req,
            i_usr_wr_rd_n  => s_usr_wr_rd_n,
            i_usr_reg_addr => s_usr_reg_addr,
            i_usr_wdata    => s_usr_wdata,
            o_usr_rdata    => s_usr_rdata,
            o_usr_busy     => s_usr_busy,
            o_usr_done     => s_usr_done,
            o_usr_ack_err  => s_usr_ack_err,
            o_phy_id1      => s_phy_id1,
            o_phy_id2      => s_phy_id2,
            o_phy_id_ok    => s_phy_id_ok,
            o_aneg_done    => s_aneg_done,
            o_link_up      => s_link_up,
            o_link_duplex  => s_link_duplex,
            o_link_speed   => s_link_speed,
            o_mdc          => s_mdc,
            i_mdio_i       => s_mdio_i,
            o_mdio_o       => s_mdio_o,
            o_mdio_t       => s_mdio_t
        );

    -- External bidirectional MDIO bus with 1.5k pull-up ('H') and FPGA IOBUF model
    s_mdio_bus <= s_mdio_o when s_mdio_t = '0' else 'Z';
    s_mdio_bus <= s_phy_mdio_drv;
    s_mdio_bus <= 'H';
    s_mdio_i   <= to_X01(s_mdio_bus);

    -- Realistic RTL8211F MDIO Slave Model (Clause 22 with 80 ns t6 output delay)
    p_rtl8211f_slave : process(s_mdc)
        type t_reg_file is array (0 to 31) of std_logic_vector(15 downto 0);
        variable v_regs      : t_reg_file := (
            0      => x"1140", -- BMCR: 1000M, Full Duplex, ANE=1
            1      => x"796D", -- BMSR: Link Up, AN Complete (bit 5 = '1')
            2      => x"001C", -- PHYID1: Realtek OUI MSB
            3      => x"C916", -- PHYID2: RTL8211F Model & Rev
            26     => x"002C", -- PHYSR:  Link=1, Full, 1000M
            others => x"0000"
        );
        variable v_state     : integer := 0; -- 0=PRE/ST0, 1=ST1, 2=HEADER(12b), 3=TA1, 4=TA2, 5=DATA(16b)
        variable v_ones_cnt  : integer := 0;
        variable v_bit_idx   : integer := 0;
        variable v_hdr       : std_logic_vector(11 downto 0) := (others => '0'); -- OP(2) & PHYAD(5) & REGAD(5)
        variable v_op        : std_logic_vector(1 downto 0)  := "00";
        variable v_phyad     : integer := 0;
        variable v_regad     : integer := 0;
        variable v_addr_hit  : std_logic := '0';
        variable v_data_buf  : std_logic_vector(15 downto 0) := (others => '0');
        variable v_in_bit    : std_logic := '1';
    begin
        if rising_edge(s_mdc) then
            -- Keep live simulated PHYSR synchronized
            v_regs(26) := s_sim_physr;
            v_in_bit   := to_X01(s_mdio_bus);

            case v_state is
                when 0 =>
                    s_phy_mdio_drv <= 'Z' after 50 ns;
                    if v_in_bit = '1' then
                        if v_ones_cnt < 32 then
                            v_ones_cnt := v_ones_cnt + 1;
                        end if;
                    elsif (v_in_bit = '0') and (v_ones_cnt >= 32) then
                        -- Detected ST[1] = '0' after 32-bit preamble
                        v_ones_cnt := 0;
                        v_state    := 1;
                    else
                        v_ones_cnt := 0;
                    end if;

                when 1 =>
                    if v_in_bit = '1' then
                        -- Valid ST[0] = '1'
                        v_bit_idx := 0;
                        v_state   := 2;
                    else
                        v_state   := 0;
                    end if;

                when 2 =>
                    -- Capture OP(2), PHYAD(5), REGAD(5) = 12 bits
                    v_hdr := v_hdr(10 downto 0) & v_in_bit;
                    if v_bit_idx = 11 then
                        v_op    := v_hdr(11 downto 10);
                        v_phyad := to_integer(unsigned(v_hdr(9 downto 5)));
                        v_regad := to_integer(unsigned(v_hdr(4 downto 0)));
                        if (s_slave_enable = '1') and ((v_phyad = C_SLAVE_ADDR) or (v_phyad = 0)) then
                            v_addr_hit := '1';
                        else
                            v_addr_hit := '0';
                        end if;
                        v_state := 3;
                    else
                        v_bit_idx := v_bit_idx + 1;
                    end if;

                when 3 =>
                    -- TA1 rising edge
                    if (v_op = "10") and (v_addr_hit = '1') then
                        -- Read: drive TA2 = '0' after realistic t6 delay (80 ns)
                        s_phy_mdio_drv <= '0' after 80 ns;
                        v_data_buf     := v_regs(v_regad);
                    end if;
                    v_state := 4;

                when 4 =>
                    -- TA2 rising edge
                    if (v_op = "10") and (v_addr_hit = '1') then
                        -- Read: drive DATA[15] after t6 delay
                        s_phy_mdio_drv <= v_data_buf(15) after 80 ns;
                    end if;
                    v_bit_idx := 15;
                    v_state   := 5;

                when 5 =>
                    if v_op = "10" then
                        -- Read data phase
                        if v_bit_idx = 0 then
                            -- Release bus after DATA[0] rising edge
                            s_phy_mdio_drv <= 'Z' after 80 ns;
                            v_state        := 0;
                        else
                            v_bit_idx := v_bit_idx - 1;
                            if v_addr_hit = '1' then
                                s_phy_mdio_drv <= v_data_buf(v_bit_idx) after 80 ns;
                            end if;
                        end if;
                    elsif v_op = "01" then
                        -- Write data phase
                        v_data_buf := v_data_buf(14 downto 0) & v_in_bit;
                        if v_bit_idx = 0 then
                            if v_addr_hit = '1' then
                                v_regs(v_regad) := v_data_buf;
                            end if;
                            v_state := 0;
                        else
                            v_bit_idx := v_bit_idx - 1;
                        end if;
                    else
                        v_state := 0;
                    end if;

                when others =>
                    v_state := 0;
            end case;
        end if;
    end process p_rtl8211f_slave;

    -- Automated test sequence
    p_stim : process
    begin
        ------------------------------------------------------------------------
        -- TEST 1: Startup Discovery (PHYID1, PHYID2, BMSR, PHYSR)
        ------------------------------------------------------------------------
        report "=== TEST 1: Auto PHYID Discovery & Initial Link Poll ===" severity note;
        s_rst       <= '1';
        s_phy_ready <= '0';
        wait for 100 ns;
        s_rst       <= '0';
        wait for 100 ns;

        -- Assert PHY ready (as Block 1 does after 35ms settle)
        s_phy_ready <= '1';

        -- Wait for initial 4 reads (ID1, ID2, BMSR, PHYSR) to finish (~140 us at 2 MHz MDC)
        wait until s_usr_busy = '0' for 300 us;
        assert s_usr_busy = '0'
            report "FAIL [TEST 1]: Timeout waiting for initial discovery!" severity failure;

        assert s_phy_id1 = x"001C" and s_phy_id2 = x"C916" and s_phy_id_ok = '1'
            report "FAIL [TEST 1]: PHY ID mismatch!" severity failure;
        assert s_aneg_done = '1' and s_link_up = '1' and s_link_duplex = '1' and s_link_speed = "10"
            report "FAIL [TEST 1]: Initial 1000M Full-Duplex link status mismatch!" severity failure;
        report "PASS [TEST 1]: PHYID1=0x001C, PHYID2=0xC916, Link=UP, 1000M Full-Duplex!" severity note;

        ------------------------------------------------------------------------
        -- TEST 2: Live Periodic Polling on Link Speed Change (100M Half-Duplex)
        ------------------------------------------------------------------------
        report "=== TEST 2: Periodic Polling on Speed Change ===" severity note;
        -- Update simulated RTL8211F PHYSR: Link=1 (bit2), Half-Duplex=0 (bit3), Speed="01" (100M) -> 0x0014
        s_sim_physr <= x"0014";

        wait until s_link_speed = "01" for 200 us;
        assert s_link_up = '1' and s_link_duplex = '0' and s_link_speed = "01"
            report "FAIL [TEST 2]: Periodic poller did not detect 100M Half-Duplex!" severity failure;
        report "PASS [TEST 2]: Poller detected speed change to 100M Half-Duplex!" severity note;

        ------------------------------------------------------------------------
        -- TEST 3: User Register Write & Readback (Page Select Reg 0x1F = 0x0D04)
        ------------------------------------------------------------------------
        report "=== TEST 3: User Register Write & Readback ===" severity note;
        wait until s_usr_busy = '0' for 200 us;
        wait until rising_edge(s_clk);
        s_usr_wr_rd_n  <= '1'; -- Write
        s_usr_reg_addr <= "11111"; -- Reg 0x1F (EPAGSR)
        s_usr_wdata    <= x"0D04"; -- LED Control Page
        s_usr_req      <= '1';
        wait until rising_edge(s_clk);
        s_usr_req      <= '0';

        wait until s_usr_done = '1' for 100 us;
        assert s_usr_done = '1'
            report "FAIL [TEST 3]: Timeout on user Write!" severity failure;

        -- Read back Reg 0x1F
        wait until s_usr_busy = '0' for 100 us;
        wait until rising_edge(s_clk);
        s_usr_wr_rd_n  <= '0'; -- Read
        s_usr_reg_addr <= "11111";
        s_usr_req      <= '1';
        wait until rising_edge(s_clk);
        s_usr_req      <= '0';

        wait until s_usr_done = '1' for 100 us;
        assert s_usr_done = '1' and s_usr_ack_err = '0' and s_usr_rdata = x"0D04"
            report "FAIL [TEST 3]: Readback mismatch or ACK error!" severity failure;
        report "PASS [TEST 3]: User Write & Readback 0x0D04 verified!" severity note;

        ------------------------------------------------------------------------
        -- TEST 4: Missing-PHY / No-ACK Detection
        ------------------------------------------------------------------------
        report "=== TEST 4: Missing-PHY / No-ACK Error Detection ===" severity note;
        s_slave_enable <= '0'; -- Disconnect slave to simulate bus fault / wrong PHY address
        wait until s_usr_busy = '0' for 100 us;
        wait until rising_edge(s_clk);
        s_usr_wr_rd_n  <= '0'; -- Read
        s_usr_reg_addr <= "00010"; -- Reg 0x02
        s_usr_req      <= '1';
        wait until rising_edge(s_clk);
        s_usr_req      <= '0';

        wait until s_usr_done = '1' for 100 us;
        assert s_usr_done = '1' and s_usr_ack_err = '1'
            report "FAIL [TEST 4]: Missing PHY ACK error was NOT flagged!" severity failure;
        report "PASS [TEST 4]: No-ACK fault correctly flagged (o_usr_ack_err = 1)!" severity note;

        report "=========================================================" severity note;
        report "ALL BLOCK 2 TESTS PASSED SUCCESSFULLY!" severity note;
        report "=========================================================" severity note;

        s_sim_done <= '1';
        wait;
    end process p_stim;

end architecture sim;