-------------------------------------------------------------------------------
-- Self-checking testbench of the link state machine with its timer
-- (ECSS-E-ST-50-12C 8.5.2). Received characters are driven as pulses in the
-- receive clock domain.
--
--  1. The 12.8 us timeout of the Connecting state is counted from entry into
--     Connecting, not from entry into Started.
--  2. A Time-Code received in the Connecting state is a character sequence
--     error (ErrorReset).
--  3. A credit error in the Run state moves to ErrorReset and is counted as
--     a link down transition.
--  4. Leaving Run with linkDisable at any time, also in its first cycle: each
--     Run entry gives exactly one one-cycle link up pulse, each Run exit one
--     link down pulse.
-------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.all;
use std.textio.all;

entity tb_state_machine is
end tb_state_machine;

architecture sim of tb_state_machine is
    signal clock, rxClk : std_logic := '0';
    signal reset        : std_logic := '1';
    signal after6p4us, after12p8us, timer6p4usReset, timer12p8usStart : std_logic;
    signal linkStart, linkDisable : std_logic := '0';
    signal gotTimeCode, gotFCT, gotNCharacter, gotNull : std_logic := '0';
    signal creditError  : std_logic := '0';
    signal enableTransmit, sendNulls, sendFCTs, sendNCharacters, sendTimeCodes : std_logic;
    signal enableReceive, sequenceError, spaceWireReset : std_logic;
    signal linkUp, linkDown, linkUpEnable, nullSync, fctSync : std_logic;

    signal nLinkUp, nLinkDown, nRunEntries, nDoubleUp : integer := 0;
    signal nShortRuns : integer := 0;  -- Run left after its first cycle
    signal sequenceErrorSeen : boolean := false;
    signal clearSeen         : boolean := false;
    signal done              : boolean := false;

    procedure say(s : string) is
        variable l : line;
    begin
        write(l, now, right, 12); write(l, string'("  ") & s); writeline(output, l);
    end;
begin
    clock <= not clock after 10 ns when not done;  -- 50 MHz
    rxClk <= not rxClk after 3 ns  when not done;

    timer : entity work.SpaceWireCODECIPTimer
        generic map (gTimer6p4usValue => 320, gTimer12p8usValue => 640)
        port map (
            clock => clock, reset => reset, timer6p4usReset => timer6p4usReset,
            timer12p8usStart => timer12p8usStart, after6p4us => after6p4us, after12p8us => after12p8us);

    dut : entity work.SpaceWireCODECIPStateMachine
        port map (
            Clock => clock, receiveClock => rxClk, reset => reset,
            after12p8us => after12p8us, after6p4us => after6p4us,
            linkStart => linkStart, linkDisable => linkDisable, autoStart => '0',
            enableTransmit => enableTransmit, sendNulls => sendNulls, sendFCTs => sendFCTs,
            sendNCharacters => sendNCharacters, sendTimeCodes => sendTimeCodes,
            gotTimeCode => gotTimeCode, gotFCT => gotFCT, gotNCharacter => gotNCharacter,
            gotNull => gotNull, gotBit => '1', creditError => creditError, receiveError => '0',
            enableReceive => enableReceive, characterSequenceError => sequenceError,
            spaceWireResetOut => spaceWireReset, FIFOAvailable => '1',
            timer6p4usReset => timer6p4usReset, timer12p8usStart => timer12p8usStart,
            linkUpTransitionSynchronize => linkUp, linkDownTransitionSynchronize => linkDown,
            linkUpEnable => linkUpEnable, nullSynchronize => nullSync, fctSynchronize => fctSync);

    monitor : process (clock)
        variable lastUp, lastRun : std_logic := '0';
        variable runCycles : integer := 0;
    begin
        if rising_edge(clock) then
            if linkUp = '1' then nLinkUp <= nLinkUp + 1; end if;
            if linkDown = '1' then nLinkDown <= nLinkDown + 1; end if;
            if linkUp = '1' and lastUp = '1' then nDoubleUp <= nDoubleUp + 1; end if;
            if sendNCharacters = '1' and lastRun = '0' then nRunEntries <= nRunEntries + 1; end if;
            if sendNCharacters = '1' then
                runCycles := runCycles + 1;
            elsif lastRun = '1' then
                if runCycles = 1 then nShortRuns <= nShortRuns + 1; end if;
                runCycles := 0;
            end if;
            lastUp := linkUp; lastRun := sendNCharacters;
            if clearSeen then
                sequenceErrorSeen <= false;
            elsif sequenceError = '1' then
                sequenceErrorSeen <= true;
            end if;
        end if;
    end process;

    stimulus : process
        variable errors : integer := 0;
        variable t0, t1 : time;

        procedure check(ok : boolean; what : string) is
        begin
            if ok then say("ok    " & what); else say("ERROR " & what); errors := errors + 1; end if;
        end;

        procedure pulse(signal s : out std_logic) is
        begin
            wait until rising_edge(rxClk); s <= '1';
            wait until rising_edge(rxClk); wait until rising_edge(rxClk); s <= '0';
        end;

        -- from ErrorReset: wait until Ready, then linkStart -> Started.
        procedure start is
        begin
            wait until spaceWireReset = '0';
            wait for 14 us;  -- ErrorWait 12.8 us, then Ready
            wait until rising_edge(clock); linkStart <= '1';
            wait until sendNulls = '1';
            wait until rising_edge(clock); linkStart <= '0';
        end;

        procedure toRun is
        begin
            start;
            pulse(gotNull);
            wait until sendFCTs = '1';
            pulse(gotFCT);
            wait until sendNCharacters = '1';
        end;
    begin
        wait for 200 ns; reset <= '0';

        ---------------------------------------------------------------- 1
        start; t0 := now;
        wait for 10 us;
        pulse(gotNull);
        wait until sendFCTs = '1'; t1 := now;
        wait until spaceWireReset = '1' for 20 us;
        check(spaceWireReset = '1' and now - t1 > 12.5 us and now - t1 < 13.5 us,
              "1: Connecting timed out " & time'image(now - t1) & " after entry (Started entered " &
              time'image(t1 - t0) & " earlier), expected 12.8 us");

        ---------------------------------------------------------------- 2
        start;
        pulse(gotNull);
        wait until sendFCTs = '1';
        clearSeen <= true; wait until rising_edge(clock); clearSeen <= false;
        wait for 1 us;
        pulse(gotTimeCode);
        wait until spaceWireReset = '1' for 2 us;
        check(spaceWireReset = '1' and sequenceErrorSeen,
              "2: Time-Code in Connecting: character sequence error, ErrorReset");

        ---------------------------------------------------------------- 3
        toRun;
        wait for 2 us;
        check(nLinkUp = 1 and nLinkDown = 0, "3: Run entered, LinkUp pulse counted");
        wait until rising_edge(clock); creditError <= '1';
        wait until spaceWireReset = '1' for 1 us;
        wait for 100 ns;
        check(spaceWireReset = '1' and nLinkDown = 1,
              "3: credit error in Run: ErrorReset and LinkDown pulse counted");
        wait until rising_edge(clock); creditError <= '0';

        ---------------------------------------------------------------- 4
        for d in 0 to 7 loop
            -- linkDisable rises d clock cycles after the FCT pulse, so that
            -- some runs leave Run in its first cycle.
            start;
            pulse(gotNull);
            wait until sendFCTs = '1';
            pulse(gotFCT);
            for i in 1 to d loop wait until rising_edge(clock); end loop;
            linkDisable <= '1';
            wait until spaceWireReset = '1' for 2 us;
            wait for 1 us;
            linkDisable <= '0';
        end loop;
        wait for 2 us;
        check(nLinkUp = nRunEntries and nLinkDown = nRunEntries and nDoubleUp = 0 and nShortRuns > 0,
              "4: " & integer'image(nRunEntries) & " Run entries, " & integer'image(nLinkUp) &
              " LinkUp and " & integer'image(nLinkDown) & " LinkDown one-cycle pulses (" &
              integer'image(nShortRuns) & " left Run in its first cycle)");

        if errors = 0 then
            say("TEST PASSED");
        else
            say("TEST FAILED: " & integer'image(errors) & " error(s)");
        end if;
        done <= true;
        wait;
    end process;
end sim;
