# Screenshot Guide for DVCon Stage 2B Report

Save all screenshots to `docs/screenshots/` as PNG files with the exact filenames listed below. Each screenshot corresponds to a placeholder in the LaTeX report (`report/DVCon_Stage2B_Report.tex`) and the markdown report (`docs/report.md`).

---

## Screenshot 1: Block Diagram

**Filename:** `screenshot_block_diagram.png`  
**Used in:** Section 2 (Deliverable 6a), Figure 1

**How to capture:**

Option A — Vivado Block Design:
1. Open Vivado 2024.2
2. Open the project: `vivado_film/vivado_project/fastvit_hardware.xpr`
3. In Flow Navigator → Open Block Design
4. Click "Fit to Window" (Ctrl+0) to show the full block design
5. Screenshot the block design canvas

Option B — Custom Architecture Diagram (recommended, matches the new design):
1. Create a diagram (draw.io, Visio, or similar) showing:
   - VEGA SoC AS1061 RISC-V RV64GC processor
   - AXI4 interconnect bus
   - Accelerator block with sub-modules: AXI Slave, Register File, Controller FSM,
     FiLM Engine (containing the 16x16 INT8 MAC Array, Requantiser, Bitonic Sorter,
     Weight ROM 690 KB, Text-Embedding BRAM 7 KB), film_dma_fetch,
     legacy DMA Read Engine + Compute Engine (mode 0), DMA Write Engine, AXI Master
   - DDR3 memory (object embeddings in, ranked results out)
   - Address labels: Slave at `0x20060000`, Master accessing `0x80000000`
2. Export as PNG at 300 DPI minimum
3. Use the ASCII diagram in `docs/report.md` §2 as the reference layout

---

## Screenshot 2: Simulation Setup

**Filename:** `screenshot_sim_setup.png`  
**Used in:** Section 3 (Deliverable 6b), Figure 2

**How to capture:**
1. Open Vivado 2024.2
2. Run the simulation: `make -f scripts/Makefile.vivado sim`  
   Or from Vivado Tcl console:
   ```
   cd scripts/sim_vivado
   xvlog ../rtl/*.v
   xvlog -sv ../tb/accelerator_tb.sv
   xelab accelerator_tb -snapshot accel_tb_snapshot
   xsim accel_tb_snapshot -gui
   ```
3. In the Vivado GUI, expand the "Scope" panel on the left to show the hierarchy:
   - `accelerator_tb` (top)
     - `dut` (accelerator_top)
       - `u_axi_slave`
       - `u_register_file`
       - `u_controller_fsm`
       - `u_dma_read_engine`
       - `u_compute_engine`
       - `u_dma_write_engine`
       - `u_axi_master`
4. Screenshot the Scope hierarchy panel showing all modules

---

## Screenshot 3: Full Waveform Overview (0–2210 ns)

**Filename:** `screenshot_waveform_overview.png`  
**Used in:** Section 5 (Deliverable 6d), Figure 3

**How to capture:**
1. With simulation open in Vivado xsim GUI, add these signals to the waveform viewer:
   ```tcl
   add_wave /accelerator_tb/clk
   add_wave /accelerator_tb/resetn
   add_wave /accelerator_tb/dut/u_controller_fsm/state
   add_wave /accelerator_tb/dut/start
   add_wave /accelerator_tb/dut/busy
   add_wave /accelerator_tb/dut/done
   add_wave /accelerator_tb/dut/u_dma_read/state
   add_wave /accelerator_tb/dut/u_compute/data_a
   add_wave /accelerator_tb/dut/u_compute/data_b
   add_wave /accelerator_tb/dut/u_compute/result
   add_wave /accelerator_tb/dut/u_compute/result_valid
   add_wave /accelerator_tb/dut/u_dma_write/state
   add_wave /accelerator_tb/dut/m_axi_arvalid
   add_wave /accelerator_tb/dut/m_axi_arready
   add_wave /accelerator_tb/dut/m_axi_rvalid
   add_wave /accelerator_tb/dut/m_axi_rready
   add_wave /accelerator_tb/dut/m_axi_awvalid
   add_wave /accelerator_tb/dut/m_axi_awready
   add_wave /accelerator_tb/dut/m_axi_wvalid
   add_wave /accelerator_tb/dut/m_axi_wready
   add_wave /accelerator_tb/dut/m_axi_wlast
   add_wave /accelerator_tb/dut/m_axi_bvalid
   # FiLM engine phases (test 4)
   add_wave /accelerator_tb/dut/u_film/state
   add_wave /accelerator_tb/dut/u_film/layer_idx
   add_wave /accelerator_tb/dut/u_film/obj_idx
   add_wave /accelerator_tb/dut/u_film/result
   add_wave /accelerator_tb/dut/u_film/result_valid
   add_wave /accelerator_tb/dut/u_film/best_idx
   add_wave /accelerator_tb/dut/u_film/best_logit
   ```
