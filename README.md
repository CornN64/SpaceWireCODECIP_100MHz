![LinkDisable in loopback mode](Documents/Screenshot_LinkDisable.png)

# SpaceWire CODEC IP Core

Open-source SpaceWire codec implementation with the transmitter, receiver, link interface, and supporting timing/state logic.

## Project status

The project has been reviewed for internal consistency and hardware-safety concerns.

- All ten VHDL sources compile with no errors or warnings in ModelSim (`vcom -93` and `vcom -2008`, with `-lint -check_synthesis`)
- Internal naming and port mismatches corrected: all instantiations were verified by binding each one directly to its entity, so every port and generic association is checked at compile time
- The issues found in the December 2026 review are fixed: link error recovery, credit-count wraparound, the clock-domain crossings, a possible transmit stall, five deviations from ECSS-E-ST-50-12C and two statistics errors (see [History](#history))
- Five self-checking testbenches cover these fixes (see [Simulation](#simulation)). Each was also run against the code before the fixes and fails there

## Clock domains

| Clock | Signals and logic |
|---|---|
| `clock` (system) | all host ports: transmit FIFO write side, receive FIFO read side, `tickIn`, `timeIn`, `controlFlagsIn`, `tickOut`, `timeOut`, `controlFlagsOut`, `linkStart`, `linkDisable`, `autoStart`, `transmitClockDivideValue`, `linkStatus`, `errorStatus`, `statisticalInformation(Clear)`; link state machine, timers, statistics |
| `transmitClock` | character transmitter, credit count (`creditCount`) |
| `receiveClock` | character receiver, receive FIFO write side, receive-side flow control (`outstandingCount`) |

Every crossing uses one of these:

- **Levels**: a 2-flop synchronizer.
- **Events**: the toggle synchronizer `SpaceWireCODECIPSynchronizeOnePulse`. No flip-flop is clocked by data, and an event is not lost as long as events are at least about two destination clock cycles apart.
- **Buses**: the FIFO pointers use Gray code. The clock divide value is taken over only when two synchronized samples agree.
- **Resets**: asserted asynchronously and released synchronously in each clock domain.

`creditCount` and `outstandingCount` are status values of the transmit and receive clock domains. Read them as approximate when sampling them in the system clock domain.

For synthesis, constrain the first flip-flop of each synchronizer as an asynchronous path (false path, or max delay for the Gray-coded pointers). RTL simulation does not model metastability, so the synchronizer structure is what makes these crossings safe, not the simulation results.

## Host interface notes

- All host inputs are sampled by the system `clock`. `tickIn` is a one-cycle pulse. `timeIn` and `controlFlagsIn` are captured at `tickIn` and may change right after it; consecutive `tickIn` pulses must be at least a few microseconds apart (time-codes are normally much further apart).
- `statisticalInformationClear` is synchronous: one `clock` cycle clears the counters.
- Characters are taken from the transmit FIFO only in the Run state. The transmitter never sends an N-Char without credit; it waits for an FCT (ECSS-E-ST-50-12C 8.3).
- After a link error, the transmitter discards the rest of the interrupted packet, up to and including its EOP or EEP (ECSS-E-ST-50-12C 11.4). If the host had not finished writing that packet, whatever it writes next up to the first EOP/EEP is treated as that remainder and is discarded. To avoid losing a new packet, close the open packet with an EOP or EEP first.
- On the receive side, a packet interrupted by a link error ends with an EEP (`receiveFIFODataOut = "100000001"`). Data received before the error stays in the receive FIFO. A character whose parity check fails is never written.
- Only the `reset` input clears the FIFOs.
- The receiver samples D and S with `receiveClock`, so the receive clock must be well above the incoming bit rate. The reference 167 MHz clock is enough for 100 Mb/s.

## Documentation

The user manual is [Documents/SpaceWire_CODEC_IP_User_Manual_Ver0.50_EN.pdf](Documents/SpaceWire_CODEC_IP_User_Manual_Ver0.50_EN.pdf). Its LaTeX source is in `Documents/src`; to rebuild it, run `pdflatex SpaceWire_CODEC_IP_User_Manual_EN.tex` twice in that folder and copy the PDF to `Documents`. Update the manual together with the VHDL.

## Simulation

`sim/` holds self-checking testbenches; from that folder run `vsim -c -do run_tests.do`. Each prints `TEST PASSED` or `TEST FAILED`.

- `tb_receiver.vhd`: hand-made DS bit stream; a character whose parity check fails is not written to the receive buffer (ECSS-E-ST-50-12C 7.4)
- `tb_credit.vhd`: transmit credit count limit and credit error; receive-side FCT generation, outstanding count and credit error (ECSS-E-ST-50-12C 8.3, 8.5.3.8)
- `tb_state_machine.vhd`: link state machine and timer: the 12.8 µs Connecting timeout counted from entry into Connecting, a Time-Code in Connecting is a sequence error, a credit error in Run, link up/down statistics pulses (ECSS-E-ST-50-12C 8.5.2)
- `tb_link_recovery.vhd`: loopback link error recovery (ECSS-E-ST-50-12C 11.4): EEP on the receive side, spill of the interrupted packet on the transmit side, no loss of other queued or received data
- `tb_two_nodes.vhd`: two codecs with unrelated clocks (50/100/166 MHz and 40/80/150 MHz) at 100 and 80 Mb/s: `linkDisable` in Ready, random packets in both directions with a slow reader (flow control), time-codes with control flags, error status and statistics

## Reference configuration

The original project notes indicate the following expected operating assumptions:

- 50 MHz system clock
- 100 MHz transmit clock
- 167 MHz receive clock

## Hierarchical structure

```text
SpaceWireCODECIP.vhdl
├─ SpaceWireCODECIPFIFO9x64.vhdl          (transmitFIFO, receiveFIFO)
└─ SpaceWireCODECIPLinkInterface.vhdl
   ├─ SpaceWireCODECIPReceiverSynchronize.vhdl
   ├─ SpaceWireCODECIPTransmitter.vhdl
   │  └─ SpaceWireCODECIPSynchronizeOnePulse.vhdl
   ├─ SpaceWireCODECIPStateMachine.vhdl
   │  └─ SpaceWireCODECIPSynchronizeOnePulse.vhdl
   ├─ SpaceWireCODECIPTimer.vhdl
   ├─ SpaceWireCODECIPTimeCodeControl.vhdl
   │  └─ SpaceWireCODECIPSynchronizeOnePulse.vhdl
   └─ SpaceWireCODECIPStatisticalInformationCount.vhdl
      └─ SpaceWireCODECIPSynchronizeOnePulse.vhdl
```

This shows the main integration path: the top-level codec instantiates the two cross-clock-domain FIFOs and the link interface, which then connects the receiver, transmitter, state machine, timer, timing-control, and statistics blocks. `SpaceWireCODECIPSynchronizeOnePulse.vhdl` is the toggle synchronizer used for every event that crosses a clock domain, by four of the sub-blocks.

## History

- 2026/12/20: user manual Ver. 0.50 (English) written to match the current VHDL, with LaTeX source in `Documents/src`. It replaces the Japanese Ver. 0.40 manual and its English translation (both still in the git history)
- 2026/12/19: link error recovery fixed. A link reset no longer clears the FIFOs: received data is kept and an interrupted packet ends with an EEP. On the transmit side only the rest of the interrupted packet is discarded, so the next packet is no longer lost
- 2026/12/19: credit error fixed. An FCT that would take the credit count above 56 now raises a credit error instead of wrapping the counter to 0. The receive-side FCT decision no longer wraps either
- 2026/12/19: clock-domain crossings reworked:
  - `SpaceWireCODECIPSynchronizeOnePulse` is now a toggle synchronizer with reset synchronizers; it no longer clocks a flip-flop with data or loses events
  - all resets that cross a clock domain are released synchronously
  - D/S inputs and control levels go through 2-flop synchronizers
  - the credit error reaches the link state machine as a synchronized level instead of an asynchronous reset
- 2026/12/19: transmit handshake replaced. The host side waits for a "data accepted" acknowledge from the transmitter, and the transmitter checks credit itself before sending an N-Char. This removes a possible transmit stall caused by a missed busy pulse
- 2026/12/19: receive-side flow control (outstanding count, FCT requests, N-Char credit error) moved to the receive clock domain. It uses the receive FIFO write count directly, so it no longer depends on a fixed delay that only worked for some clock ratios
- 2026/12/19: ECSS-E-ST-50-12C conformance fixes:
  - the 12.8 µs timer restarts on entry into Connecting
  - Ready honours `linkDisable`
  - a Time-Code received in Connecting is a sequence error
  - `controlFlagsIn` is captured together with `timeIn` at `tickIn`
  - a character whose parity check fails is no longer written to the receive FIFO
- 2026/12/19: statistics fixes:
  - a link drop caused by a credit error is counted
  - LinkUpCount no longer runs away when Run is left in its first cycle
  - transmit counters count characters when they are sent
  - `statisticalInformationClear` is synchronous
- 2026/12/19: self-checking testbenches added in `sim/`
- 2021/12/29: loopback mode added for testing
- Fixed hang behavior when LinkDisable is used
- Gray/binary and FIFO sizing updates
- Statistical information moved to vector representation
- Documentation translated from the PDF to English

## Notes

This repository is intended as an FPGA-friendly SpaceWire CODEC reference core. Before production use, validate it on the target device: add the clock-domain-crossing constraints described in [Clock domains](#clock-domains), close timing at the intended clock frequencies, and test it against another SpaceWire implementation.


