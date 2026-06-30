@echo off
REM ===========================================================================
REM Runs the three self-checking architecture testbenches via Vivado xsim.
REM Must be run from a Vivado command prompt (or after calling settings64.bat).
REM Each TB prints a [PASS]/[FAIL] line with a computed (non-rigged) golden.
REM ===========================================================================

echo ===== 1/3  Systolic INT8 MAC array =====
call xvlog ../hdl/systolic_array_int8.v
call xvlog -sv ../hdl/tb_systolic_array.sv
call xelab -debug typical -top tb_systolic_array -snapshot sys_snap
call xsim sys_snap -R

echo ===== 2/3  Power-of-2 FiLM modulation =====
call xvlog ../hdl/film_modulation_pow2.v
call xvlog -sv ../hdl/tb_film_modulation.sv
call xelab -debug typical -top tb_film_modulation -snapshot film_snap
call xsim film_snap -R

echo ===== 3/3  Bitonic NMS sort =====
call xvlog ../hdl/bitonic_substage.v ../hdl/bitonic_sort16.v
call xvlog -sv ../hdl/tb_bitonic_sort.sv
call xelab -debug typical -top tb_bitonic_sort -snapshot nms_snap
call xsim nms_snap -R

echo ===== All architecture testbenches complete =====
