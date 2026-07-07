@echo off
rem Standalone FastViT INT8 GEMM engine simulation (real MobileCLIP weights).
setlocal
set PATH=%PATH%;D:\Xilinx\Vivado\2024.2\bin
cd /d "%~dp0"

echo [1/3] xvlog > fv_status.txt
call xvlog.bat --sv -i ..\python\film_hw ^
    ..\..\rtl\film_requant.v ^
    ..\..\rtl\film_mac_array.v ^
    ..\hdl\fastvit_mac_wrapper.v ^
    ..\hdl\tb_fastvit.sv < NUL > fv_compile.txt 2>&1
if errorlevel 1 (echo XVLOG_FAILED >> fv_status.txt & exit /b 1)

echo [2/3] xelab >> fv_status.txt
call xelab.bat tb_fastvit -s fastvit_snap -timescale 1ns/1ps < NUL > fv_elab.txt 2>&1
if errorlevel 1 (echo XELAB_FAILED >> fv_status.txt & exit /b 1)

echo [3/3] xsim >> fv_status.txt
call xsim.bat fastvit_snap -runall < NUL > fv_sim.txt 2>&1
if errorlevel 1 (echo XSIM_FAILED >> fv_status.txt & exit /b 1)

echo FLOW_COMPLETE >> fv_status.txt
endlocal
