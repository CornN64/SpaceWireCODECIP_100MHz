-------------------------------------------------------------------------------
-- Self-checking testbench: two codecs connected back to back, each with its
-- own, unrelated clocks (no common clock edges), with wire delay.
--
--   node A: system 50 MHz, transmit 100 MHz, receive ~166 MHz, link 100 Mb/s
--   node B: system 40 MHz, transmit  80 MHz, receive  150 MHz, link  80 Mb/s
--
--  1. Node B holds linkDisable with linkStart set: B must stay in Ready and
--     never send NULLs (ECSS-E-ST-50-12C 8.5.2.4 [Link Enabled] guard).
--  2. Link start (A autoStart, B linkStart), then random packets in both
--     directions at full rate. Node B reads its receive FIFO slowly, so flow
--     control (FCT / credit) has to throttle node A. All data must arrive
--     unchanged, with no error status and no link drop.
--  3. Time-codes from A to B: every TICK_IN gives a TICK_OUT with the same
--     time value and control flags (ECSS-E-ST-50-12C 8.12).
--  4. Statistics of both nodes agree with the traffic sent.
-------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.STD_LOGIC_ARITH.all;
use IEEE.STD_LOGIC_UNSIGNED.all;
use IEEE.MATH_REAL.all;
use std.textio.all;

entity tb_two_nodes is
end tb_two_nodes;

