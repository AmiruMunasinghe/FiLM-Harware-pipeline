# Stage 2B Deliverable 4: Makefile for Vivado
VIVADO_BIN = vivado
PROJECT_DIR = vivado_project

.PHONY: all sim synth clean run_python_vectors

all: run_python_vectors build synth sim

run_python_vectors:
	cd python && python export_fastvit_vectors.py

# Deliverable 2/4: Run Testbench Simulation
sim: run_python_vectors
	cd sim && $(VIVADO_BIN) -mode batch -source xsim_run.tcl

# Run Synthesis & Implementation
synth:
	$(VIVADO_BIN) -mode batch -source run_synth_impl.tcl

# Build Vivado Project Block Design
build:
	$(VIVADO_BIN) -mode batch -source build_project.tcl

clean:
	rm -rf $(PROJECT_DIR)
	rm -rf sim/xsim.dir sim/*.log sim/*.jou sim/*.pb
