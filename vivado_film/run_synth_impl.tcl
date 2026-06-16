# run_synth_impl.tcl
# Automates Synthesis, Implementation, and Report Generation

set project_name "fastvit_hardware"
set project_dir "./vivado_project"

catch {close_project}

# Delete not just cache, but completely wipe synthesis outputs to clear file locks
file delete -force $project_dir/$project_name.cache
file delete -force $project_dir/$project_name.runs
file delete -force $project_dir/$project_name.gen/sources_1/bd/fastvit_accelerator_bd/synth
file delete -force $project_dir/$project_name.gen/sources_1/bd/fastvit_accelerator_bd/sim
file delete -force $project_dir/$project_name.gen/sources_1/bd/fastvit_accelerator_bd/hdl
file delete -force $project_dir/$project_name.gen/sources_1/bd/fastvit_accelerator_bd/ip
file delete -force $project_dir/$project_name.gen
file delete -force $project_dir/$project_name.sim

open_project $project_dir/$project_name.xpr

# Ensure compile order is automatic BEFORE opening the BD, otherwise module references fail
set_property source_mgmt_mode All [current_project]
update_compile_order -fileset sources_1

# The part change locked the block design IPs, unlock/upgrade them
update_ip_catalog
set bd_file [get_files *fastvit_accelerator_bd.bd]
open_bd_design $bd_file
catch {upgrade_bd_cells [get_bd_cells *]}

# Prevent Vivado from optimizing away block logic by exposing all unconnected pins
puts "Exposing unconnected pins to prevent optimization..."
foreach pin [get_bd_pins -of_objects [get_bd_cells *]] {
    # If a pin has no connected net, make it external
    if {[llength [get_bd_nets -quiet -of_objects $pin]] == 0} {
        puts "Making pin external: $pin"
        catch {make_bd_pins_external $pin}
    }
}
save_bd_design

# We deleted .gen, so we must regenerate the block design targets and the wrapper!
generate_target all $bd_file
set wrapper_path [make_wrapper -files $bd_file -top]
catch {add_files -norecurse $wrapper_path}

set_property top fastvit_accelerator_bd_wrapper [current_fileset]
update_compile_order -fileset sources_1

# Force the synthesis into Out-Of-Context (OOC) mode so we don't crash from mapping 
# hundreds of new external accelerator pins to physical I/O pads on the FPGA bounds.
set_property -name {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} -value {-mode out_of_context} -objects [get_runs synth_1]

puts "========================================================="
puts "Starting Synthesis..."
puts "========================================================="
reset_run synth_1
launch_runs synth_1 -jobs 18
wait_on_run synth_1

if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    puts "Synthesis failed. Please check the logs."
    exit 1
}

open_run synth_1 -name synth_1
report_utilization -file ./vivado_project/post_synth_utilization.rpt

# Ensure synthesis write operations are fully closed out by the OS
puts "Waiting for Windows file locks to release..."
after 3000

puts "========================================================="
puts "Starting Implementation..."
puts "========================================================="
# Clean the impl_1 directory explicitly to avoid write-lock errors
catch {file delete -force $project_dir/$project_name.runs/impl_1}

reset_run impl_1
launch_runs impl_1 -jobs 18
wait_on_run impl_1

if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    puts "Implementation failed. Please check the logs."
    exit 1
}

open_run impl_1
report_utilization -file ./vivado_project/post_impl_utilization.rpt
report_timing_summary -file ./vivado_project/post_impl_timing.rpt

puts "========================================================="
puts "Hardware Build Complete!"
puts "========================================================="
