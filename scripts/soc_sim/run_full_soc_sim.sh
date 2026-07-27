#!/bin/bash
# Full-SoC simulation of the DVCon_2026 framework with the FiLM accelerator,
# self-contained (compiles everything from scratch into ./work_dir).
#
# Usage (Git Bash on the Windows dev machine):
#   bash run_full_soc_sim.sh [work_dir]
#
# Produces work_dir/xsim_soc.log. Progress check while it runs:
#   grep "UARTA CHAR" work_dir/xsim_soc.log
# Verdict when finished (tb auto-stops on FPASS/FFAIL):
#   grep "FIRMWARE FILM TEST" work_dir/xsim_soc.log
#
# Notes:
# - Uses the BEHAVIORAL ROM model, which reads rom_32KB_axi.mif from the sim
#   working directory at t=0. Never use rom_32KB_axi_sim_netlist.v to test a
#   new firmware image: its ROM contents are baked into BRAM INIT parameters
#   from IP-generation time and a swapped mif is silently ignored.
# - test_bench_film.vhd is the organizers' test_bench.vhd plus UART monitor
#   processes (observability only; DUT and stimulus untouched).
# - Wall time on the dev machine: roughly 1 ms of simulated time per hour;
#   the FiLM verdict prints at ~5.2 ms, run cap is 6 ms.
set -e
export PATH="$PATH:/d/Xilinx/Vivado/2024.2/bin"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$HERE/work_dir}"

FW=/d/DVCon/DVCon_2026/DVCon_2026                      # provided framework
ACC=/d/DVCon/FiLM-Harware-pipeline/DVCon_2026/DVCon_SoC_SRC/ACCELERATOR_IP
MIF=/d/DVCon/FiLM-Harware-pipeline/DVCon_2026/RUN/rom_32KB_axi.mif
MEM=$FW/DVCon_SoC_SRC/MEMORY_IP/rom_32KB_axi

mkdir -p "$WORK"
cd "$WORK"
cp "$MIF" rom_32KB_axi.mif

echo "=== compile ==="
xvlog.bat "$FW/DVCon_SoC_SRC/AS1061_SYSTEM/AS1061_SYSTEM_TOP.v"   > xvlog_netlist.log 2>&1
xvlog.bat "$MEM/simulation/blk_mem_gen_v8_4.v"                    > xvlog_bmg.log     2>&1
xvlog.bat "$MEM/sim/rom_32KB_axi.v"                               > xvlog_rom.log     2>&1
xvlog.bat -i "$ACC" "$ACC"/*.v                                    > xvlog_acc.log     2>&1
xvlog.bat /d/Xilinx/Vivado/2024.2/data/verilog/src/glbl.v         > xvlog_glbl.log    2>&1
xvhdl.bat "$FW/DVCon_SoC_SRC/TOP/Top.vhd"                         > xvhdl_top.log     2>&1
xvhdl.bat "$HERE/test_bench_film.vhd"                             > xvhdl_tb.log      2>&1

echo "=== elaborate ==="
xelab.bat work.test_bench work.glbl -s soc_snap --relax -timescale 1ns/1ps \
  -L unisims_ver -L unimacro -L secureip > xelab.log 2>&1

echo "=== simulate (cap 6 ms; auto-stops on FPASS/FFAIL) ==="
printf 'run 6 ms\nquit\n' > sim_run.tcl
xsim.bat soc_snap -tclbatch sim_run.tcl > xsim_soc.log 2>&1 || true

echo "=== RESULT ==="
grep -E "FIRMWARE FILM TEST" xsim_soc.log || echo "verdict not reached - check xsim_soc.log"
