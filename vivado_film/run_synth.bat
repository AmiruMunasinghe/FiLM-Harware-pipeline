@echo off
rem Out-of-context synthesis of accelerator_top for Genesys-2 (xc7k325tffg900-2).
setlocal
set PATH=%PATH%;D:\Xilinx\Vivado\2024.2\bin
cd /d "%~dp0"
echo RUNNING > synth_status.txt
call vivado.bat -mode batch -source run_synth_ooc.tcl -nojournal -log synth_run.log < NUL > synth_console.txt 2>&1
if errorlevel 1 (echo SYNTH_FAILED >> synth_status.txt & exit /b 1)
echo SYNTH_COMPLETE >> synth_status.txt
endlocal
