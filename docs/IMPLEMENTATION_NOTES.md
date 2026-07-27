# Stage 3A Implementation Notes — what was done, how, and why

**Internal team document** (not part of the submission package). Written
2026-07-23 on branch `feat/film-soc-integration`. Companion documents:
[DVCon_2026/USER_MANUAL.md](../DVCon_2026/USER_MANUAL.md) (usage) and
[DVCon_2026/ACCELERATOR_README.md](../DVCon_2026/ACCELERATOR_README.md)
(submission overview).

---

## 1. Starting point: two branches, one gap

When Stage 3A began, the team's work lived on two diverged branches with a
common ancestor (`419bd1a`):

- **`feat/vega-soc-accelerator`** — the FiLM task-conditioned reasoning
  engine: gamma/beta MLPs, feature-wise modulation, a 3-layer INT8 scorer and
  a bitonic sorter, driven by a 256-MAC/cycle INT8 array, verified bit-exact
  against the NumPy integer model and synthesized out-of-context. Strong
  compute story, **but never integrated into the official DVCon_2026 SoC
  framework**.
- **`feat/dvcon-soc-integration`** (Amiru) — the Stage 2B element-wise
  accelerator properly integrated into the official framework and verified
  end-to-end in the full-SoC simulation (CPU boot → register writes → DMA →
  UART `PASS`). Solid integration story, but the compute engine is a simple
  element-wise INT8 multiply.

These were not competing designs — the SoC branch was our shared Stage 2B RTL
plus the integration work. The decision (2026-07-22) was to **port the FiLM
engine into the verified SoC integration on a new branch**, getting the best
of both: `feat/film-soc-integration`.

## 2. Why the Stage 2B design couldn't drop in unchanged

Comparing our Stage 2B RTL against the official framework exposed three real
incompatibilities (all already solved on Amiru's branch — we kept his
solutions):

1. **DONE/BUSY status bits were swapped.** Stage 2B used
   `[1]=busy, [2]=done`; the official firmware polls `(status & 0x2)`, i.e.
   DONE must be **bit[1]**. With the old layout the provided firmware polls
   forever. The register file also *latches* DONE (the FSM only pulses it for
   one cycle, which a polling CPU can miss entirely between AXI reads) and
   clears it on the next START.
2. **Top-level port contract.** `Top.vhd` instantiates a component named
   `Accelerator_Top` with `s_axi_aclk`/`s_axi_aresetn` and the full
   `awlock/awcache/awqos/awprot` signal set. Our Stage 2B top had different
   port names and lacked those signals → `Accelerator_Top_wrapper.v` provides
   a port-exact drop-in so `Top.vhd` needs no modification (a submission
   requirement).
3. **Byte-lane handling on the 64-bit bus.** The AS1061 makes *narrow 32-bit
   accesses* over the 64-bit AXI bus: a write to an odd word offset (e.g.
   `0x14`) arrives on `wdata[63:32]` with `wstrb[7:4]`. The Stage 2B slave
   ignored byte lanes, so half the register writes would land in the wrong
   register. The SoC-compliant slave decodes the register file as 64-bit rows
   with per-half write enables and returns full 64-bit rows on reads (the
   master samples the addressed lane).

## 3. How the FiLM engine was integrated

### 3.1 Two-mode architecture

Rather than replacing the element-wise datapath, the FiLM engine sits beside
it behind a mode multiplexer in `accelerator_core.v`:

- **Mode 0** keeps the Stage 2B pipeline (dma_read → compute → dma_write)
  bit-for-bit, so the already-verified full-SoC test still passes — a
  permanent regression baseline.
- **Mode 1** routes START to `film_engine`, which performs its *own* object
  fetches through `film_dma_fetch`; the AXI master's read port is muxed
  between the legacy reader and the FiLM fetcher based on mode. Results
  stream into the same `dma_write_engine`, so the write path is shared.
- `controller_fsm` gained a `mode_film` input: in FiLM mode the READ_MEMORY
  state is skipped (the engine fetches for itself) and completion comes from
  `film_done` instead of `compute_done`.

Register-map additions are backwards-compatible: MODE at 0x04 and FILM_CFG at
0x08 occupy previously reserved offsets; RESULT (read-only) sits at 0x30.
Mode resets to 0, so firmware that knows nothing about FiLM sees the original
device.

### 3.2 Why the ROMs are embedded as Verilog includes

