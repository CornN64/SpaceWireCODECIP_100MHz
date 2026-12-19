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
-- Clock domains:
--   clock         : host side; tickIn, timeIn, controlFlagsIn,
--                   transmitDataEnable/Data/ControlFlag, enableTransmit,
--                   sendNulls, sendFCTs, sendNCharacters, sendTimeCodes,
--                   transmitClockDivide, spaceWireResetOut,
--                   transmitDataAccepted and creditError.
--   transmitClock : character transmitter, credit count (creditCountOut),
--                   transmit statistics pulses.
--   receiveClock  : gotFCT, receiveNCharacter, receiveFIFOWriteCount and the
--                   receive side flow control (outstandingCountOut).
--
-- Host handshake: transmitDataEnable is a one clock-cycle pulse; transmitData
-- and transmitDataControlFlag shall be held stable until transmitDataAccepted
-- (one clock-cycle pulse) reports that the character has left the transmit
-- buffer. Only one character may be outstanding. An N-Char is only sent while
-- the credit count is not zero (ECSS-E-ST-50-12C 8.3).
-------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.STD_LOGIC_ARITH.all;
use IEEE.STD_LOGIC_UNSIGNED.all;

entity SpaceWireCODECIPTransmitter is
    generic (
        gInitializeTransmitClockDivideValue : std_logic_vector (5 downto 0) := "001001"
        );

    port (
        transmitClock            : in  std_logic;
        clock                    : in  std_logic;
        receiveClock             : in  std_logic;
        reset                    : in  std_logic;
        spaceWireDataOut         : out std_logic;
        spaceWireStrobeOut       : out std_logic;
        tickIn                   : in  std_logic;
        timeIn                   : in  std_logic_vector (5 downto 0);
        controlFlagsIn           : in  std_logic_vector (1 downto 0);
        transmitDataEnable       : in  std_logic;
        transmitData             : in  std_logic_vector (7 downto 0);
        transmitDataControlFlag  : in  std_logic;
        transmitDataAccepted     : out std_logic;
        enableTransmit           : in  std_logic;
        sendNulls                : in  std_logic;
        sendFCTs                 : in  std_logic;
        sendNCharacters          : in  std_logic;
        sendTimeCodes            : in  std_logic;
        gotFCT                   : in  std_logic;
        receiveNCharacter        : in  std_logic;
        receiveFIFOWriteCount    : in  std_logic_vector(5 downto 0);
        creditError              : out std_logic;
        transmitClockDivide      : in  std_logic_vector(5 downto 0);
        creditCountOut           : out std_logic_vector (5 downto 0);
        outstandingCountOut      : out std_logic_vector (5 downto 0);
        spaceWireResetOut        : in  std_logic;
        transmitEEPAsynchronous  : out std_logic;
        transmitEOPAsynchronous  : out std_logic;
        transmitByteAsynchronous : out std_logic
        );
end SpaceWireCODECIPTransmitter;

