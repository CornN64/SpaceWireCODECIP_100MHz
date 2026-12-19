-------------------------------------------------------------------------------
-- Self-checking testbench of the transmitter flow control.
-- ECSS-E-ST-50-12C 8.3 / 8.5.3.8:
--  A. Transmit side: each FCT received adds 8 to the credit count, the
--     maximum credit count is 56. An FCT that would take the credit count
--     above 56 is not added and causes a credit error.
--  B. Receive side: an FCT is sent while there is room for 8 more N-Chars;
--     each FCT sent adds 8 to the outstanding count, each N-Char received
--     subtracts 1. An N-Char received with an outstanding count of zero
--     causes a credit error.
-------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.STD_LOGIC_ARITH.all;
use IEEE.STD_LOGIC_UNSIGNED.all;
use std.textio.all;

entity tb_credit is
end tb_credit;

architecture sim of tb_credit is
    signal clock, txClk, rxClk : std_logic := '0';
    signal reset               : std_logic := '1';
    signal linkReset           : std_logic := '0';
    signal sendFCTs            : std_logic := '0';
    signal gotFCT              : std_logic := '0';
    signal nChar               : std_logic := '0';
    signal fifoCount           : std_logic_vector(5 downto 0) := (others => '0');
    signal creditError         : std_logic;
    signal creditCount         : std_logic_vector(5 downto 0);
    signal outstandingCount    : std_logic_vector(5 downto 0);
    signal dout, sout, accepted : std_logic;
    signal eepA, eopA, byteA   : std_logic;
    signal errorSeen           : boolean := false;
    signal clearSeen           : boolean := false;
    signal done                : boolean := false;

    procedure say(s : string) is
        variable l : line;
    begin
        write(l, now, right, 12); write(l, string'("  ") & s); writeline(output, l);
    end;
begin
    clock <= not clock after 10 ns when not done;
    txClk <= not txClk after 5 ns  when not done;
    rxClk <= not rxClk after 3 ns  when not done;

    dut : entity work.SpaceWireCODECIPTransmitter
        port map (
            transmitClock => txClk, clock => clock, receiveClock => rxClk, reset => reset,
            spaceWireDataOut => dout, spaceWireStrobeOut => sout,
            tickIn => '0', timeIn => "000000", controlFlagsIn => "00",
            transmitDataEnable => '0', transmitData => x"00", transmitDataControlFlag => '0',
            transmitDataAccepted => accepted,
            enableTransmit => '1', sendNulls => '1', sendFCTs => sendFCTs,
            sendNCharacters => '0', sendTimeCodes => '0',
            gotFCT => gotFCT, receiveNCharacter => nChar, receiveFIFOWriteCount => fifoCount,
            creditError => creditError, transmitClockDivide => "000100",
            creditCountOut => creditCount, outstandingCountOut => outstandingCount,
            spaceWireResetOut => linkReset,
            transmitEEPAsynchronous => eepA, transmitEOPAsynchronous => eopA,
            transmitByteAsynchronous => byteA);

    monitor : process (clock)
    begin
        if rising_edge(clock) then
            if clearSeen then
                errorSeen <= false;
            elsif creditError = '1' then
                errorSeen <= true;
            end if;
        end if;
    end process;

    stimulus : process
        variable errors : integer := 0;

        procedure fct is
        begin
            wait until rising_edge(rxClk); gotFCT <= '1';
            for i in 1 to 3 loop wait until rising_edge(rxClk); end loop;
            gotFCT <= '0';
            wait for 300 ns;
        end;

        -- one N-Char received and written into the (never read) receive FIFO.
        procedure receiveNChar is
        begin
            wait until rising_edge(rxClk); nChar <= '1'; fifoCount <= fifoCount + 1;
            wait until rising_edge(rxClk); nChar <= '0';
            wait for 100 ns;
        end;

        procedure check(ok : boolean; what : string) is
        begin
            if ok then
                say("ok    " & what);
            else
                say("ERROR " & what & ": credit=" & integer'image(conv_integer(creditCount)) &
                    " outstanding=" & integer'image(conv_integer(outstandingCount)) &
                    " creditError seen=" & boolean'image(errorSeen));
                errors := errors + 1;
            end if;
        end;

        procedure resetLink is
        begin
            wait until rising_edge(clock); linkReset <= '1';
            wait for 100 ns; wait until rising_edge(clock); linkReset <= '0';
            wait for 200 ns;
            clearSeen <= true; wait until rising_edge(clock); wait until rising_edge(clock);
            clearSeen <= false;
        end;
    begin
        wait for 200 ns; reset <= '0';
        wait for 200 ns;

        ---------------------------------------------------------------- A
        for round in 1 to 2 loop
            for i in 1 to 7 loop
                fct;
                check(conv_integer(creditCount) = 8 * i and not errorSeen,
                      "A: FCT " & integer'image(i) & ", credit=" & integer'image(8 * i));
            end loop;
            fct;  -- 8th FCT: 56 + 8 > 56
            wait for 100 ns;
            check(conv_integer(creditCount) = 56 and errorSeen, "A: FCT 8 is a credit error, credit stays 56");
            resetLink;
            check(conv_integer(creditCount) = 0 and not errorSeen and creditError = '0',
                  "A: link reset clears credit and credit error");
        end loop;

        ---------------------------------------------------------------- B
        sendFCTs <= '1';
        wait for 20 us;
        check(conv_integer(outstandingCount) = 56 and not errorSeen, "B: 7 FCTs sent, outstanding=56");
        for i in 1 to 56 loop receiveNChar; end loop;
        wait for 5 us;
        check(conv_integer(outstandingCount) = 0 and not errorSeen,
              "B: 56 N-Chars received, FIFO full, no FCT sent, outstanding=0");
        fifoCount <= fifoCount - 8;  -- the host reads 8 characters
        wait for 5 us;
        check(conv_integer(outstandingCount) = 8 and not errorSeen, "B: host read 8, one FCT sent, outstanding=8");
        for i in 1 to 8 loop receiveNChar; end loop;
        wait for 1 us;
        check(conv_integer(outstandingCount) = 0 and not errorSeen, "B: 8 N-Chars received, outstanding=0");
        receiveNChar;
        wait for 200 ns;
        check(errorSeen, "B: N-Char with outstanding=0 is a credit error");
        sendFCTs <= '0';
        resetLink;
        check(conv_integer(outstandingCount) = 0 and not errorSeen and creditError = '0',
              "B: link reset clears outstanding and credit error");

        if errors = 0 then
            say("TEST PASSED");
        else
            say("TEST FAILED: " & integer'image(errors) & " error(s)");
        end if;
        done <= true;
        wait;
    end process;
end sim;
