#!/bin/sh
# Simulate the UART bridge end to end (needs iverilog).  Usage: fpga/run_tb.sh [HI LO]
set -e
cd "$(dirname "$0")"
HI=${1:-1000}; LO=${2:-600}
mkdir -p build
N=$(python3 gen_tx.py "$HI" "$LO" build/tx.hex)
cp build/tx.hex tx.hex
iverilog -g2012 -DSIM -DFUNCTIONAL -o build/tb_bridge.vvp -P tb_bridge.N="$N" -P tb_bridge.HI="$HI" -P tb_bridge.LO="$LO" \
  tb_bridge.v uart_spi_bridge.v sram_fpga.v ../src/project.v ../src/pe_core.v ../src/fifo4.v ../src/host_spi.v
vvp build/tb_bridge.vvp
rm -f tx.hex
