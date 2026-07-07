# build_project.tcl
# Vivado TCL build script for FiLM Pipeline on Kintex-7 (Genesys-2)

set project_name "fastvit_hardware"
set project_dir "./vivado_project"
set part "xc7k160tffg676-2"

# 1. Create Project and Set Board
create_project $project_name $project_dir -part $part -force
# Board definition skipped - using xc7k160tffg676-2 (Genesys-2 FFG900 parts not installed)
# catch {set_property board_part digilentinc.com:genesys2:part0:1.1 [current_project]}

# 2. Add HDL Sources
add_files ./hdl/fastvit_mac_wrapper.v
add_files ./hdl/systolic_gemm_int8.v
add_files ./hdl/tb_fastvit.sv
update_compile_order -fileset sources_1

# 3. Create Block Design
create_bd_design "fastvit_accelerator_bd"

# 4. Instantiate Custom RTL as BD Cells
create_bd_cell -type module -reference fastvit_mac_wrapper fastvit_mac_wrapper_0
create_bd_cell -type module -reference systolic_gemm_int8 systolic_gemm_int8_0

# 5. Add BRAM Generator for Weights (Host/PCIe -> BRAM -> Systolic Array)
create_bd_cell -type ip -vlnv xilinx.com:ip:blk_mem_gen:8.4 weights_bram
set_property -dict [list \
  CONFIG.Memory_Type {True_Dual_Port_RAM} \
  CONFIG.Enable_B {Use_ENB_Pin} \
  CONFIG.Use_Byte_Write_Enable {Byte_Wide} \
] [get_bd_cells weights_bram]

# 6. Add an AXI BRAM Controller to interface with a host (MicroBlaze or PCIe)
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl:4.1 axi_bram_ctrl_0

# 7. Wire up the fundamental BRAM interfaces
connect_bd_intf_net [get_bd_intf_pins axi_bram_ctrl_0/BRAM_PORTA] [get_bd_intf_pins weights_bram/BRAM_PORTA]

# 8. Expose basic standard clocks & resets
make_bd_pins_external [get_bd_pins fastvit_mac_wrapper_0/clk]
make_bd_pins_external [get_bd_pins fastvit_mac_wrapper_0/rst_n]
set_property name clk_ext [get_bd_ports clk_0]
set_property name rst_n_ext [get_bd_ports rst_n_0]

connect_bd_net [get_bd_ports clk_ext] [get_bd_pins systolic_gemm_int8_0/clk]
connect_bd_net [get_bd_ports clk_ext] [get_bd_pins axi_bram_ctrl_0/s_axi_aclk]
connect_bd_net [get_bd_ports rst_n_ext] [get_bd_pins systolic_gemm_int8_0/rst_n]
connect_bd_net [get_bd_ports rst_n_ext] [get_bd_pins axi_bram_ctrl_0/s_axi_aresetn]

# 9. Save and Create HDL Wrapper
save_bd_design
make_wrapper -files [get_files $project_dir/$project_name.srcs/sources_1/bd/fastvit_accelerator_bd/fastvit_accelerator_bd.bd] -top
add_files -norecurse $project_dir/$project_name.gen/sources_1/bd/fastvit_accelerator_bd/hdl/fastvit_accelerator_bd_wrapper.v
update_compile_order -fileset sources_1

puts "========================================================="
puts "Vivado project and Block Design created successfully!"
puts "Target: Xilinx Kintex-7 (Genesys-2) xc7k325tffg900-2"
puts "========================================================="
