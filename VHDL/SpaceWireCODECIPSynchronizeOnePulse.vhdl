------------------------------------------------------------------------------
-- The MIT License (MIT)
--
-- Copyright (c) <2013> <Shimafuji Electric Inc., Osaka University, JAXA>
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in
-- all copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
-- THE SOFTWARE.
--
-- Toggle synchronizer. Every rising edge of asynchronousIn (a signal driven by
-- registers clocked by asynchronousClock) produces exactly one clock-cycle
-- pulse on synchronizedOut, in the clock domain.
--
-- * The source side registers the input and toggles a flip-flop on each rising
--   edge; the toggle level crosses into the clock domain through a 2-flop
--   synchronizer and is edge detected there. No flip-flop is clocked by data.
-- * Events are not lost as long as rising edges of asynchronousIn are at least
--   about two clock periods (destination) apart.
-- * reset is asserted asynchronously and released synchronously in each
--   domain, so any reset (also one from another clock domain) can be used.
--   An input that is already high when reset is released is not an event.
-------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.all;

entity SpaceWireCODECIPSynchronizeOnePulse is
    port (
        clock             : in  std_logic;
        asynchronousClock : in  std_logic;
        reset             : in  std_logic;
        asynchronousIn    : in  std_logic;
        synchronizedOut   : out std_logic
        );
end SpaceWireCODECIPSynchronizeOnePulse;

architecture Behavioral of SpaceWireCODECIPSynchronizeOnePulse is

    signal iSourceResetMeta      : std_logic;
    signal iSourceReset          : std_logic;
    signal iDestinationResetMeta : std_logic;
    signal iDestinationReset     : std_logic;
    signal iInputDelay           : std_logic;
    signal iToggle               : std_logic;
    signal iToggleSynchronize    : std_logic_vector(2 downto 0);
    signal iSynchronizedOut      : std_logic;

begin

    synchronizedOut <= iSynchronizedOut;

----------------------------------------------------------------------
-- Reset synchronizers: asynchronous assert, synchronous release.
----------------------------------------------------------------------
    process (asynchronousClock, reset)
    begin
        if (reset = '1') then
            iSourceResetMeta <= '1';
            iSourceReset     <= '1';
        elsif (asynchronousClock'event and asynchronousClock = '1') then
            iSourceResetMeta <= '0';
            iSourceReset     <= iSourceResetMeta;
        end if;
    end process;

    process (clock, reset)
    begin
        if (reset = '1') then
            iDestinationResetMeta <= '1';
            iDestinationReset     <= '1';
        elsif (clock'event and clock = '1') then
            iDestinationResetMeta <= '0';
            iDestinationReset     <= iDestinationResetMeta;
        end if;
    end process;

----------------------------------------------------------------------
-- Source domain: toggle on every rising edge of the input.
----------------------------------------------------------------------
    process (asynchronousClock, iSourceReset)
    begin
        if (iSourceReset = '1') then
            iInputDelay <= '1';
            iToggle     <= '0';
        elsif (asynchronousClock'event and asynchronousClock = '1') then
            iInputDelay <= asynchronousIn;
            if (asynchronousIn = '1' and iInputDelay = '0') then
                iToggle <= not iToggle;
            end if;
        end if;
    end process;

----------------------------------------------------------------------
-- Destination domain: 2-flop synchronizer and edge detection.
----------------------------------------------------------------------
    process (clock, iDestinationReset)
    begin
        if (iDestinationReset = '1') then
            iToggleSynchronize <= (others => '0');
            iSynchronizedOut   <= '0';
        elsif (clock'event and clock = '1') then
            iToggleSynchronize <= iToggleSynchronize(1 downto 0) & iToggle;
            iSynchronizedOut   <= iToggleSynchronize(2) xor iToggleSynchronize(1);
        end if;
    end process;

end Behavioral;
