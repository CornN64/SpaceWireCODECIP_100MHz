-------------------------------------------------------------------------------
-- Self-checking testbench of the receiver with a hand-made DS bit stream.
-- ECSS-E-ST-50-12C 7.4: the parity bit of a character covers the data bits
-- of the previous character, so a parity error is only known when the next
-- character arrives. A character whose parity check fails must not be
-- written to the receive buffer.
--
-- Stream: NULL NULL 3C EOP NULL 5A <FCT with wrong parity> NULL
-- Expected receive buffer writes: 3C EOP (5A is not written), parity error.
-------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.STD_LOGIC_ARITH.all;
use IEEE.STD_LOGIC_UNSIGNED.all;
use std.textio.all;

entity tb_receiver is
end tb_receiver;

architecture sim of tb_receiver is
    constant BIT_TIME : time := 50 ns;  -- 20 Mb/s

    signal rxClk        : std_logic := '0';
    signal d, s         : std_logic := '0';
    signal spwReset     : std_logic := '1';
    signal enable       : std_logic := '0';
    signal dataOut      : std_logic_vector(8 downto 0);
    signal timeCodeOut  : std_logic_vector(7 downto 0);
    signal dataValid, timeCodeValid, nChar, fct, nul, eep, eop, off : std_logic;
    signal rxError, parityError, escapeError, disconnectError, writeEnable : std_logic;

    type   buffer_t is array (0 to 15) of std_logic_vector(8 downto 0);
    signal written  : buffer_t;
    signal nWritten : integer := 0;
    signal done     : boolean := false;

    procedure say(str : string) is
        variable l : line;
    begin
        write(l, now, right, 12); write(l, string'("  ") & str); writeline(output, l);
    end;
begin
    rxClk <= not rxClk after 3 ns when not done;

    dut : entity work.SpaceWireCODECIPReceiverSynchronize
        port map (
            spaceWireStrobeIn => s, spaceWireDataIn => d,
            receiveDataOut => dataOut, receiveDataValidOut => dataValid,
            receiveTimeCodeOut => timeCodeOut, receiveTimeCodeValidOut => timeCodeValid,
            receiveNCharacterOut => nChar, receiveFCTOut => fct, receiveNullOut => nul,
            receiveEEPOut => eep, receiveEOPOut => eop, receiveOffOut => off,
            receiverErrorOut => rxError, parityErrorOut => parityError,
            escapeErrorOut => escapeError, disconnectErrorOut => disconnectError,
            spaceWireReset => spwReset, receiveFIFOWriteEnable => writeEnable,
            enableReceive => enable, receiveClock => rxClk);

    recorder : process (rxClk)
    begin
        if rising_edge(rxClk) and writeEnable = '1' then
            written(nWritten) <= dataOut; nWritten <= nWritten + 1;
        end if;
    end process;

    stimulus : process
        variable errors     : integer := 0;
        variable lastOnes   : integer := 0;  -- data bits '1' of the previous character

        procedure sendBit(b : std_logic) is
        begin
            if b = d then s <= not s; end if;
            d <= b;
            wait for BIT_TIME;
        end;

        -- flag = '1': control character with 2 bits; '0': data character with 8 bits.
        -- bits are sent LSB first. badParity inverts the parity bit.
        procedure sendChar(flag : std_logic; bits : std_logic_vector; badParity : boolean := false) is
            variable p    : std_logic;
            variable ones : integer := 0;
        begin
            -- odd parity over previous data bits, the parity bit and this flag.
            if ((lastOnes + conv_integer(flag)) mod 2) = 1 then p := '0'; else p := '1'; end if;
            if badParity then p := not p; end if;
            sendBit(p);
            sendBit(flag);
            for i in bits'reverse_range loop
                sendBit(bits(i));
                if bits(i) = '1' then ones := ones + 1; end if;
            end loop;
            lastOnes := ones;
        end;

        -- control codes as transmitted (first bit is the rightmost).
        procedure sendNull is
        begin
            sendChar('1', "11");   -- ESC
            sendChar('1', "00");   -- FCT
        end;

        procedure check(ok : boolean; what : string) is
        begin
            if ok then say("ok    " & what); else say("ERROR " & what); errors := errors + 1; end if;
        end;

        function hex(v : std_logic_vector(8 downto 0)) return string is
            constant h : string(1 to 16) := "0123456789ABCDEF";
            variable n : integer := conv_integer(v);
        begin
            if v = "100000000" then return "EOP"; end if;
            return h(n / 16 + 1) & h(n mod 16 + 1);
        end;
        variable l : line;
    begin
        wait for 100 ns; spwReset <= '0';
        wait for 50 ns;  enable <= '1';
        wait for 200 ns;

        sendNull; sendNull;
        sendChar('0', x"3C");
        sendChar('1', "10");             -- EOP (bits 0 then 1)
        sendNull;
        sendChar('0', x"5A");
        sendChar('1', "00", true);       -- FCT with wrong parity: 5A's parity fails
        sendNull;
        wait for 200 ns;

        write(l, string'("              written:"));
        for i in 0 to nWritten - 1 loop write(l, string'(" ") & hex(written(i))); end loop;
        writeline(output, l);
        check(parityError = '1', "parity error detected");
        check(nWritten = 2 and written(0) = "000111100" and written(1) = "100000000",
              "3C and EOP written, 5A (failed parity check) not written");

        if errors = 0 then
            say("TEST PASSED");
        else
            say("TEST FAILED: " & integer'image(errors) & " error(s)");
        end if;
        done <= true;
        wait;
    end process;
end sim;