architecture Behavioral of SpaceWireCODECIPTransmitter is


    component SpaceWireCODECIPSynchronizeOnePulse is
        port (
            clock             : in  std_logic;
            asynchronousClock : in  std_logic;
            reset             : in  std_logic;
            asynchronousIn    : in  std_logic;
            synchronizedOut   : out std_logic
            );
    end component;

    type transmitStateMachine is (
        transmitStateStop,
        transmitStateParity,
        transmitStateControl,
        transmitStateData
        );

    signal transmitState : transmitStateMachine;

    -- resets.
    signal iLinkReset                      : std_logic;
    signal iResetMeta                      : std_logic;
    signal iResetIn                        : std_logic;
    signal iReceiveResetMeta               : std_logic;
    signal iReceiveReset                   : std_logic;
    -- control levels synchronized to transmitClock.
    signal iControlMeta                    : std_logic_vector(4 downto 0);
    signal iControlSynchronized            : std_logic_vector(4 downto 0);
    signal iEnableTransmit                 : std_logic;
    signal iSendNulls                      : std_logic;
    signal iSendFCTs                       : std_logic;
    signal iSendNCharacters                : std_logic;
    signal iSendTimeCodes                  : std_logic;
    signal iDivideMeta                     : std_logic_vector(5 downto 0);
    signal iDivideSynchronized0            : std_logic_vector(5 downto 0);
    signal iDivideSynchronized1            : std_logic_vector(5 downto 0);
    signal iDivideStable                   : std_logic_vector(5 downto 0);
    -- character transmitter.
    signal iDivideCount                    : std_logic_vector(5 downto 0);
    signal iDivideState                    : std_logic;
    signal iTransmitParity                 : std_logic;
    signal iNullSend                       : std_logic;
    signal iTimeCodeSend                   : std_logic;
    signal iDataOutRegister                : std_logic;
    signal iStrobeOutRegister              : std_logic;
    signal iSendStart                      : std_logic;
    signal iSendDone                       : std_logic;
    signal iSendData                       : std_logic_vector(8 downto 0);
    signal iSendCount                      : std_logic_vector(3 downto 0);
    signal transmitDataEnableSynchronized  : std_logic;
    signal iDecrementCredit                : std_logic;
    signal iTransmitFCTStart               : std_logic;
    signal iTransmitFCTDone                : std_logic;
    signal tickInSynchronized              : std_logic;
    signal iTransmitTimeCodeStart          : std_logic;
    signal iTransmitTimeCodeDone           : std_logic;
    signal iTransmitTimeCodeState          : std_logic;
    signal iTransmitDataBuffer             : std_logic_vector (7 downto 0);
    signal iTransmitDataControlFlagBuffer  : std_logic;
    signal iTimeHold                       : std_logic_vector (7 downto 0);
    signal iTimeInBuffer                   : std_logic_vector (7 downto 0);
    signal iFirstNullSend                  : std_logic;
    signal iClockDivideRegister            : std_logic_vector (5 downto 0);
    signal iTransmitEEPAsynchronous        : std_logic;
    signal iTransmitEOPAsynchronous        : std_logic;
    signal iTransmitByteAsynchronous       : std_logic;
    -- credit count (transmit side flow control).
    signal gotFCTSynchronized              : std_logic;
    signal iTransmitCreditCount            : std_logic_vector (5 downto 0);
    signal iCreditAfterFCT                 : std_logic_vector (6 downto 0);
    signal iCreditOverFlow                 : std_logic;
    -- outstanding count (receive side flow control, receiveClock).
    signal iSendFCTsReceiveMeta            : std_logic;
    signal iSendFCTsReceive                : std_logic;
    signal iOutstandingCount               : std_logic_vector (5 downto 0);
    signal iFCTPending                     : std_logic;
    signal iFCTRequest                     : std_logic;
    signal iFCTRequestSynchronized         : std_logic;
    signal iFCTSentSynchronized            : std_logic;
    signal iCreditErrorNCharacter          : std_logic;
    -- credit error synchronized to clock.
    signal iCreditOverFlowMeta             : std_logic;
    signal iCreditOverFlowSynchronized     : std_logic;
    signal iCreditErrorNCharacterMeta      : std_logic;
    signal iCreditErrorNCharacterSynchronized : std_logic;
    signal iCreditError                    : std_logic;

begin

    iLinkReset               <= reset or spaceWireResetOut;
    transmitEEPAsynchronous  <= iTransmitEEPAsynchronous;
    transmitEOPAsynchronous  <= iTransmitEOPAsynchronous;
    transmitByteAsynchronous <= iTransmitByteAsynchronous;
    creditError              <= iCreditError;
    creditCountOut           <= iTransmitCreditCount;
    outstandingCountOut      <= iOutstandingCount;
    spaceWireDataOut         <= iDataOutRegister;
    spaceWireStrobeOut       <= iStrobeOutRegister;

