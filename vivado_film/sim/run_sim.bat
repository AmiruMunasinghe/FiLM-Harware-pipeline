@echo off
REM Simulation batch script invoking Vivado xvlog/xelab/xsim
REM Must be run from a Vivado command prompt or after calling "settings64.bat"

echo Compiling files with xvlog...
call xvlog ../hdl/film_mlp.v
call xvlog -sv ../hdl/tb_film.sv

echo Elaborating with Xilinx libraries for Kintex-7 (Genesys-2)...
call xelab -debug typical -top tb_film -snapshot tb_film_snapshot -L unisim -L secureip -L unimacro -L xpm

echo Running Simulation via xsim...
call xsim tb_film_snapshot -R
