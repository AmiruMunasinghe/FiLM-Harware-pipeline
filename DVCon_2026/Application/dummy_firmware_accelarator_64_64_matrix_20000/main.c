#include "uart.h"
#include "xmodem.h"
#include "stdlib.h"
#include "film_test_vectors.h"

/*
 * DVCon 2026 - FiLM task-conditioned reasoning accelerator test firmware.
 *
 * The accelerator (ACCELERATOR_IP, base 0x20040000) has two compute modes:
 *
 *   mode 0 (element-wise): reads two 64-byte INT8 buffers from internal SRAM
 *   via its AXI4 master, multiplies them element-wise with signed saturation
 *   to [-128, 127], and writes the 64-byte result back (TEST 1).
 *
 *   mode 1 (FiLM): runs the full task-conditioned reasoning pipeline in
 *   hardware - gamma/beta MLPs from the on-chip task-embedding ROM, FiLM
 *   modulation of N object embeddings DMA-fetched from SRAM, a 3-layer
 *   INT8 scorer MLP and a bitonic sort - then writes 64 bytes of results
 *   (logits, sorted indices, best pick) back to SRAM (TEST 2).
 *
 * All buffers live in the SoC 128KB RAM (0x0002_0000 - 0x0003_FFFF); DDR3 is
 * not used.
 *
 * Register map (control/status matches the official example accelerator):
 *   0x00 : control/status  [0]=start (W), [1]=done (R, sticky), [2]=busy (R)
 *   0x04 : mode            [1:0] 0=element-wise, 1=FiLM
 *   0x08 : FiLM config     [3:0]=task_id (0..13), [12:8]=num_objects (1..16)
 *   0x10 : input A address LSB      0x14 : input A address MSB
 *          (mode 1: object embeddings base address)
 *   0x1c : input B address LSB      0x20 : input B address MSB
 *   0x28 : output C address LSB     0x2c : output C address MSB
 *   0x30 : FiLM RESULT (RO) {16'd0, best_logit[7:0], best_idx[7:0]}
 *
 * NOTE: all MMIO accesses use inline volatile casts (no initialized global
 * pointers) because the build flow strips .sdata from the boot image, so
 * small statically initialized globals would never receive their values.
 * The large FiLM test vector tables are const and live in .rodata, which
 * the build flow keeps.
 */

UL g_program_entry;
volatile UL core_flag;
UL g_dtb_address;

#define ACC_BASE       0x20040000UL
#define BUF_A_ADDR     0x20000UL
#define BUF_B_ADDR     0x22000UL
#define BUF_C_ADDR     0x24000UL
#define BUF_WORDS      16          /* 64 bytes = 16 x 32-bit words */

/* FiLM test buffers (all in internal 128KB SRAM) */
#define FILM_OUT_ADDR  0x26000UL   /* 64-byte result burst              */
#define FILM_OBJ_ADDR  0x28000UL   /* 16 x 512B object embeddings (8KB) */
#define FILM_OBJ_WORDS 1024        /* 8KB = 1024 x 64-bit words         */
#define FILM_TASK_ID   9           /* task 10, 0-based ("serve wine")   */
#define FILM_NUM_OBJS  16

#define REG32(a)       (*(volatile unsigned int *)(a))
#define ACC_CTRL       REG32(ACC_BASE + 0x00)
#define ACC_MODE       REG32(ACC_BASE + 0x04)
#define ACC_FILM_CFG   REG32(ACC_BASE + 0x08)
#define ACC_A_LSB      REG32(ACC_BASE + 0x10)
#define ACC_A_MSB      REG32(ACC_BASE + 0x14)
#define ACC_B_LSB      REG32(ACC_BASE + 0x1c)
#define ACC_B_MSB      REG32(ACC_BASE + 0x20)
#define ACC_C_LSB      REG32(ACC_BASE + 0x28)
#define ACC_C_MSB      REG32(ACC_BASE + 0x2c)
#define ACC_RESULT     REG32(ACC_BASE + 0x30)

