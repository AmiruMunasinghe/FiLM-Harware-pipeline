@echo off
rem Full xsim flow for accelerator_tb (compile + elaborate + simulate).
rem All output goes to files so the flow is immune to console-detach hangs.
setlocal
set PATH=%PATH%;D:\Xilinx\Vivado\2024.2\bin
cd /d "%~dp0sim_vivado"

echo [1/3] xvlog > flow_status.txt
call xvlog.bat --sv -i ..\..\vivado_film\python\film_hw ^
    ..\..\rtl\register_file.v ^
    ..\..\rtl\controller_fsm.v ^
    ..\..\rtl\compute_engine.v ^
    ..\..\rtl\film_requant.v ^
    ..\..\rtl\film_mac_array.v ^
    ..\..\rtl\bitonic_sorter16.v ^
    ..\..\rtl\film_dma_fetch.v ^
    ..\..\rtl\film_engine.v ^
    ..\..\rtl\axi_slave.v ^
    ..\..\rtl\axi_master.v ^
    ..\..\rtl\dma_read_engine.v ^
    ..\..\rtl\dma_write_engine.v ^
    ..\..\rtl\accelerator_top.v ^
    ..\..\tb\accelerator_tb.sv < NUL > compile_out.txt 2>&1
if errorlevel 1 (echo XVLOG_FAILED >> flow_status.txt & exit /b 1)

echo [2/3] xelab >> flow_status.txt
call xelab.bat accelerator_tb -s accel_tb_snapshot -timescale 1ns/1ps < NUL > elab_out.txt 2>&1
if errorlevel 1 (echo XELAB_FAILED >> flow_status.txt & exit /b 1)

echo [3/3] xsim >> flow_status.txt
call xsim.bat accel_tb_snapshot -runall < NUL > sim_out.txt 2>&1
if errorlevel 1 (echo XSIM_FAILED >> flow_status.txt & exit /b 1)

echo FLOW_COMPLETE >> flow_status.txt
endlocal