2. Run the simulation: `run all` (full run ends at ~727 µs; tests 1–3 finish inside the first ~30 µs, test 4 spans ~722 µs)
3. Click "Zoom Fit" to show the full range, or zoom to the FiLM window for test 4
4. Set FSM state signals to display as enum/ASCII if possible
5. Screenshot the entire waveform window

---

## Screenshot 4: Compute Phase Detail (900–2100 ns)

**Filename:** `screenshot_waveform_compute.png`  
**Used in:** Section 5 (Deliverable 6d), Figure 4

**How to capture:**
1. From the full waveform view (Screenshot 3), zoom into the range ~900 ns to ~2100 ns:
   - Use the zoom tool or click-drag to select this time range
   - This should show: DMA read bursts, compute cycles, DMA write burst
2. Make sure `data_in` and `data_out` signals are visible and show hex values
3. The FSM state transitions (READ_MEMORY → PROCESS → WRITE_MEMORY → DONE) should be clearly visible
4. Screenshot the zoomed waveform

---

## Screenshot 5: AXI4 Master Handshake Detail

**Filename:** `screenshot_waveform_axi.png`  
**Used in:** Section 5 (Deliverable 6d), Figure 5

**How to capture:**
1. From the waveform view, focus on AXI master signals:
   - `m_axi_arvalid`, `m_axi_arready`, `m_axi_araddr`
   - `m_axi_rvalid`, `m_axi_rready`, `m_axi_rdata`, `m_axi_rlast`
   - `m_axi_awvalid`, `m_axi_awready`, `m_axi_awaddr`
   - `m_axi_wvalid`, `m_axi_wready`, `m_axi_wdata`, `m_axi_wlast`
   - `m_axi_bvalid`, `m_axi_bready`, `m_axi_bresp`
2. Add these signals if not already present:
   ```tcl
   add_wave /accelerator_tb/dut/m_axi_araddr
   add_wave /accelerator_tb/dut/m_axi_rdata
   add_wave /accelerator_tb/dut/m_axi_rlast
   add_wave /accelerator_tb/dut/m_axi_awaddr
   add_wave /accelerator_tb/dut/m_axi_wdata
   add_wave /accelerator_tb/dut/m_axi_bready
   add_wave /accelerator_tb/dut/m_axi_bresp
   ```
3. Zoom to ~1030–1950 ns to capture both read and write burst activity
4. Verify `WLAST` assertion on the last beat of each write burst
5. Screenshot the AXI handshake detail

---

## Screenshot 6: Console PASS/FAIL Output

**Filename:** `screenshot_console_output.png`  
**Used in:** Section 5 (Deliverable 6d), Figure 6

**How to capture:**
1. After `run all` completes in xsim, look at the Tcl Console panel at the bottom of the Vivado window
2. Scroll to find the simulation results block:
   ```
   ========== TEST 4: FiLM Reasoning Pipeline (task 10) ==========
     FiLM inference latency: 721560 ns (36078 cycles @ 50 MHz)
     word[0..7] ... OK
     RESULT reg: best object index 15, logit 11  OK
     TEST 4: PASS (bit-exact vs NumPy INT8 golden model)
   ========================================================
     SIMULATION RESULTS
   ========================================================
     Tests passed  : 4 / 4
     FiLM Engine   : PASS (MLPs + modulation + bitonic sort, bit-exact)
   *** ALL TESTS PASSED ***
   ```
3. Also capture the DDR3 memory dump lines showing computed output values
4. Screenshot the console output area — crop to show just the results section

---

## General Tips

- **Resolution:** Use at least 1920×1080 display resolution. Vivado windows should be maximised.
- **Font size:** If waveform text is too small, right-click in the waveform viewer and increase the font size before capturing.
- **Signal radix:** Set data signals (addresses, data buses) to hexadecimal display: right-click signal → Radix → Hexadecimal.
- **FSM states:** For `state` signals, set radix to ASCII or unsigned to show meaningful state names if the simulator supports it.
- **Cropping:** Crop screenshots to remove unnecessary taskbar, title bars, and empty space. Focus on the relevant content.
- **File format:** Save as PNG (lossless). Avoid JPEG for waveform screenshots as compression artefacts blur signal edges.

---

## Quick Reference: File Placement

```
docs/
├── screenshots/
│   ├── screenshot_block_diagram.png     (Section 2, Fig. 1)
│   ├── screenshot_sim_setup.png         (Section 3, Fig. 2)
│   ├── screenshot_waveform_overview.png (Section 5, Fig. 3)
│   ├── screenshot_waveform_compute.png  (Section 5, Fig. 4)
│   ├── screenshot_waveform_axi.png      (Section 5, Fig. 5)
│   └── screenshot_console_output.png    (Section 5, Fig. 6)
├── report.md
└── screenshot_guide.md
```

After placing the screenshots, uncomment the `\includegraphics` lines in `report/DVCon_Stage2B_Report.tex` and remove the placeholder `\fbox` blocks.