----------------------------------------------------------------------
-- Reset synchronizers: the link reset (system clock domain) is asserted
-- asynchronously and released synchronously in the transmit and the
-- receive clock domains.
----------------------------------------------------------------------
    process (transmitClock, iLinkReset)
    begin
        if (iLinkReset = '1') then
            iResetMeta <= '1';
            iResetIn   <= '1';
        elsif (transmitClock'event and transmitClock = '1') then
            iResetMeta <= '0';
            iResetIn   <= iResetMeta;
        end if;
    end process;

    process (receiveClock, iLinkReset)
    begin
        if (iLinkReset = '1') then
            iReceiveResetMeta <= '1';
            iReceiveReset     <= '1';
        elsif (receiveClock'event and receiveClock = '1') then
            iReceiveResetMeta <= '0';
            iReceiveReset     <= iReceiveResetMeta;
        end if;
    end process;

----------------------------------------------------------------------
-- Synchronize the link state machine outputs and the clock divide value
-- to transmitClock. The divide value is a bus: it is only taken over
-- when two consecutive synchronized samples are equal.
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iControlMeta         <= (others => '0');
            iControlSynchronized <= (others => '0');
            iDivideMeta          <= gInitializeTransmitClockDivideValue;
            iDivideSynchronized0 <= gInitializeTransmitClockDivideValue;
            iDivideSynchronized1 <= gInitializeTransmitClockDivideValue;
            iDivideStable        <= gInitializeTransmitClockDivideValue;
        elsif (transmitClock'event and transmitClock = '1') then
            iControlMeta         <= enableTransmit & sendNulls & sendFCTs & sendNCharacters & sendTimeCodes;
            iControlSynchronized <= iControlMeta;
            iDivideMeta          <= transmitClockDivide;
            iDivideSynchronized0 <= iDivideMeta;
            iDivideSynchronized1 <= iDivideSynchronized0;
            if (iDivideSynchronized0 = iDivideSynchronized1) then
                iDivideStable <= iDivideSynchronized1;
            end if;
        end if;
    end process;

    iEnableTransmit  <= iControlSynchronized(4);
    iSendNulls       <= iControlSynchronized(3);
    iSendFCTs        <= iControlSynchronized(2);
    iSendNCharacters <= iControlSynchronized(1);
    iSendTimeCodes   <= iControlSynchronized(0);

----------------------------------------------------------------------
-- Pulse synchronizers.
----------------------------------------------------------------------
    transmitDataEnablePulse : SpaceWireCODECIPSynchronizeOnePulse
        port map (
            clock             => transmitClock,
            asynchronousClock => clock,
            reset             => iLinkReset,
            asynchronousIn    => transmitDataEnable,
            synchronizedOut   => transmitDataEnableSynchronized
            );

    transmitDataAcceptedPulse : SpaceWireCODECIPSynchronizeOnePulse
        port map (
            clock             => clock,
            asynchronousClock => transmitClock,
            reset             => iLinkReset,
            asynchronousIn    => iSendDone,
            synchronizedOut   => transmitDataAccepted
            );

    tickInPulse : SpaceWireCODECIPSynchronizeOnePulse
        port map (
            clock             => transmitClock,
            asynchronousClock => clock,
            reset             => iLinkReset,
            asynchronousIn    => tickIn,
            synchronizedOut   => tickInSynchronized
            );

    gotFCTPulse : SpaceWireCODECIPSynchronizeOnePulse
        port map (
            clock             => transmitClock,
            asynchronousClock => receiveClock,
            reset             => iLinkReset,
            asynchronousIn    => gotFCT,
            synchronizedOut   => gotFCTSynchronized
            );

    fctRequestPulse : SpaceWireCODECIPSynchronizeOnePulse
        port map (
            clock             => transmitClock,
            asynchronousClock => receiveClock,
            reset             => iLinkReset,
            asynchronousIn    => iFCTRequest,
            synchronizedOut   => iFCTRequestSynchronized
            );

    fctSentPulse : SpaceWireCODECIPSynchronizeOnePulse
        port map (
            clock             => receiveClock,
            asynchronousClock => transmitClock,
            reset             => iLinkReset,
            asynchronousIn    => iTransmitFCTDone,
            synchronizedOut   => iFCTSentSynchronized
            );

----------------------------------------------------------------------
-- Host clock domain.
-- ECSS-E-ST-50-12C 8.4.2: the value of the Time-Code is the value of
-- TIME_IN and CONTROL-FLAGS_IN when TICK_IN is asserted; capture both
-- here and hold them until the next TICK_IN.
-- Credit errors are synchronized to the clock domain as levels; they
-- stay asserted until the link is reset.
----------------------------------------------------------------------
    process (clock, reset)
    begin
        if (reset = '1') then
            iTimeHold                          <= (others => '0');
            iCreditOverFlowMeta                <= '0';
            iCreditOverFlowSynchronized        <= '0';
            iCreditErrorNCharacterMeta         <= '0';
            iCreditErrorNCharacterSynchronized <= '0';
            iCreditError                       <= '0';
        elsif (clock'event and clock = '1') then
            if (tickIn = '1') then
                iTimeHold <= controlFlagsIn & timeIn;
            end if;
            iCreditOverFlowMeta                <= iCreditOverFlow;
            iCreditOverFlowSynchronized        <= iCreditOverFlowMeta;
            iCreditErrorNCharacterMeta         <= iCreditErrorNCharacter;
            iCreditErrorNCharacterSynchronized <= iCreditErrorNCharacterMeta;
            iCreditError                       <= iCreditOverFlowSynchronized or iCreditErrorNCharacterSynchronized;
        end if;
    end process;

----------------------------------------------------------------------
-- ECSS-E-ST-50-12C 8.4.2 Transmitter
-- When the TICK_IN signal is asserted the transmitter sends out a Time-Code
-- as soon as the transmitter has finished sending the current character or
-- control code.
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iTransmitTimeCodeState <= '0';
            iTransmitTimeCodeStart <= '0';
            iTimeInBuffer          <= (others => '0');

        elsif (transmitClock'event and transmitClock = '1') then
            if (iSendTimeCodes = '1') then
                if (iTransmitTimeCodeState = '0') then
                    if (tickInSynchronized = '1') then
                        iTransmitTimeCodeStart <= '1';
                        iTransmitTimeCodeState <= '1';
                        iTimeInBuffer          <= iTimeHold;  -- stable since tickIn.
                    end if;
                else
                    if (iTransmitTimeCodeDone = '1') then
                        iTransmitTimeCodeStart <= '0';
                        iTransmitTimeCodeState <= '0';
                    end if;
                end if;
            end if;
        end if;

    end process;

----------------------------------------------------------------------
-- ECSS-E-ST-50-12C 8.3 Flow control (normative)
-- Each time a link interface receives an FCT its transmitter increments
-- the credit count by eight. Whenever the transmitter sends an N-Char it
-- decrements the credit count by one.
-- ECSS-E-ST-50-12C 8.5.3.8 CreditError
-- The maximum credit count is 56 (seven FCTs). If an FCT is received
-- that would take the credit count above 56, the credit count is not
-- incremented and a credit error occurs.
-- The test is done before the addition, in 7 bits, so the 6-bit
-- counter can never wrap around.
----------------------------------------------------------------------
    iCreditAfterFCT <= ('0' & iTransmitCreditCount) + 8 - iDecrementCredit;

    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iTransmitCreditCount <= (others => '0');
            iCreditOverFlow      <= '0';
        elsif (transmitClock'event and transmitClock = '1') then
            if (gotFCTSynchronized = '1' and iCreditAfterFCT > 56) then
                -- credit error: ignore the FCT, latched until the link is reset.
                iCreditOverFlow <= '1';
                if (iDecrementCredit = '1' and iTransmitCreditCount /= "000000") then
                    iTransmitCreditCount <= iTransmitCreditCount - 1;
                end if;
            elsif (gotFCTSynchronized = '1') then
                iTransmitCreditCount <= iCreditAfterFCT(5 downto 0);
            elsif (iDecrementCredit = '1') then
                if (iTransmitCreditCount /= "000000") then
                    iTransmitCreditCount <= iTransmitCreditCount - 1;
                end if;
            end if;
        end if;
    end process;

----------------------------------------------------------------------
-- ECSS-E-ST-50-12C 8.3 Flow control (normative), receive side.
-- The outstanding count is the number of N-Chars the other end may
-- still send: +8 for every FCT sent, -1 for every N-Char received.
-- An FCT is requested while there is room for eight more N-Chars in the
-- receive FIFO: outstanding count + FIFO count <= 48 (the FIFO accepts
-- 56 characters). This runs in the receive clock domain, where both the
-- received N-Chars and the FIFO write count are known without latency;
-- the FIFO write count includes characters the host has already read
-- but whose read is not yet synchronized, so the estimate is safe.
-- The outstanding count is incremented when the FCT is actually sent.
-- ECSS-E-ST-50-12C 8.5.3.8 CreditError
-- An N-Char received while the outstanding count is zero is a credit
-- error; it is latched until the link is reset.
----------------------------------------------------------------------
    process (receiveClock, iReceiveReset)
        variable vOutstanding : std_logic_vector (5 downto 0);
    begin
        if (iReceiveReset = '1') then
            iSendFCTsReceiveMeta   <= '0';
            iSendFCTsReceive       <= '0';
            iOutstandingCount      <= (others => '0');
            iFCTPending            <= '0';
            iFCTRequest            <= '0';
            iCreditErrorNCharacter <= '0';
        elsif (receiveClock'event and receiveClock = '1') then
            iSendFCTsReceiveMeta <= sendFCTs;
            iSendFCTsReceive     <= iSendFCTsReceiveMeta;
            iFCTRequest          <= '0';

            vOutstanding := iOutstandingCount;
            if (receiveNCharacter = '1') then
                if (vOutstanding = "000000") then
                    iCreditErrorNCharacter <= '1';
                else
                    vOutstanding := vOutstanding - 1;
                end if;
            end if;

            if (iFCTPending = '1') then
                if (iFCTSentSynchronized = '1') then
                    vOutstanding := vOutstanding + 8;
                    iFCTPending  <= '0';
                end if;
            elsif (iSendFCTsReceive = '1' and (('0' & iOutstandingCount) + receiveFIFOWriteCount) <= 48) then
                iFCTPending <= '1';
                iFCTRequest <= '1';
            end if;

            iOutstandingCount <= vOutstanding;
        end if;
    end process;

----------------------------------------------------------------------
-- FCT transmit request (transmit clock domain).
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iTransmitFCTStart <= '0';
        elsif (transmitClock'event and transmitClock = '1') then
            if (iFCTRequestSynchronized = '1') then
                iTransmitFCTStart <= '1';
            elsif (iTransmitFCTDone = '1') then
                iTransmitFCTStart <= '0';
            end if;
        end if;
    end process;

----------------------------------------------------------------------
-- Load the character from the host into the transmit buffer.
-- transmitData is held stable by the host until transmitDataAccepted.
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iSendStart                     <= '0';
            iTransmitDataBuffer            <= (others => '0');
            iTransmitDataControlFlagBuffer <= '0';

        elsif (transmitClock'event and transmitClock = '1') then
            if (transmitDataEnableSynchronized = '1') then
                iTransmitDataBuffer            <= transmitData;
                iTransmitDataControlFlagBuffer <= transmitDataControlFlag;
                iSendStart                     <= '1';
            elsif (iSendDone = '1') then
                iSendStart <= '0';
            end if;
        end if;
    end process;

----------------------------------------------------------------------
-- ECSS-E-ST-50-12C 6.6.5 Initial operating data signalling rate
-- After a reset the SpaceWire link transmitter shall initially commence
-- operating at a data signalling rate of (10±1) Mb/s.
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iClockDivideRegister <= gInitializeTransmitClockDivideValue;
        elsif (transmitClock'event and transmitClock = '1') then
            if (iSendNCharacters = '1') then
                iClockDivideRegister <= iDivideStable;
            else
                iClockDivideRegister <= gInitializeTransmitClockDivideValue;
            end if;
        end if;
    end process;

----------------------------------------------------------------------
-- ECSS-E-ST-50-12C 8.4.3 Transmit clock
-- Dividing counter to determine the Transmit signalling rate.
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iDivideCount <= (others => '0');
            iDivideState <= '0';
        elsif (transmitClock'event and transmitClock = '1') then
            if (iDivideCount >= iClockDivideRegister) then
                iDivideCount <= (others => '0');
                iDivideState <= '1';
            else
                iDivideCount <= iDivideCount + 1;
                iDivideState <= '0';
            end if;
        end if;
    end process;

----------------------------------------------------------------------
-- ECSS-E-ST-50-12C 8.4.2 Transmitter
-- The data is converted to serial after being stored in the shift register, then transmitted as
-- DS signal.
-- Generate odd parity and Transmit Null data automatically.
-- Statistical information: one transmitClock pulse per EOP, EEP or data
-- byte, when the N-Char is sent.
----------------------------------------------------------------------
    process (transmitClock, iResetIn)
    begin
        if (iResetIn = '1') then
            iTransmitParity           <= '0';
            transmitState             <= transmitStateStop;
            iDataOutRegister          <= '0';
            iStrobeOutRegister        <= '0';
            iNullSend                 <= '0';
            iTimeCodeSend             <= '0';
            iSendDone                 <= '0';
            iTransmitFCTDone          <= '0';
            iTransmitTimeCodeDone     <= '0';
            iDecrementCredit          <= '0';
            iFirstNullSend            <= '0';
            iSendCount                <= (others => '0');
            iSendData                 <= (others => '0');
            iTransmitEEPAsynchronous  <= '0';
            iTransmitEOPAsynchronous  <= '0';
            iTransmitByteAsynchronous <= '0';

        elsif (transmitClock'event and transmitClock = '1') then
            iTransmitEEPAsynchronous  <= '0';
            iTransmitEOPAsynchronous  <= '0';
            iTransmitByteAsynchronous <= '0';

            if (iDivideState = '1') then
                case transmitState is

                    when transmitStateStop =>
                        if (iEnableTransmit = '1' and iSendNulls = '1') then
                            transmitState <= transmitStateParity;
                        else
                            iTransmitParity    <= '0';
                            iDataOutRegister   <= '0';
                            iStrobeOutRegister <= '0';
                            iNullSend          <= '0';
                            iFirstNullSend     <= '0';
                        end if;

                    ----------------------------------------------------------------------
                    -- Odd Parity Generate.
                    ----------------------------------------------------------------------
                    when transmitStateParity =>
                        if (iEnableTransmit = '1') then
                            if (iNullSend = '1') then
                                -- send pending FCT of NULL(ESC+FCT)
                                iSendData  <= "000000" & "001";
                                iSendCount <= x"2";
                                if (iDataOutRegister = iTransmitParity) then
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= not iStrobeOutRegister;
                                else
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= iStrobeOutRegister;
                                end if;
                                iNullSend <= '0';

                            elsif (iTimeCodeSend = '1') then
                                -- send pending TIME of TCODE(ESC+TIME)
                                iSendData  <= iTimeInBuffer & '0';
                                iSendCount <= x"8";
                                if (iDataOutRegister = (iTransmitParity xor '1')) then
                                    iDataOutRegister   <= iTransmitParity xor '1';
                                    iStrobeOutRegister <= not iStrobeOutRegister;
                                else
                                    iDataOutRegister   <= iTransmitParity xor '1';
                                    iStrobeOutRegister <= iStrobeOutRegister;
                                end if;
                                iTimeCodeSend         <= '0';
                                iTransmitTimeCodeDone <= '1';

                            elsif (iTransmitTimeCodeStart = '1') then
                                -- send ESC of TCODE.
                                iSendData  <= "000000" & "111";
                                iSendCount <= x"2";
                                if (iDataOutRegister = iTransmitParity) then
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= not iStrobeOutRegister;
                                else
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= iStrobeOutRegister;
                                end if;
                                iTimeCodeSend <= '1';

                            elsif (iSendFCTs = '1' and iTransmitFCTStart = '1' and iFirstNullSend = '1') then
                                -- send FCT.
                                iSendData  <= "000000" & "001";
                                iSendCount <= x"2";
                                if (iDataOutRegister = iTransmitParity) then
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= not iStrobeOutRegister;
                                else
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= iStrobeOutRegister;
                                end if;
                                iTransmitFCTDone <= '1';

                            elsif (iSendNCharacters = '1' and iSendStart = '1' and iTransmitCreditCount /= "000000") then
                                iDecrementCredit <= '1';
                                if (iTransmitDataControlFlagBuffer = '1' and iTransmitDataBuffer(0) = '0') then
                                    -- send EOP.
                                    iTransmitEOPAsynchronous <= '1';
                                    iSendData  <= "0" & "00000" & "101";
                                    iSendCount <= x"2";
                                    if (iDataOutRegister = iTransmitParity) then
                                        iDataOutRegister   <= iTransmitParity;
                                        iStrobeOutRegister <= not iStrobeOutRegister;
                                    else
                                        iDataOutRegister   <= iTransmitParity;
                                        iStrobeOutRegister <= iStrobeOutRegister;
                                    end if;
                                elsif (iTransmitDataControlFlagBuffer = '1' and iTransmitDataBuffer(0) = '1') then
                                    -- send EEP.
                                    iTransmitEEPAsynchronous <= '1';
                                    iSendData  <= "0" & "00000" & "011";
                                    iSendCount <= x"2";
                                    if (iDataOutRegister = iTransmitParity) then
                                        iDataOutRegister   <= iTransmitParity;
                                        iStrobeOutRegister <= not iStrobeOutRegister;
                                    else
                                        iDataOutRegister   <= iTransmitParity;
                                        iStrobeOutRegister <= iStrobeOutRegister;
                                    end if;
                                else
                                    -- send 8-bit data.
                                    iTransmitByteAsynchronous <= '1';
                                    iSendData  <= iTransmitDataBuffer & '0';
                                    iSendCount <= x"8";
                                    if (iDataOutRegister = (iTransmitParity xor '1')) then
                                        iDataOutRegister   <= iTransmitParity xor '1';
                                        iStrobeOutRegister <= not iStrobeOutRegister;
                                    else
                                        iDataOutRegister   <= iTransmitParity xor '1';
                                        iStrobeOutRegister <= iStrobeOutRegister;
                                    end if;
                                end if;
                                iSendDone <= '1';

                            elsif (iSendNulls = '1') then
                                -- send ESC of NULL.
                                iSendData  <= "000000" & "111";
                                iSendCount <= x"2";
                                if (iDataOutRegister = iTransmitParity) then
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= not iStrobeOutRegister;
                                else
                                    iDataOutRegister   <= iTransmitParity;
                                    iStrobeOutRegister <= iStrobeOutRegister;
                                end if;
                                iNullSend      <= '1';
                                iFirstNullSend <= '1';
                            end if;
                            transmitState <= transmitStateControl;
                        else
                            iDataOutRegister <= '0';
                            transmitState    <= transmitStateStop;
                        end if;

                    ----------------------------------------------------------------------
                    -- Transmit Data Control Flag
                    -- Data character = "0"; control character = "1".
                    ----------------------------------------------------------------------
                    when transmitStateControl =>
                        if (iEnableTransmit = '1') then
                            iSendDone             <= '0';
                            iDecrementCredit      <= '0';
                            iTransmitFCTDone      <= '0';
                            iTransmitTimeCodeDone <= '0';
                            iSendCount            <= iSendCount - 1;
                            if (iDataOutRegister = iSendData(0)) then
                                iDataOutRegister   <= iSendData(0);
                                iStrobeOutRegister <= not iStrobeOutRegister;
                            else
                                iDataOutRegister   <= iSendData(0);
                                iStrobeOutRegister <= iStrobeOutRegister;
                            end if;
                            iSendData       <= '0' & iSendData(8 downto 1);
                            iTransmitParity <= '0';
                            transmitState   <= transmitStateData;
                        else
                            iDataOutRegister <= '0';
                            transmitState    <= transmitStateStop;
                        end if;

                    ----------------------------------------------------------------------
                    -- Transmit data or control characters.
                    ----------------------------------------------------------------------
                    when transmitStateData =>
                        if (iEnableTransmit = '1') then
                            if (iDataOutRegister = iSendData(0)) then
                                iDataOutRegister   <= iSendData(0);
                                iStrobeOutRegister <= not iStrobeOutRegister;
                            else
                                iDataOutRegister   <= iSendData(0);
                                iStrobeOutRegister <= iStrobeOutRegister;
                            end if;
                            iTransmitParity <= iTransmitParity xor iSendData(0);
                            iSendData       <= '0' & iSendData(8 downto 1);
                            if (iSendCount = "0000") then
                                transmitState <= transmitStateParity;
                            else
                                iSendCount <= iSendCount - 1;
                            end if;
                        else
                            iDataOutRegister <= '0';
                            transmitState    <= transmitStateStop;
                        end if;
                    when others => null;

                end case;
            else
                iTransmitFCTDone <= '0';
                iSendDone        <= '0';
                iDecrementCredit <= '0';
            end if;
        end if;
    end process;
end Behavioral;
