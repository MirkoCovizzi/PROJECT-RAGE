# PROJECT-RAGE — eBPF Workshop for Zephyr RTOS

Rage Agents Govern the Edge.

This repository provides a **workshop environment** for developing and
experimenting with a new **eBPF implementation for Zephyr RTOS**. It includes
the full eBPF subsystem source code, sample applications, toolchain
configurations, and **agentic AI support** via OpenCode (with more agents
to follow).

The workshop uses [Canonical Workshop](https://canonical-workshop.readthedocs-hosted.com)
to manage an ephemeral container-based development environment powered by LXD.
All Zephyr toolchains (AMD64, ARM64, ARM, RISC-V64, Xtensa ESP32/ESP32-S3) and
the Zephyr SDK are pre-configured and available inside the environment.

## Agentic Support

The workshop integrates **agentic coding assistants** to aid development:

- **OpenCode** — An interactive CLI agent that can understand the codebase,
  implement features, fix bugs, refactor code, and run build commands.
  OpenCode operates inside the workshop container with full access to the
  toolchain, source tree, and build system.
- **Additional agents** — The workshop SDK framework supports adding more
  agent runtimes in the future.

Agents can help with everything from navigating Zephyr's build system to
writing and debugging eBPF programs, generating proofs, and analyzing
verifier output.

## What's Inside

| Component | Description |
|-----------|-------------|
| `zephyr/subsys/ebpf/` | Full eBPF subsystem: VM, verifier, proof checker, loader, hooks, maps, shell |
| `zephyr/samples/subsys/ebpf/` | Sample apps: basic (embedded), benchmark (shell-loaded), shell (interactive), tracing |
| `zephyr/samples/subsys/ebpf/scripts/verify.py` | Off-device verifier + proof generator |
| `.workshop/` | Workshop environment definition (SDKs, hooks, connections) |
| `tools/`, `scripts/`, `modules/` | Build and development support |

---

## eBPF Subsystem

This subsystem provides an **embedded eBPF runtime** for Zephyr RTOS. It
includes a bytecode verifier, a compact proof checker, an interpreter (VM),
a map abstraction, a static hook registration system, loader, shell commands,
and an off-device proof-generating verifier.

### Table of Contents

- [Architecture Overview](#architecture-overview)
- [Source Layout](#source-layout)
- [Core Concepts](#core-concepts)
  - [Hooks](#hooks)
  - [Maps](#maps)
  - [The VM](#the-vm)
  - [Helpers](#helpers)
  - [Proof System](#proof-system)
  - [Loader](#loader)
- [Configuration](#configuration)
- [Samples](#samples)
  - [basic (embedded bytecode)](#basic-embedded-bytecode)
  - [benchmark (shell-loaded)](#benchmark-shell-loaded)
  - [shell (interactive)](#shell-interactive)
  - [tracing](#tracing)
- [Build Pipeline](#build-pipeline)
  - [Compiling eBPF Programs](#compiling-ebpf-programs)
  - [Generating Proofs](#generating-proofs)
  - [Embedding Bytecode](#embedding-bytecode)
- [Shell Commands](#shell-commands)
- [Adding a New Hook](#adding-a-new-hook)
- [Writing eBPF Programs](#writing-ebpf-programs)

### Architecture Overview

```
                      ┌──────────────────────┐
                      │    eBPF Program (.c)  │
                      │  (clang -target bpf)  │
                      └──────────┬───────────┘
                                 │
                                 ▼
                      ┌──────────────────────┐
                      │   ELF object (.o)     │
                      │  + .ebpf_proof sect.  │
                      └──────────┬───────────┘
                                 │
              ┌──────────────────┼──────────────────┐
              ▼                  ▼                  ▼
   ┌──────────────────┐  ┌──────────────┐  ┌──────────────┐
   │ Embedded at      │  │ Shell        │  │ External     │
   │ compile time     │  │ (hex string) │  │ (filesystem)  │
   │ (xxd -i header)  │  │              │  │              │
   └────────┬─────────┘  └──────┬───────┘  └──────────────┘
            │                   │
            ▼                   ▼
   ┌───────────────────────────────────────────────┐
   │              ebpf_load_elf()                  │
   │  Parses ELF → extracts hook/ section & proof  │
   │  Verifies proof (on-device proof_check)       │
   └───────────────────┬───────────────────────────┘
                       │
                       ▼
   ┌───────────────────────────────────────────────┐
   │           ebpf_hook_attach()                  │
   │  Sets hook->prog = bytecode                   │
   └───────────────────┬───────────────────────────┘
                       │
                  (on event)
                       │
                       ▼
   ┌───────────────────────────────────────────────┐
   │              ebpf_hook_run()                   │
   │  Creates transient VM → loads prog → exec     │
   └───────────────────┬───────────────────────────┘
                       │
                       ▼
   ┌───────────────────────────────────────────────┐
   │              ebpf_vm_exec()                   │
   │  Interprets BPF insns with bounds checking    │
   └───────────────────────────────────────────────┘
```

### Source Layout

| File | Purpose |
|------|---------|
| `subsys/ebpf/ebpf_vm.c` | eBPF interpreter (all ALU64, ALU32, branches, memory, calls, exit) |
| `subsys/ebpf/ebpf_loader.c` | ELF parser — extracts code + proof from BPF ELF objects |
| `subsys/ebpf/ebpf_hook.c` | Hook lifecycle: init, attach, detach, run, find |
| `subsys/ebpf/ebpf_map.c` | Array map with lookup/update/delete |
| `subsys/ebpf/ebpf_proof.c` | On-device proof checker (replays compact proof) |
| `subsys/ebpf/ebpf_verify.c` | Lightweight static verifier (register bounds, forward jumps) |
| `subsys/ebpf/shell.c` | Shell commands for runtime eBPF management |
| `subsys/ebpf/Kconfig` | eBPF subsystem configuration |
| `subsys/ebpf/CMakeLists.txt` | Build definitions |
| `subsys/ebpf/ebpf.ld` | Linker section for iterable hooks |
| `include/zephyr/ebpf/ebpf_insn.h` | Instruction format + opcode definitions |
| `include/zephyr/ebpf/ebpf_vm.h` | VM struct, error codes, API |
| `include/zephyr/ebpf/ebpf_hook.h` | Hook struct, API |
| `include/zephyr/ebpf/ebpf_loader.h` | Loader API and ELF output struct |
| `include/zephyr/ebpf/ebpf_map.h` | Map struct and API |
| `include/zephyr/ebpf/ebpf_proof.h` | Proof header format + checker API |
| `include/zephyr/ebpf/ebpf_helpers.h` | Built-in helper implementations |
| `include/zephyr/ebpf/ebpf_verify.h` | Static verify API |
| `samples/subsys/ebpf/scripts/verify.py` | Off-device verifier + proof generator (Python) |

### Core Concepts

#### Hooks

A **hook** is a named attach point where an eBPF program can be installed.
Hooks are statically declared at compile time using the
`STRUCT_SECTION_ITERABLE` macro, which places them in a special linker
section (`__iterable_section_ebpf_hook`) so they are discoverable at runtime.

```c
STRUCT_SECTION_ITERABLE(ebpf_hook, policy_hook);
```

Each hook carries:

- **name** — e.g. `"hook/bench"`, `"hook/policy"`, `"hook/sched"` — must
  match the ELF section name in the eBPF program.
- **prog / prog_len** — pointer to loaded bytecode (NULL when detached).
- **helpers / helper_count** — array of native C functions callable by the
  eBPF program via `BPF_CALL`.
- **insn_limit** — max number of instructions the VM will execute (safety).
- **ctx_size** — size of the context struct passed to the eBPF program,
  used for bounds checking and proof validation.
- **maps / map_count** — up to `EBPF_HOOK_MAX_MAPS` (4) map bindings.

Lifecycle:

```c
// 1. Init (at boot)
ebpf_hook_init(&hook, "hook/policy", helpers, ARRAY_SIZE(helpers),
               4096, sizeof(struct snap_ctx));

// 2. Optionally attach maps
ebpf_hook_add_map(&hook, &my_map);

// 3. Attach a program (after loading)
ebpf_hook_attach(&hook, elf.code, elf.code_len);

// 4. Run (call from application code on each event)
int result = ebpf_hook_run(&hook, &ctx, sizeof(ctx));

// 5. Detach
ebpf_hook_detach(&hook);
```

When no program is attached (`hook->prog == NULL`), `ebpf_hook_run()`
returns 0 immediately — zero overhead.

#### Maps

Maps are fixed-size key-value stores that eBPF programs use to share data
with the host application. Currently only **array maps**
(`EBPF_MAP_TYPE_ARRAY`) are implemented, using `uint32_t` keys.

```c
static uint8_t map_buf[MAP_ENTRIES * sizeof(uint32_t)];
struct ebpf_map my_map;

ebpf_map_init_array(&my_map, sizeof(uint32_t), MAP_ENTRIES,
                    map_buf, sizeof(map_buf));
```

Map functions callable from eBPF programs:

| Helper ID | Function | Purpose |
|-----------|----------|---------|
| 2 | `ebpf_helper_map_lookup` | Look up value by key, returns pointer or 0 |
| 3 | `ebpf_helper_map_update` | Update value at key |
| 4 | `ebpf_helper_map_delete` | Delete (zero out) value at key |

eBPF programs obtain map pointers through the context struct, passed as
a `uint64_t` field (typically cast from the C map struct pointer).

#### The VM

The VM (`struct ebpf_vm`) is a stateless interpreter created transiently
each time `ebpf_hook_run()` is called. It uses a **single static global**
instance to avoid stack/heap allocation.

Key properties:

- **11 registers** (R0–R10), each 64 bits. R1 = ctx pointer, R10 = stack
  top on entry. R0 holds the return value on EXIT.
- **512-byte stack** — accessible via R10-relative loads/stores.
- **Up to 8 registered memory regions** — map data buffers are registered
  for bounds-checked access.
- **Instruction limit** — configurable per hook (default 4096).
- **Full bounds checking** — every load/store is validated against stack,
  context, and registered regions.

Supported instruction classes:

| Class | Operations |
|-------|-----------|
| ALU64 | ADD, SUB, MUL, DIV, OR, AND, LSH, RSH, MOD, XOR, MOV, ARSH, NEG |
| ALU32 | Same (zero-extended to 64-bit), plus END (byte swap) |
| LDX | Load from memory: B(8), H(16), W(32), DW(64) |
| STX | Store register to memory |
| ST | Store immediate to memory |
| LD | 64-bit immediate load (wide instruction, 2 slots) |
| JMP | JA, JEQ, JGT, JGE, JNE, JLT, JLE, JSGT, JSGE, JSLT, JSLE, JSET, CALL, EXIT |
| JMP32 | Same 32-bit comparisons |

#### Helpers

Helpers are native C functions callable from eBPF via `BPF_CALL`. The
helper ID is the immediate operand of the CALL instruction, indexing into
the hook's helper array.

Signature:

```c
uint64_t (*ebpf_helper_fn)(uint64_t r1, uint64_t r2, uint64_t r3,
                           uint64_t r4, uint64_t r5);
```

Built-in helpers (in `ebpf_helpers.h`):

| Index | Function | Purpose |
|-------|----------|---------|
| 0 | (reserved, typically NULL) | — |
| 1 | `ebpf_helper_ktime_get` | Returns `k_uptime_get()` in ms |
| 2 | `ebpf_helper_map_lookup` | Map lookup by key |
| 3 | `ebpf_helper_map_update` | Map update |
| 4 | `ebpf_helper_map_delete` | Map delete |

In eBPF C code, helpers are declared with their ID as function pointer:

```c
static uint64_t (*ebpf_map_lookup)(void *map, void *key) = (void *)2;
static uint64_t (*ebpf_map_update)(void *map, void *key,
                                    void *val, uint64_t flags) = (void *)3;
static uint64_t (*ebpf_helper_ktime_get)(void) = (void *)1;
```

The verifier (`verify.py`) uses the helper ID (the function pointer value)
to determine which helper is being called.

#### Proof System

Execution safety is guaranteed by a **two-stage verification** approach:

1. **Off-device** (Python `verify.py`): Performs full abstract
   interpretation of the eBPF program — simulates all execution paths,
   tracks register types at every program point, checks memory safety,
   valid helpers, reachable exit, etc. Produces a **compact proof** — a
   serialized record of register types at each instruction.

2. **On-device** (`ebpf_proof_check`): Replays the proof, confirming
   register type transitions are consistent. This is O(n) with no dynamic
   allocation — cheap enough for MCUs.

The proof is embedded as a `.ebpf_proof` ELF section in the object file.

Proof steps use a variable-length encoding: each step contains the PC
(4 bytes), a 16-bit register bitmap (which registers have their type
recorded at this point), and one type byte per set bit. Register types:

| Type | Value | Description |
|------|-------|-------------|
| UNINIT | 0 | Uninitialized — read is an error |
| SCALAR | 1 | A scalar (integer) value |
| CTX_PTR | 2 | Pointer to the context struct |
| STACK_PTR | 3 | Pointer to the eBPF stack |
| MAP_PTR | 4 | Pointer to a map struct |
| MAP_VALUE_PTR | 5 | Pointer to a map entry value |
| NULL | 6 | Null pointer |

#### Loader

The loader (`ebpf_load_elf`) parses a 64-bit little-endian BPF ELF object:

1. Validates ELF header: magic (`\x7fELF`), class (64-bit), encoding
   (little-endian), machine (`EM_BPF = 247`).
2. Walks section headers, finding:
   - A section with name starting with `"hook/"` — this is the code.
   - A section named `".ebpf_proof"` — the proof.
3. If `ctx_size > 0`, runs `ebpf_proof_check()` against the extracted code
   and proof.

**Two-pass loading pattern** (used by both shell and samples):
- **Pass 1**: `ebpf_load_elf(data, len, &elf, 0, 0)` — skips proof
  checking, just finds the section name to discover which hook to target.
- **Pass 2**: `ebpf_load_elf(data, len, &elf, hook->ctx_size,
  hook->helper_count)` — full verification against the hook's parameters.

### Configuration

Enable via `CONFIG_EBPF=y` in your `prj.conf`:

```kconfig
CONFIG_EBPF=y
CONFIG_EBPF_SHELL=y             # Enable shell commands
CONFIG_EBPF_SHELL_MAX_SIZE=4096 # Max ELF size for shell loading (bytes)
CONFIG_EBPF_LOG_LEVEL_DBG=y     # Debug logging
```

### Samples

#### basic (embedded bytecode)

**Location:** `samples/subsys/ebpf/basic/`

Demonstrates **compile-time embedding** of eBPF bytecode. The eBPF program
is compiled by clang, verified, converted to a C header via `xxd -i`, and
linked into the Zephyr app via `ExternalProject_Add`. The app loads the
bytecode at boot — no shell interaction needed.

The eBPF program implements a **policy enforcement engine** that checks
thread counts, memory budgets, network rates, peripheral ACLs, sensor
boot delays, and BLE intervals. Uses two maps (`event_map`, `deny_map`)
to count events and denials.

**Build:**
```bash
west build -b <board> samples/subsys/ebpf/basic/app
west flash
```

#### benchmark (shell-loaded)

**Location:** `samples/subsys/ebpf/benchmark/`

Measures eBPF execution performance. The app registers a `hook/bench` hook
and waits for a program to be loaded via the shell. Once loaded, it
benchmarks: attached execution, detached (zero) overhead, and native C
baseline.

The paired eBPF program does arithmetic operations (multiply, XOR, shift)
on the context value and returns a comparison result.

**Build:**
```bash
west build -b <board> samples/subsys/ebpf/benchmark/app
west flash
```

**Load the program at the shell:**
```bash
# First, compile the eBPF program externally:
cd samples/subsys/ebpf/benchmark/ebpf_program
cmake -B build
cmake --build build

# Generate hex string for shell loading:
xxd -p build/ebpf_program.o | tr -d '\n'

# Paste into the device shell:
ebpf load_hex <hex_string>
```

#### shell (interactive)

**Location:** `samples/subsys/ebpf/shell/`

A minimal app that registers a `hook/policy` hook with two maps and
provides the shell. Useful for interactive experimentation. Load the
`basic` sample's eBPF program at runtime.

#### tracing

**Location:** `samples/subsys/ebpf/tracing/`

Demonstrates eBPF for **scheduler tracing**. The app hooks into
`sys_trace_thread_switched_in_user()` — called on every context switch —
and runs an eBPF program that increments counters in a map. The paired
eBPF program counts total context switches and per-thread switch-ins.

Uses `CONFIG_TRACING=y` and `CONFIG_TRACING_USER=y` to enable Zephyr's
tracing infrastructure.

### Build Pipeline

#### Compiling eBPF Programs

eBPF programs are compiled with **clang** targeting the BPF architecture:

```bash
clang -target bpf -mcpu=v3 \
    -Xclang -target-feature -Xclang +alu32 \
    -O2 -Wall -Werror \
    -c ebpf_program.c -o ebpf_program.o
```

Key flags:

- `-target bpf` — Generate BPF bytecode instead of native machine code.
- `-mcpu=v3` — BPF ISA version 3 (supports ALU32 and JMP32).
- `+alu32` — Enable 32-bit ALU operations for smaller/faster code.
- `-O2` — Optimize (generates compact bytecode).
- The function must be placed in a section named `"hook/<name>"` via
  `__attribute__((section("hook/<name>")))`.

#### Generating Proofs

After compiling, run the off-device verifier:

```bash
python3 samples/subsys/ebpf/scripts/verify.py ebpf_program.o \
    --output proof.bin
```

This performs abstract interpretation and appends the `.ebpf_proof`
section to the ELF (via `llvm-objcopy`).

#### Embedding Bytecode

For compile-time embedding, convert the `.o` file to a C header:

```bash
xxd -i ebpf_program.o > ebpf_program_bytecode.h
sed -i 's/^unsigned char/__aligned(8) const unsigned char/' \
    ebpf_program_bytecode.h
sed -i 's/^unsigned int/__aligned(8) const unsigned int/' \
    ebpf_program_bytecode.h
```

The app includes the generated header:
```c
#include "ebpf_program_bytecode.h"
```

This is automated by the `ebpf_program/CMakeLists.txt` using
`ExternalProject_Add` from the app's CMakeLists.txt.

### Shell Commands

| Command | Description |
|---------|-------------|
| `ebpf list` | List all hooks with attach status and instruction count |
| `ebpf load_hex <hex>` | Load hex-encoded eBPF ELF, verify, attach to matching hook |
| `ebpf detach <hook>` | Detach program from named hook |
| `ebpf maps` | Dump map contents for all hooks |
| `ebpf stats` | Show subsystem statistics (VM config, hooks, programs) |

The `load_hex` command performs the two-pass loading pattern: first pass
discovers the section name (hook target) without proof checking, then it
re-loads with full proof verification against the hook's context size and
helper count.

### Adding a New Hook

1. **Declare** the hook in your source file:
   ```c
   STRUCT_SECTION_ITERABLE(ebpf_hook, my_hook);
   ```

2. **Initialize** it at boot:
   ```c
   ebpf_hook_init(&my_hook, "hook/my_hook", my_helpers,
                  ARRAY_SIZE(my_helpers), 4096,
                  sizeof(struct my_ctx));
   ```

3. **Optionally attach maps:**
   ```c
   ebpf_hook_add_map(&my_hook, &my_map);
   ```

4. **Call** `ebpf_hook_run()` on each event:
   ```c
   struct my_ctx ctx = { .field = value };
   int result = ebpf_hook_run(&my_hook, &ctx, sizeof(ctx));
   ```

5. **Write an eBPF program** in C with section `"hook/my_hook"`.

6. **Compile and load** via shell or embed at build time.

### Writing eBPF Programs

eBPF programs are written in a restricted subset of C:

- **No standard library** — no printf, no malloc, no libc at all.
- **Only BPF-available operations** — arithmetic, bitwise, memory
  loads/stores, conditional branches, calls to registered helpers.
- **Section attribute** — place the entry function in `"hook/<name>"`.
- **Context pointer** — R1 points to the context struct passed by the
  host. Access fields via `ctx->field`.
- **Stack** — local variables live on the eBPF stack (512 bytes max).
- **Helpers** — declared as function pointers with the helper ID:
  ```c
  static uint64_t (*ebpf_map_lookup)(void *map, void *key) = (void *)2;
  static uint64_t (*ebpf_map_update)(void *map, void *key,
                                      void *val, uint64_t flags) = (void *)3;
  ```
- **Maps** — accessed via pointer passed through the context struct:
  ```c
  void *map = (void *)ctx->map_field;
  uint32_t *val = (uint32_t *)ebpf_map_lookup(map, &key);
  ```
- **Return value** — R0 on EXIT is the return value seen by the host.

Example:

```c
#include <stdint.h>

#define SEC(name) __attribute__((section(name)))

static uint64_t (*ebpf_helper_ktime_get)(void) = (void *)1;
static uint64_t (*ebpf_map_lookup)(void *map, void *key) = (void *)2;
static uint64_t (*ebpf_map_update)(void *map, void *key,
                                    void *val, uint64_t flags) = (void *)3;

struct my_ctx {
    uint32_t event_type;
    uint32_t value;
    uint64_t map_ptr;
};

SEC("hook/my_hook")
int my_prog(struct my_ctx *ctx)
{
    void *map = (void *)ctx->map_ptr;
    uint32_t key = ctx->event_type;
    uint32_t *count = (uint32_t *)ebpf_map_lookup(map, &key);

    if (count) {
        uint32_t new_count = *count + 1;
        ebpf_map_update(map, &key, &new_count, 0);
    }

    if (ctx->value > 100) {
        return 1; /* deny */
    }
    return 0; /* allow */
}
```

### Build System Integration

The `ebpf_program/CMakeLists.txt` provides a reusable build script for
eBPF programs, automating compilation → verification → header generation.
Include it as an `ExternalProject` from your app's CMakeLists.txt:

```cmake
include(ExternalProject)
ExternalProject_Add(ebpf_program
    SOURCE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../ebpf_program
    BINARY_DIR ${CMAKE_CURRENT_BINARY_DIR}/ebpf_program
    INSTALL_COMMAND ""
)
add_dependencies(app ebpf_program)
target_include_directories(app PRIVATE
    ${CMAKE_CURRENT_BINARY_DIR}/ebpf_program
)
```

## Workshop Environment

The environment is defined in `.workshop/dev.yaml` and includes:

| SDK | Purpose |
|-----|---------|
| `opencode` | Agentic coding assistant |
| `uv` | Python package manager (for verify.py and tooling) |
| `rust` | Rust toolchain |
| `zephyr-sdk-ng` | Zephyr SDK manager |
| `zephyr-amd64` | AMD64 toolchain |
| `zephyr-arm64` | ARM64 (AArch64) toolchain |
| `zephyr-arm` | ARM (32-bit) toolchain |
| `zephyr-riscv64` | RISC-V 64-bit toolchain |
| `zephyr-xtensa-espressif-esp32s3` | Xtensa ESP32-S3 toolchain |
| `zephyr-xtensa-espressif-esp32` | Xtensa ESP32 toolchain |
| `project-hackathon` | Project-specific SDK (mounts source, modules, venv) |

Connections wire toolchains into the Zephyr SDK manager, mount the project
source tree, and link the Python virtual environment.

### Getting Started

```bash
# Launch the workshop environment
workshop launch

# Open a shell inside the workshop
workshop shell

# Build an eBPF sample
west build -b qemu_cortex_m3 samples/subsys/ebpf/basic/app

# Run the off-device verifier
python3 samples/subsys/ebpf/scripts/verify.py ebpf_program.o --output proof.bin
```