#define write_csr(reg, val) ({ \
  asm volatile ("csrw " #reg ", %0" :: "rK"(val)); })

void Flush_Cache_data(void)
{
    write_csr(0x5c8, 1);
    write_csr(0x5c0, 1);
}

/* Software golden model: signed INT8 multiply with saturation */
static int sat_int8_mul(int a, int b)
{
    int p = a * b;
    if (p > 127)  p = 127;
    if (p < -128) p = -128;
    return p & 0xff;
}

int main(void)
{
    volatile unsigned int *buf_a = (volatile unsigned int *)(BUF_A_ADDR);
    volatile unsigned int *buf_b = (volatile unsigned int *)(BUF_B_ADDR);
    volatile unsigned int *buf_c = (volatile unsigned int *)(BUF_C_ADDR);
    unsigned int status;
    int i, errors = 0;

    init_uart(0x1b);
    printf("S>\n");

    /* Input A: bytes 0x01..0x40 (1..64). Word i carries bytes 4i+1..4i+4. */
    for (i = 0; i < BUF_WORDS; i++)
        buf_a[i] = 0x04030201 + (unsigned int)i * 0x04040404;

    /* Input B: every byte = 2 */
    for (i = 0; i < BUF_WORDS; i++)
        buf_b[i] = 0x02020202;

    /* Clear output region so a stale PASS is impossible */
    for (i = 0; i < BUF_WORDS; i++)
        buf_c[i] = 0;

    /* Make sure input data is visible to the accelerator's AXI master */
    Flush_Cache_data();

    /* Program buffer addresses and trigger */
    ACC_A_LSB = (unsigned int)BUF_A_ADDR;
    ACC_A_MSB = 0x0;
    ACC_B_LSB = (unsigned int)BUF_B_ADDR;
    ACC_B_MSB = 0x0;
    ACC_C_LSB = (unsigned int)BUF_C_ADDR;
    ACC_C_MSB = 0x0;
    ACC_CTRL  = 0x1;

    /* Poll sticky DONE (bit 1) */
    while (1) {
        status = ACC_CTRL;
        if ((status & 0x2) == 0x2)
            break;
    }

    /* Ensure the CPU sees the accelerator's result, not cached data */
    Flush_Cache_data();

    /* Verify against golden model: C[k] = sat_int8(A[k] * B[k]) */
    for (i = 0; i < BUF_WORDS; i++) {
        unsigned int a = buf_a[i];
        unsigned int b = buf_b[i];
        unsigned int c = buf_c[i];
        unsigned int expect = 0;
        int k;
        for (k = 0; k < 4; k++) {
            int a8 = (int)((signed char)((a >> (8 * k)) & 0xff));
            int b8 = (int)((signed char)((b >> (8 * k)) & 0xff));
            expect |= ((unsigned int)sat_int8_mul(a8, b8)) << (8 * k);
        }
        if (c != expect)
            errors++;
    }

    printf("C0:%x\n", buf_c[0]);
    printf("C15:%x\n", buf_c[BUF_WORDS - 1]);
    if (errors == 0)
        printf("PASS\n");
    else
        printf("FAIL:%x\n", errors);

    /* ================================================================
     * TEST 2: FiLM task-conditioned reasoning pipeline (mode 1).
     * 16 MobileCLIP object embeddings are copied to SRAM; the engine
     * computes gamma/beta MLPs, FiLM modulation, the 3-layer scorer
     * and a bitonic sort fully in hardware. Results are verified
     * bit-exact against the NumPy INT8 golden model.
     * ================================================================ */
    {
        volatile unsigned long long *obj =
            (volatile unsigned long long *)(FILM_OBJ_ADDR);
        volatile unsigned long long *out =
            (volatile unsigned long long *)(FILM_OUT_ADDR);
        unsigned int result;
        int ferrors = 0;

        printf("F>\n");

        /* Stage object embeddings and clear the output burst region */
        for (i = 0; i < FILM_OBJ_WORDS; i++)
            obj[i] = film_obj_words[i];
        for (i = 0; i < 8; i++)
            out[i] = 0;
        Flush_Cache_data();

        /* mode=FiLM, task/config, object base (input A), output base */
        ACC_MODE     = 0x1;
        ACC_FILM_CFG = (FILM_NUM_OBJS << 8) | FILM_TASK_ID;
        ACC_A_LSB    = (unsigned int)FILM_OBJ_ADDR;
        ACC_A_MSB    = 0x0;
        ACC_C_LSB    = (unsigned int)FILM_OUT_ADDR;
        ACC_C_MSB    = 0x0;
        ACC_CTRL     = 0x1;

        /* Poll sticky DONE (bit 1) */
        while (1) {
            status = ACC_CTRL;
            if ((status & 0x2) == 0x2)
                break;
        }

        Flush_Cache_data();

        /* Verify the 64-byte result burst against the golden vectors */
        for (i = 0; i < 8; i++) {
            if (out[i] != film_golden_words[i])
                ferrors++;
        }

        /* Verify the direct RESULT register: {best_logit, best_idx} */
        result = ACC_RESULT;
        if ((result & 0xffff) != (unsigned int)(film_golden_words[3] & 0xffff))
            ferrors++;

        printf("BEST:%x\n", result);
        if (ferrors == 0)
            printf("FPASS\n");
        else
            printf("FFAIL:%x\n", ferrors);

        /* Restore legacy mode */
        ACC_MODE = 0x0;
    }

    while (1);
}