architecture sim of tb_two_nodes is
    constant EOP       : std_logic_vector(8 downto 0) := "100000000";
    constant N_PACKETS : integer := 25;
    constant WIRE      : time := 1.3 ns;

    type   buffer_t is array (0 to 8191) of std_logic_vector(8 downto 0);

    -- node A
    signal clkA, txClkA, rxClkA : std_logic := '0';
    signal txWEA, rxREA         : std_logic := '0';
    signal txDA                 : std_logic_vector(8 downto 0) := (others => '0');
    signal txFullA, rxFullA, rxEmptyA : std_logic;
    signal txCntA, rxCntA       : std_logic_vector(5 downto 0);
    signal rxDA                 : std_logic_vector(8 downto 0);
    signal tickInA              : std_logic := '0';
    signal timeInA              : std_logic_vector(5 downto 0) := (others => '0');
    signal flagsInA             : std_logic_vector(1 downto 0) := (others => '0');
    signal tickOutA             : std_logic;
    signal timeOutA             : std_logic_vector(5 downto 0);
    signal flagsOutA            : std_logic_vector(1 downto 0);
    signal statusA              : std_logic_vector(15 downto 0);
    signal errorA               : std_logic_vector(7 downto 0);
    signal creditA, outstA      : std_logic_vector(5 downto 0);
    signal txActA, rxActA       : std_logic;
    signal doutA, soutA         : std_logic;
    signal statsA               : std_logic_vector(255 downto 0);

    -- node B
    signal clkB, txClkB, rxClkB : std_logic := '0';
    signal txWEB, rxREB         : std_logic := '0';
    signal txDB                 : std_logic_vector(8 downto 0) := (others => '0');
    signal txFullB, rxFullB, rxEmptyB : std_logic;
    signal txCntB, rxCntB       : std_logic_vector(5 downto 0);
    signal rxDB                 : std_logic_vector(8 downto 0);
    signal tickOutB             : std_logic;
    signal timeOutB             : std_logic_vector(5 downto 0);
    signal flagsOutB            : std_logic_vector(1 downto 0);
    signal linkDisableB         : std_logic := '1';
    signal statusB              : std_logic_vector(15 downto 0);
    signal errorB               : std_logic_vector(7 downto 0);
    signal creditB, outstB      : std_logic_vector(5 downto 0);
    signal txActB, rxActB       : std_logic;
    signal doutB, soutB         : std_logic;
    signal statsB               : std_logic_vector(255 downto 0);

    -- wires
    signal dAB, sAB, dBA, sBA   : std_logic;

    signal reset                : std_logic := '1';
    signal done                 : boolean := false;
    signal linkUp               : boolean := false;
    signal slowReaderB          : boolean := true;

    signal sentA, recvA, sentB, recvB : buffer_t;
    signal nSentA, nRecvA, nSentB, nRecvB : integer := 0;
    signal sentAllA, sentAllB   : boolean := false;
    signal nTicksSent, nTicksReceived, nTickErrors : integer := 0;
    signal nErrorStatus, nLinkDrops : integer := 0;
    signal maxRxCountB          : integer := 0;

    procedure say(s : string) is
        variable l : line;
    begin
        write(l, now, right, 12); write(l, string'("  ") & s); writeline(output, l);
    end;

    function stat(s : std_logic_vector(255 downto 0); i : integer) return integer is
    begin
        return conv_integer(s(i * 32 + 31 downto i * 32));
    end;
    -- statistics word index
    constant TX_EOP : integer := 0; constant RX_EOP : integer := 1;
    constant TX_EEP : integer := 2; constant RX_EEP : integer := 3;
    constant TX_BYTE : integer := 4; constant RX_BYTE : integer := 5;
    constant LINK_UP : integer := 6; constant LINK_DOWN : integer := 7;
begin
    clkA   <= not clkA   after 10 ns    when not done;
    txClkA <= not txClkA after 5 ns     when not done;
    rxClkA <= not rxClkA after 3 ns     when not done;
    clkB   <= not clkB   after 12.5 ns  when not done;
    txClkB <= not txClkB after 6.25 ns  when not done;
    rxClkB <= not rxClkB after 3.333 ns when not done;

    dAB <= doutA after WIRE; sAB <= soutA after WIRE;
    dBA <= doutB after WIRE; sBA <= soutB after WIRE;

    nodeA : entity work.SpaceWireCODECIP
        port map (
            clock => clkA, transmitClock => txClkA, receiveClock => rxClkA, reset => reset,
            transmitFIFOWriteEnable => txWEA, transmitFIFODataIn => txDA, transmitFIFOFull => txFullA,
            transmitFIFODataCount => txCntA, receiveFIFOReadEnable => rxREA, receiveFIFODataOut => rxDA,
            receiveFIFOFull => rxFullA, receiveFIFOEmpty => rxEmptyA, receiveFIFODataCount => rxCntA,
            tickIn => tickInA, timeIn => timeInA, controlFlagsIn => flagsInA,
            tickOut => tickOutA, timeOut => timeOutA, controlFlagsOut => flagsOutA,
            linkStart => '0', linkDisable => '0', autoStart => '1',
            linkStatus => statusA, errorStatus => errorA,
            transmitClockDivideValue => "000000",   -- 100 MHz / 1 = 100 Mb/s
            creditCount => creditA, outstandingCount => outstA,
            transmitActivity => txActA, receiveActivity => rxActA,
            dout => doutA, sout => soutA, din => dBA, sin => sBA,
            statisticalInformation => statsA, statisticalInformationClear => '0');

    nodeB : entity work.SpaceWireCODECIP
        port map (
            clock => clkB, transmitClock => txClkB, receiveClock => rxClkB, reset => reset,
            transmitFIFOWriteEnable => txWEB, transmitFIFODataIn => txDB, transmitFIFOFull => txFullB,
            transmitFIFODataCount => txCntB, receiveFIFOReadEnable => rxREB, receiveFIFODataOut => rxDB,
            receiveFIFOFull => rxFullB, receiveFIFOEmpty => rxEmptyB, receiveFIFODataCount => rxCntB,
            tickIn => '0', timeIn => "000000", controlFlagsIn => "00",
            tickOut => tickOutB, timeOut => timeOutB, controlFlagsOut => flagsOutB,
            linkStart => '1', linkDisable => linkDisableB, autoStart => '0',
            linkStatus => statusB, errorStatus => errorB,
            transmitClockDivideValue => "000000",   -- 80 MHz / 1 = 80 Mb/s
            creditCount => creditB, outstandingCount => outstB,
            transmitActivity => txActB, receiveActivity => rxActB,
            dout => doutB, sout => soutB, din => dAB, sin => sAB,
            statisticalInformation => statsB, statisticalInformationClear => '0');

    ----------------------------------------------------------------------
    -- Packet writers: random packets of 1..100 bytes, each ended by EOP.
    ----------------------------------------------------------------------
    writerA : process
        variable s1 : positive := 11; variable s2 : positive := 17;
        variable r  : real;
        variable len : integer;
        procedure put(d : std_logic_vector(8 downto 0)) is
        begin
            wait until rising_edge(clkA) and txFullA = '0';
            txWEA <= '1'; txDA <= d;
            sentA(nSentA) <= d; nSentA <= nSentA + 1;
            wait until rising_edge(clkA);
            txWEA <= '0';
        end;
    begin
        wait until linkUp;
        for p in 1 to N_PACKETS loop
            uniform(s1, s2, r); len := 1 + integer(trunc(r * 100.0));
            for i in 1 to len loop
                uniform(s1, s2, r);
                put('0' & conv_std_logic_vector(integer(trunc(r * 256.0)), 8));
            end loop;
            put(EOP);
        end loop;
        sentAllA <= true;
        wait;
    end process;

    writerB : process
        variable s1 : positive := 23; variable s2 : positive := 5;
        variable r  : real;
        variable len : integer;
        procedure put(d : std_logic_vector(8 downto 0)) is
        begin
            wait until rising_edge(clkB) and txFullB = '0';
            txWEB <= '1'; txDB <= d;
            sentB(nSentB) <= d; nSentB <= nSentB + 1;
            wait until rising_edge(clkB);
            txWEB <= '0';
        end;
    begin
        wait until linkUp;
        for p in 1 to N_PACKETS loop
            uniform(s1, s2, r); len := 1 + integer(trunc(r * 100.0));
            for i in 1 to len loop
                uniform(s1, s2, r);
                put('0' & conv_std_logic_vector(integer(trunc(r * 256.0)), 8));
            end loop;
            put(EOP);
        end loop;
        sentAllB <= true;
        wait;
    end process;

    ----------------------------------------------------------------------
    -- Readers. Node A reads at full speed; node B reads one character
    -- every 500 ns while slowReaderB, so its receive FIFO fills up.
    ----------------------------------------------------------------------
    readerA : process (clkA)
        variable st : integer := 0;
    begin
        if rising_edge(clkA) then
            case st is
                when 0 => if rxEmptyA = '0' and reset = '0' then rxREA <= '1'; st := 1; end if;
                when 1 => rxREA <= '0'; st := 2;
                when others => recvA(nRecvA) <= rxDA; nRecvA <= nRecvA + 1; st := 0;
            end case;
        end if;
    end process;

    readerB : process
    begin
        wait until rising_edge(clkB);
        if rxEmptyB = '0' and reset = '0' then
            rxREB <= '1';
            wait until rising_edge(clkB); rxREB <= '0';
            wait until rising_edge(clkB);
            recvB(nRecvB) <= rxDB; nRecvB <= nRecvB + 1;
            if slowReaderB then wait for 500 ns; end if;
        end if;
    end process;

    ----------------------------------------------------------------------
    -- Time-codes A -> B.
    ----------------------------------------------------------------------
    tickA : process
    begin
        wait until linkUp;
        for t in 1 to 40 loop
            wait for 4 us;
            wait until rising_edge(clkA);
            tickInA <= '1'; timeInA <= conv_std_logic_vector(t mod 64, 6);
            flagsInA <= conv_std_logic_vector(t mod 4, 2);
            nTicksSent <= nTicksSent + 1;
            wait until rising_edge(clkA);
            tickInA <= '0';
            timeInA <= (others => '0'); flagsInA <= "00";  -- changes right after TICK_IN
        end loop;
        wait;
    end process;

    tickMonitorB : process (clkB)
    begin
        if rising_edge(clkB) then
            if tickOutB = '1' then
                if conv_integer(timeOutB) /= (nTicksReceived + 1) mod 64 or
                   conv_integer(flagsOutB) /= (nTicksReceived + 1) mod 4 then
                    nTickErrors <= nTickErrors + 1;
                end if;
                nTicksReceived <= nTicksReceived + 1;
            end if;
        end if;
    end process;

    ----------------------------------------------------------------------
    -- Error status and link drops while the link is up.
    ----------------------------------------------------------------------
    errorMonitor : process (clkA)
    begin
        if rising_edge(clkA) and linkUp then
            if errorA /= x"00" or errorB /= x"00" then nErrorStatus <= nErrorStatus + 1; end if;
            if statusA(5) = '0' or statusB(5) = '0' then nLinkDrops <= nLinkDrops + 1; end if;
            if conv_integer(rxCntB) > maxRxCountB then maxRxCountB <= conv_integer(rxCntB); end if;
        end if;
    end process;

    ----------------------------------------------------------------------
    stimulus : process
        variable errors : integer := 0;
        procedure check(ok : boolean; what : string) is
        begin
            if ok then say("ok    " & what); else say("ERROR " & what); errors := errors + 1; end if;
        end;
        procedure compare(sent, recv : buffer_t; nSent, nRecv : integer; what : string) is
            variable first : integer := -1;
        begin
            for i in 0 to nSent - 1 loop
                if i >= nRecv or sent(i) /= recv(i) then first := i; exit; end if;
            end loop;
            check(first < 0 and nSent = nRecv,
                  what & ": " & integer'image(nRecv) & " of " & integer'image(nSent) &
                  " characters received unchanged");
            if first >= 0 then say("      first difference at character " & integer'image(first)); end if;
        end;
        variable sendingSeen : boolean := false;
    begin
        wait for 300 ns; reset <= '0';

        -- 1. B: linkStart with linkDisable.
        for i in 1 to 2500 loop  -- 50 us
            wait until rising_edge(clkB);
            if statusB(2) = '1' or statusB(0) = '1' then sendingSeen := true; end if;
        end loop;
        check(not sendingSeen and statusA(5) = '0',
              "1: linkDisable with linkStart: node B stays in Ready, sends nothing");

        -- 2. link start.
        linkDisableB <= '0';
        wait until statusA(5) = '1' and statusB(5) = '1' for 100 us;
        check(statusA(5) = '1' and statusB(5) = '1', "2: link up (both nodes in Run)");
        linkUp <= true;

        wait until sentAllA and sentAllB for 2 ms;
        wait for 100 us;
        check(maxRxCountB >= 48 and maxRxCountB <= 56,
              "2: flow control: node B receive FIFO filled to " & integer'image(maxRxCountB) & " (48..56), never overflowed");
        slowReaderB <= false;
        wait until (nRecvB = nSentA and nRecvA = nSentB) for 2 ms;
        wait for 20 us;

        compare(sentA, recvB, nSentA, nRecvB, "2: A -> B");
        compare(sentB, recvA, nSentB, nRecvA, "2: B -> A");
        check(nErrorStatus = 0, "2: no error status bits while the link is up");
        check(nLinkDrops = 0, "2: no link drop");

        -- 3. time-codes.
        check(nTicksReceived = nTicksSent and nTickErrors = 0,
              "3: " & integer'image(nTicksReceived) & " of " & integer'image(nTicksSent) &
              " time-codes received with correct time and control flags");

        -- 4. statistics.
        check(stat(statsA, TX_BYTE) = stat(statsB, RX_BYTE) and stat(statsB, TX_BYTE) = stat(statsA, RX_BYTE) and
              stat(statsA, TX_EOP) = N_PACKETS and stat(statsB, RX_EOP) = N_PACKETS and
              stat(statsB, TX_EOP) = N_PACKETS and stat(statsA, RX_EOP) = N_PACKETS and
              stat(statsA, TX_BYTE) = nSentA - N_PACKETS and stat(statsB, TX_BYTE) = nSentB - N_PACKETS,
              "4: byte and EOP counters match the traffic (A->B " & integer'image(stat(statsA, TX_BYTE)) &
              " bytes, B->A " & integer'image(stat(statsB, TX_BYTE)) & " bytes)");
        check(stat(statsA, LINK_UP) = 1 and stat(statsB, LINK_UP) = 1 and
              stat(statsA, LINK_DOWN) = 0 and stat(statsB, LINK_DOWN) = 0,
              "4: LinkUpCount 1, LinkDownCount 0 on both nodes");

        if errors = 0 then
            say("TEST PASSED");
        else
            say("TEST FAILED: " & integer'image(errors) & " error(s)");
        end if;
        done <= true;
        wait;
    end process;
end sim;