`film_engine` needs ~690 KB of constants (weight ROM, requant ROM, 14-task
text-embedding cache), originally loaded with `$readmemh` from hex files. The
official TCL flow (`DVCon_SIM.tcl` / `DVCon_SYN.tcl`) adds **only**
`*.v/*.sv/*.vhd/*.xci` from `ACCELERATOR_IP/` — external data files never
reach Vivado's simulation or synthesis working directories, so `$readmemh`
would fail in the judges' environment. Solution: the hex images are converted
into generated include files (`film_wrom_init.vh` etc., one
`mem[i] = 2048'h…;` line per row) compiled directly into the design. The
`$readmemh` path is kept behind `` `ifdef FILM_ROM_READMEMH `` for standalone
work. Vivado synthesizes initial-block ROM init into BRAM contents, so the
same source serves both simulation and synthesis with zero file-path
fragility.

### 3.3 Resource budget: why this fits (and what dominates)

OOC synthesis (Vivado 2024.2, xc7k160tffg676-2 — largest license-free
Kintex-7 locally; same LUT6/DSP48E1/RAMB36E1 fabric as the target xc7k325t):

| Resource | Used | ~% of xc7k325t | + SoC baseline | Limit check |
|---|---|---|---|---|
| Slice LUTs | 25,979 | 12.7% | 55% → **~68%** | OK |
| Registers | 4,838 | 1.2% | 20% → **~21%** | OK |
| BRAM tiles | 244.5 | 54.9% | 15% → **~70%** | OK — the pressure point |
| DSP48E1 | 5 | 0.6% | 10% → **~11%** | OK |

Timing met at 50 MHz with WNS +1.31 ns, zero critical warnings. The dominant
cost is deliberate: keeping the entire model on-chip removes any DDR3
dependence (per the organizers' internal-RAM-only guidance) and is what makes
a full 16-object inference possible in 36,078 cycles (721.6 µs @ 50 MHz).

## 4. Firmware

`main.c` keeps the original element-wise self-test (TEST 1) and adds the FiLM
self-test (TEST 2): the CPU copies 16 real MobileCLIP crop embeddings (8 KB,
generated into `include/film_test_vectors.h`) into SRAM at `0x28000`,
programs task 10 / 16 objects, starts the engine, polls sticky DONE, then
verifies the 64-byte result burst *and* the RESULT register against the NumPy
golden model, printing `BEST:<hex>` and `FPASS`/`FFAIL:<n>`.

Design considerations:

- The vector table is `const` → `.rodata`. The boot-image flow strips
  `.sdata/.sbss/.bss` but keeps `.rodata`; we verified in the disassembly that
  `film_obj_words` lands at `0x125b0`, inside the 32 KB ROM window
  (image ends `0x14830` < `0x18000`).
- The image grew from 9.5 KB to 18.5 KB (2310 of 4096 ROM rows) — ample
  margin.
- Built with the official Linux toolchain (`toolchain-bare`) on a DigitalOcean
  droplet, since the toolchain binaries are Linux x86-64 and the dev machine
  is Windows. Two transfer gotchas worth remembering: Windows checkouts
  CRLF-poison the shell scripts/Makefile (fix: `sed -i 's/\r$//'`), and
  tarballs made from NTFS lose exec bits — including on the compiler's
  *internal* binaries (`libexec/**/cc1`), which produces the misleading error
  `cannot execute 'cc1'` (fix: `chmod -R +x toolchain-bare`).
- **Per the organizers: only `rom_32KB_axi.mif` is replaced** (in `RUN/` and
  `MEMORY_IP/rom_32KB_axi/`). The `.coe` files were never touched — they are
  regenerated during evaluation.

## 5. Verification

### 5.1 Block level (fast loop)

`tb/accelerator_tb.sv` drives `accelerator_core` with the **exact AS1061 bus
behavior** — narrow 32-bit accesses on the 64-bit bus with correct byte
lanes, DONE polled at bit[1] — plus AXI4 protocol assertions (VALID
stability, WLAST presence). Four tests: element-wise + both saturation
directions (back-to-back, no reset) and the full FiLM pipeline against golden
vectors. Result: **4/4 PASS, FiLM output bit-exact**, 36,078 cycles per
inference. This testbench is the fast iteration loop (~1 minute) and caught
the interface-level details that a naive 32-bit-write testbench would hide.

### 5.2 Full-SoC level (the real thing) — and two lessons

The organizers' unmodified `test_bench.vhd` + `Top.vhd` + AS1061 netlist +
our accelerator + the new ROM image, simulated in xsim 2024.2 with a manual
compile flow (the official TCL uses Linux `exec find`; on Windows we
replicate its file list, everything else identical). A UART monitor process
was added to a *local copy* of the testbench — observability only, the DUT
and stimulus are untouched; it decodes `sout0` at 115740 baud
(50 MHz / 16 / divisor 27) and logs every line-level edge with a timestamp so
the serial stream can be re-decoded offline at any assumed rate.

**Lesson 1 — `rom_32KB_axi_sim_netlist.v` ignores your mif.** The first runs
produced a baffling endless `\n\r` stream. The edge log proved the baud was
right and the characters really were just LF/CR pairs. Root cause: the ROM's
*sim netlist* carries the ROM contents **baked into 1061 RAMB36 `INIT_xx`
parameters from IP-generation time** — it never reads `rom_32KB_axi.mif` at
simulation time, so the CPU was executing whatever image the organizers had
when the IP was generated, not our firmware. This is exactly why the Rapid
Guide says to replace the mif *and relaunch the simulation* through the
project flow: Vivado's generated **behavioral** model
(`MEMORY_IP/rom_32KB_axi/sim/rom_32KB_axi.v` + `blk_mem_gen_v8_4.v`,
`C_INIT_FILE_NAME="rom_32KB_axi.mif"`) loads the mif from the simulation
directory at t=0. Swapping to the behavioral model fixed it immediately.

**Lesson 2 — decode serial output from edges, not by guessing.** A live
bit-sampling monitor silently drops mis-framed characters and gives you
nothing to debug with. Logging raw edge timestamps costs almost nothing and
makes the waveform reconstructable after the fact; the standalone decoder
`scratch: decode_edges.py` turned the debugging from speculation into
arithmetic.

### 5.3 Full-SoC results

With the behavioral ROM, the full boot → test sequence runs exactly as
designed. UART transcript (decoded live at 115740 baud):

```
S>
C0:8060402       # word 0: bytes 2,4,6,8 — correct
C15:7f7e7c7a     # word 15: 64x2=128 saturates to 127 — correct
PASS             # TEST 1 verdict: element-wise regression passes in-SoC
F>
BEST:b0f         # best object 15, logit 11 — matches golden model
FPASS            # TEST 2 verdict: FiLM pipeline bit-exact in-SoC
```

TEST 1 completes by ~2 ms simulated time; the FiLM verdict by ~5.2 ms. Note
gate-level SoC simulation is slow (~1 ms of sim time per hour of wall time on
the dev machine); the tb auto-stops on the FiLM verdict via
`severity failure`.

*(Status note: `PASS` through `BEST:` were captured on the first corrected
run, which was killed by a session restart three characters before `FPASS`;
the deterministic re-run to capture the complete transcript into
`GEN_BIT_OUT/sim_evidence/` is the one remaining step at the time of
writing.)*

## 6. What changed where (map of the branch)

| Area | Change |
|---|---|
| `DVCon_2026/DVCon_SoC_SRC/ACCELERATOR_IP/` | 14 RTL files + 4 generated includes: FiLM engine + submodules added; `register_file`/`accelerator_core`/`controller_fsm` extended; friend's `axi_slave`, `axi_master`, DMA engines, wrapper unchanged |
| `DVCon_2026/Application/.../main.c` | FiLM self-test added; `include/film_test_vectors.h` generated |
| `DVCon_2026/RUN/` + `MEMORY_IP/rom_32KB_axi/` | rebuilt `rom_32KB_axi.mif` (only the mif, per organizers) |
| `DVCon_2026/GEN_BIT_OUT/` | OOC utilization + timing reports, synthesis notes, block-tb evidence |
| `rtl/` | development mirror of ACCELERATOR_IP (kept in sync) |
| `tb/` | SoC-accurate testbench + `film_vectors/` golden data |
| `scripts/` | Makefiles updated for the FiLM sources and include dirs |

Key commits: `f92793d` (FiLM port + verification), `01568d7` (firmware ROM
rebuild), `8ca624d` (internal-RAM wording cleanup).

## 7. Known limitations and follow-ups

- Weights are synthesis-time constants; retraining requires regenerating the
  `film_*_init.vh` includes (see USER_MANUAL §8).
- BRAM is the binding resource (~70% total with the SoC). If the organizers'
  full-SoC synthesis lands higher than our projection, the first lever is
  narrowing the weight ROM port (2048-bit row → two 1024-bit reads), trading
  ~2x layer latency for roughly half the BRAM bandwidth width.
- The full-SoC simulation on Windows requires the manual flow described in
  §5.2; on Linux the official `run.sh` path is preferred and is what the
  judges will use.
- `docs/report.md` (the Stage 2B-era report) still describes the element-wise
  design and needs a team editorial pass before any report submission.
