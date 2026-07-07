# Stage 2B Deliverable 4: Makefile for Vivado
VIVADO_BIN = vivado
XVLOG = xvlog
XELAB = xelab
XSIM  = xsim
PROJECT_DIR = vivado_project

.PHONY: all export sim_fastvit synth_ooc build clean

all: export sim_fastvit synth_ooc

# Quantise the FiLM model + a real FastViT layer, export ROM hex, requant
# params and bit-exact golden vectors (writes python/film_hw/)
export:
	cd python && python export_film_hw.py && python export_fastvit_hw.py

# Standalone FastViT INT8 GEMM engine simulation (real MobileCLIP weights)
sim_fastvit:
	cd sim && $(XVLOG) --sv -i ../python/film_hw \
	    ../../rtl/film_requant.v ../../rtl/film_mac_array.v \
	    ../hdl/fastvit_mac_wrapper.v ../hdl/tb_fastvit.sv
	cd sim && $(XELAB) tb_fastvit -s fastvit_snap -timescale 1ns/1ps
	cd sim && $(XSIM) fastvit_snap -runall

# Out-of-context synthesis of the full accelerator for Genesys-2 (K7 325T)
synth_ooc:
	$(VIVADO_BIN) -mode batch -source run_synth_ooc.tcl

# Build Vivado Project Block Design (legacy flow)
build:
	$(VIVADO_BIN) -mode batch -source build_project.tcl

clean:
	rm -rf $(PROJECT_DIR) synth_ooc
	rm -rf sim/xsim.dir sim/*.log sim/*.jou sim/*.pb
