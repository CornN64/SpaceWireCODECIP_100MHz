# Compile the core and run the self-checking testbenches.
# From the sim folder:  vsim -c -do run_tests.do
# Each testbench prints TEST PASSED or TEST FAILED.

if {[file exists work]} { vdel -lib work -all }
vlib work

set src ../VHDL
foreach f {
    SpaceWireCODECIPSynchronizeOnePulse.vhdl
    SpaceWireCODECIPFIFO9x64.vhdl
    SpaceWireCODECIPReceiverSynchronize.vhdl
    SpaceWireCODECIPTransmitter.vhdl
    SpaceWireCODECIPStateMachine.vhdl
    SpaceWireCODECIPTimer.vhdl
    SpaceWireCODECIPTimeCodeControl.vhdl
    SpaceWireCODECIPStatisticalInformationCount.vhdl
    SpaceWireCODECIPLinkInterface.vhdl
    SpaceWireCODECIP.vhdl
} {
    vcom -93 -quiet $src/$f
}
vcom -2008 -quiet tb_receiver.vhd tb_credit.vhd tb_state_machine.vhd tb_link_recovery.vhd tb_two_nodes.vhd

foreach tb {tb_receiver tb_credit tb_state_machine tb_link_recovery tb_two_nodes} {
    vsim -quiet work.$tb
    run -all
    quit -sim
}
quit -f
