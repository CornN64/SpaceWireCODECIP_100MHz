-------------------------------------------------------------------------------
-- Self-checking loopback testbench: ECSS-E-ST-50-12C 11.4 link error recovery.
--
--  1. Normal packet transfer.
--  2. Link reset in the middle of a queued packet: the receiver must get the
--     received part terminated by an EEP, the rest of the interrupted packet is
--     spilled (up to and including its EOP), and the next packet is delivered
--     intact.
--  3. Packet written while the link is disabled: it must be delivered intact
--     once the link is up (a link reset must not clear the FIFOs).
--  4. Link reset after a packet that the host left open (no EOP written yet):
--     EEP on the receive side; on the transmit side the next data written up
--     to the next EOP is the remainder of the interrupted packet and is
--     spilled, the packet after that is delivered.
--
-- Clocks as the reference configuration: 50 MHz system, 100 MHz transmit,
-- ~166 MHz receive.
-------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.STD_LOGIC_ARITH.all;
use IEEE.STD_LOGIC_UNSIGNED.all;
use std.textio.all;

entity tb_link_recovery is
end tb_link_recovery;

architecture sim of tb_link_recovery is
    constant EOP : std_logic_vector(8 downto 0) := "100000000";
    constant EEP : std_logic_vector(8 downto 0) := "100000001";

    signal clock, txClk, rxClk : std_logic := '0';
    signal reset               : std_logic := '1';
    signal txWE                : std_logic := '0';
    signal txD                 : std_logic_vector(8 downto 0) := (others => '0');
    signal txFull              : std_logic;
    signal txCnt, rxCnt        : std_logic_vector(5 downto 0);
    signal rxRE                : std_logic := '0';
    signal rxD                 : std_logic_vector(8 downto 0);
    signal rxFull, rxEmpty     : std_logic;
    signal tickOut             : std_logic;
    signal timeOut             : std_logic_vector(5 downto 0);
    signal cfOut               : std_logic_vector(1 downto 0);
    signal linkDisable         : std_logic := '0';
    signal linkStatus          : std_logic_vector(15 downto 0);
    signal errorStatus         : std_logic_vector(7 downto 0);
    signal credit, outst       : std_logic_vector(5 downto 0);
    signal txAct, rxAct        : std_logic;
    signal dout, sout          : std_logic;
    signal stats               : std_logic_vector(255 downto 0);
    signal done                : boolean := false;

    type   buffer_t is array (0 to 1023) of std_logic_vector(8 downto 0);
    signal rxBuf : buffer_t;
    signal rxN   : integer := 0;

    function hex(v : std_logic_vector(8 downto 0)) return string is
        constant h : string(1 to 16) := "0123456789ABCDEF";
        variable n : integer := conv_integer(v);
    begin
        if v = EOP then return "EOP"; elsif v = EEP then return "EEP"; end if;
        return h(n / 16 + 1) & h(n mod 16 + 1);
    end;

    procedure say(s : string) is
        variable l : line;
    begin
        write(l, now, right, 12); write(l, string'("  ") & s); writeline(output, l);
    end;
begin
    clock <= not clock after 10 ns when not done;  -- 50 MHz
    txClk <= not txClk after 5 ns  when not done;  -- 100 MHz
    rxClk <= not rxClk after 3 ns  when not done;  -- ~166 MHz

    dut : entity work.SpaceWireCODECIP
        generic map (LoopBack => 1)
        port map (
            clock => clock, transmitClock => txClk, receiveClock => rxClk, reset => reset,
            transmitFIFOWriteEnable => txWE, transmitFIFODataIn => txD, transmitFIFOFull => txFull,
            transmitFIFODataCount => txCnt, receiveFIFOReadEnable => rxRE, receiveFIFODataOut => rxD,
            receiveFIFOFull => rxFull, receiveFIFOEmpty => rxEmpty, receiveFIFODataCount => rxCnt,
            tickIn => '0', timeIn => "000000", controlFlagsIn => "00",
            tickOut => tickOut, timeOut => timeOut, controlFlagsOut => cfOut,
            linkStart => '1', linkDisable => linkDisable, autoStart => '1',
            linkStatus => linkStatus, errorStatus => errorStatus,
            transmitClockDivideValue => "000100",  -- 100 MHz / 5 = 20 Mb/s in Run
            creditCount => credit, outstandingCount => outst,
            transmitActivity => txAct, receiveActivity => rxAct,
            dout => dout, sout => sout, din => '0', sin => '0',
            statisticalInformation => stats, statisticalInformationClear => '0');

    -- Host side reader: drains the receive FIFO into rxBuf.
    reader : process (clock)
        variable st : integer := 0;
    begin
        if rising_edge(clock) then
            case st is
                when 0 =>
                    if rxEmpty = '0' and reset = '0' then rxRE <= '1'; st := 1; end if;
                when 1 =>
                    rxRE <= '0'; st := 2;
                when others =>
                    rxBuf(rxN) <= rxD; rxN <= rxN + 1; st := 0;
            end case;
        end if;
    end process;

    stimulus : process
        variable errors : integer := 0;
        variable s, p   : integer;

        procedure wr(d : std_logic_vector(8 downto 0)) is
        begin
            wait until rising_edge(clock);
            txWE <= '1'; txD <= d;
            wait until rising_edge(clock);
            txWE <= '0';
        end;

        procedure waitRun is
        begin
            while linkStatus(5) /= '1' loop wait until rising_edge(clock); end loop;
        end;

        procedure linkReset is
        begin
            wait until rising_edge(clock); linkDisable <= '1';
            while linkStatus(5) /= '0' loop wait until rising_edge(clock); end loop;
            wait for 1 us; wait until rising_edge(clock); linkDisable <= '0';
            waitRun;
        end;

        procedure check(i : integer; v : std_logic_vector(8 downto 0); what : string) is
        begin
            if i >= rxN then
                say("ERROR " & what & ": missing character " & integer'image(i) & ", expected " & hex(v));
                errors := errors + 1;
            elsif rxBuf(i) /= v then
                say("ERROR " & what & ": character " & integer'image(i) & " = " & hex(rxBuf(i)) & ", expected " & hex(v));
                errors := errors + 1;
            end if;
        end;

        procedure dump(from : integer) is
            variable l : line;
        begin
            write(l, string'("              received:"));
            for i in from to rxN - 1 loop write(l, string'(" ") & hex(rxBuf(i))); end loop;
            writeline(output, l);
        end;
    begin
        wait for 200 ns; reset <= '0';
        waitRun; say("link up");

        ---------------------------------------------------------------- 1
        say("1: normal packet");
        s := rxN;
        for i in 1 to 10 loop wr('0' & conv_std_logic_vector(i, 8)); end loop;
        wr(EOP);
        wait for 15 us; dump(s);
        for i in 1 to 10 loop check(s + i - 1, '0' & conv_std_logic_vector(i, 8), "1"); end loop;
        check(s + 10, EOP, "1");
        if rxN /= s + 11 then say("ERROR 1: extra characters"); errors := errors + 1; end if;

        ---------------------------------------------------------------- 2
        say("2: link reset in the middle of a queued 40-byte packet");
        s := rxN;
        for i in 1 to 40 loop wr('0' & conv_std_logic_vector(i, 8)); end loop;
        wr(EOP);
        wait for 5 us;
        linkReset; say("link up again");
        wr("010100001"); wr("010100010"); wr(EOP);   -- A1 A2 EOP
        wait for 10 us; dump(s);
        p := -1;
        for i in s to rxN - 1 loop
            if rxBuf(i) = EEP then p := i; exit; end if;
        end loop;
        if p < 0 then
            say("ERROR 2: no EEP terminating the interrupted packet"); errors := errors + 1;
        else
            if p = s or p - s >= 40 then
                say("ERROR 2: link reset did not interrupt the packet, adjust timing"); errors := errors + 1;
            end if;
            for i in s to p - 1 loop check(i, '0' & conv_std_logic_vector(i - s + 1, 8), "2 prefix"); end loop;
            check(p + 1, "010100001", "2 next packet");
            check(p + 2, "010100010", "2 next packet");
            check(p + 3, EOP, "2 next packet");
            if rxN /= p + 4 then say("ERROR 2: extra characters"); errors := errors + 1; end if;
        end if;

        ---------------------------------------------------------------- 3
        say("3: packet written while the link is disabled");
        s := rxN;
        wait until rising_edge(clock); linkDisable <= '1';
        while linkStatus(5) /= '0' loop wait until rising_edge(clock); end loop;
        wr("010110001"); wr("010110010"); wr("010110011"); wr(EOP);   -- B1 B2 B3 EOP
        wait for 2 us; wait until rising_edge(clock); linkDisable <= '0';
        waitRun;
        wait for 10 us; dump(s);
        check(s,     "010110001", "3"); check(s + 1, "010110010", "3");
        check(s + 2, "010110011", "3"); check(s + 3, EOP, "3");
        if rxN /= s + 4 then say("ERROR 3: extra characters"); errors := errors + 1; end if;

        ---------------------------------------------------------------- 4
        say("4: link reset while the host has left a packet open (no EOP)");
        s := rxN;
        wr("011000001"); wr("011000010");             -- C1 C2 (no EOP)
        wait for 5 us;
        linkReset; say("link up again");
        wr("011010001"); wr("011010010"); wr(EOP);    -- D1 D2 EOP: remainder, spilled
        wr("011100001"); wr(EOP);                     -- E1 EOP: delivered
        wait for 10 us; dump(s);
        check(s,     "011000001", "4"); check(s + 1, "011000010", "4"); check(s + 2, EEP, "4");
        check(s + 3, "011100001", "4"); check(s + 4, EOP, "4");
        if rxN /= s + 5 then say("ERROR 4: extra characters"); errors := errors + 1; end if;

        ----------------------------------------------------------------
        if errors = 0 then
            say("TEST PASSED");
        else
            say("TEST FAILED: " & integer'image(errors) & " error(s)");
        end if;
        done <= true;
        wait;
    end process;
end sim;
