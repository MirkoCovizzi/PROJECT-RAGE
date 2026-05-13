# PROJECT-RAGE — Rage Agents Govern the Edge

> **Hackathon Project:** Bringing eBPF-powered observability and programmable networking to the embedded edge with [Zephyr RTOS](https://zephyrproject.org/) and the [Nordic Thingy:91](https://www.nordicsemi.com/Products/Development-hardware/Nordic-Thingy-91).

---

## Table of Contents

- [Overview](#overview)
- [Motivation](#motivation)
- [Hardware: Nordic Thingy:91](#hardware-nordic-thingy91)
- [Software Stack: Zephyr RTOS](#software-stack-zephyr-rtos)
- [The Big Idea: eBPF on Zephyr](#the-big-idea-ebpf-on-zephyr)
- [Architecture](#architecture)
- [Workshop Structure](#workshop-structure)
- [Getting Started](#getting-started)
- [Goals & Milestones](#goals--milestones)
- [Contributing](#contributing)
- [License](#license)

---

## Overview

PROJECT-RAGE explores the integration of **eBPF (Extended Berkeley Packet Filter)** into the **Zephyr RTOS** for resource-constrained IoT edge devices. By running sandboxed eBPF programs directly on microcontroller-class hardware (specifically the Nordic Thingy:91), we aim to enable:

- **Dynamic, in-field programmability** — update device behaviour over-the-air without reflashing firmware.
- **Lightweight observability** — attach eBPF probes to kernel and driver hooks to collect telemetry with minimal overhead.
- **Programmable networking** — filter, shape, and route LTE-M/NB-IoT packets at the device level using eBPF socket filters.

This repository acts as the **Workshop** — a self-contained environment containing all sample code, documentation, and exercises needed to follow along or contribute to the project.

---

## Motivation

eBPF transformed Linux by allowing safe, verifiable programs to run inside the kernel without modifying kernel source or rebooting the system. The same philosophy—**"don't modify the OS; extend it safely at runtime"**—is enormously valuable in the embedded/IoT world, where:

- Over-the-air firmware updates are risky and expensive.
- Debugging production devices is hard without intrusive instrumentation.
- Network traffic policies must adapt to changing conditions in the field.

Zephyr RTOS already has a rich ecosystem (device drivers, networking stacks, Bluetooth, LTE), making it the ideal substrate to host a minimal eBPF virtual machine. PROJECT-RAGE is our proof-of-concept that this is not only *possible* but *practical*.

---

## Hardware: Nordic Thingy:91

The [Nordic Thingy:91](https://www.nordicsemi.com/Products/Development-hardware/Nordic-Thingy-91) is a battery-powered, cellular IoT prototyping platform built around the **nRF9160** System-in-Package (SiP). It provides:

| Feature | Details |
|---|---|
| **MCU** | nRF9160 (Arm Cortex-M33, 64 MHz, 1 MB Flash, 256 KB RAM) |
| **Connectivity** | LTE-M / NB-IoT / GPS (onboard antenna) |
| **Sensors** | Accelerometer, humidity, temperature, air quality, colour/light |
| **Power** | 1,440 mAh Li-Po battery with fuel gauge |
| **Debug** | SWD via 10-pin connector, USB CDC-ACM serial |

The Thingy:91 is a compelling target because:
- Its Cortex-M33 core supports **Arm TrustZone** — a natural security boundary for an eBPF verifier/sandbox.
- Its cellular modem provides a realistic, low-bandwidth channel to test eBPF-based packet filtering.
- It is already fully supported by Zephyr, minimising bring-up effort.

### Pinout & Accessories

Refer to the [official hardware documentation](https://docs.nordicsemi.com/bundle/ug_thingy91/page/UG/thingy91/intro/frontpage.html) for pinout details, expansion header usage, and battery charging information.

---

## Software Stack: Zephyr RTOS

[Zephyr](https://zephyrproject.org/) is a small, scalable, open-source RTOS designed for resource-constrained and embedded devices. Key properties relevant to PROJECT-RAGE:

- **Architecture abstractions** — hardware-agnostic kernel APIs mean our eBPF integration layer targets a stable interface, not bare metal.
- **Networking subsystem** — full BSD socket API, LTE modem offload drivers, and an IPv4/IPv6 stack (based on lwIP / native stack).
- **West meta-tool** — Zephyr's `west` build/flash/debug tool simplifies multi-repo management.
- **Extensive board support** — `nrf9160dk/nrf9160/ns` and `thingy91/nrf9160/ns` targets are first-class citizens.

### Zephyr Version

This workshop targets **Zephyr v3.6 LTS** (or later). See [DEPENDENCIES.md](DEPENDENCIES.md) *(coming soon)* for exact SDK and toolchain versions.

---

## The Big Idea: eBPF on Zephyr

### What is eBPF?

eBPF is a virtual machine embedded inside the Linux kernel (and now being ported to other contexts) that can run small, verifiable programs in response to events — network packets arriving, system calls being made, kernel functions being executed, etc.

An eBPF program:
1. Is written in a restricted subset of C (or assembled directly).
2. Is compiled to eBPF bytecode by LLVM/Clang.
3. Passes through a **verifier** that proves the program terminates and cannot crash the host.
4. Is JIT-compiled (or interpreted) and attached to a **hook point**.

### eBPF on an RTOS

On Zephyr we propose to embed a **lightweight eBPF interpreter** (such as [rbpf](https://github.com/qmonnet/rbpf) or a purpose-built C interpreter) within a dedicated Zephyr thread. Hook points are exposed through Zephyr's existing tracing and networking APIs:

```
┌─────────────────────────────────────────────────┐
│                 Zephyr Kernel                    │
│  ┌──────────┐  ┌──────────┐  ┌──────────────┐  │
│  │ LTE/IP   │  │ Sensor   │  │  Sys Trace   │  │
│  │  Stack   │  │ Drivers  │  │   Subsys     │  │
│  └────┬─────┘  └────┬─────┘  └──────┬───────┘  │
│       │             │               │           │
│  ┌────▼─────────────▼───────────────▼────────┐  │
│  │           eBPF Hook Dispatcher             │  │
│  └──────────────────┬────────────────────────┘  │
│                     │                           │
│  ┌──────────────────▼────────────────────────┐  │
│  │          eBPF Interpreter / JIT            │  │
│  │   (verifier · maps · helper calls)        │  │
│  └──────────────────┬────────────────────────┘  │
│                     │                           │
│  ┌──────────────────▼────────────────────────┐  │
│  │    eBPF Program Store (Flash / SRAM)       │  │
│  └───────────────────────────────────────────┘  │
└─────────────────────────────────────────────────┘
```

### OTA Program Loading

eBPF bytecode can be delivered to the device via:
- **LTE-M / NB-IoT** using MQTT or CoAP (e.g., via nRF Cloud or a self-hosted broker).
- **Bluetooth LE** (via the nRF52840 companion chip on the Thingy:91).
- **USB** during development/workshop sessions.

Because the eBPF verifier runs *on device*, the host only needs to push bytecode — no kernel module signing or full firmware build required.

---

## Architecture

```
Cloud / Workshop Host
        │
        │  eBPF bytecode (MQTT / CoAP / USB)
        ▼
┌──────────────────┐
│   Thingy:91      │
│  (nRF9160)       │
│                  │
│  Zephyr RTOS     │
│  ┌────────────┐  │
│  │ eBPF Agent │  │  ← loads, verifies, and runs programs
│  └────────────┘  │
│  ┌────────────┐  │
│  │ Hook Pts   │  │  ← net rx/tx, sensor poll, sys events
│  └────────────┘  │
│  ┌────────────┐  │
│  │ eBPF Maps  │  │  ← shared state between programs & app
│  └────────────┘  │
└──────────────────┘
        │
        │  Telemetry / events (MQTT / CoAP)
        ▼
  Observability Backend
  (Grafana, InfluxDB, nRF Cloud)
```

---

## Workshop Structure

This repository is organised as a hands-on workshop. Each directory is a self-contained exercise building on the previous one:

```
PROJECT-RAGE/
├── README.md                  ← You are here
├── 00-setup/                  ← Toolchain, SDK, and West workspace setup
├── 01-zephyr-hello-thingy91/  ← Blinky + serial hello on Thingy:91
├── 02-zephyr-lte/             ← LTE-M connectivity and MQTT basics
├── 03-ebpf-interpreter/       ← Integrating an eBPF interpreter into Zephyr
├── 04-ebpf-hooks/             ← Attaching programs to net and sensor hooks
├── 05-ebpf-maps/              ← Using eBPF maps for shared state
├── 06-ota-loading/            ← Pushing eBPF bytecode over LTE/MQTT
└── 07-observability/          ← Streaming telemetry to a cloud dashboard
```

> **Note:** Exercise directories will be populated progressively during and after the hackathon. Check back for updates or open a PR to contribute your own exercises!

---

## Getting Started

### Prerequisites

| Requirement | Version |
|---|---|
| [Zephyr SDK](https://docs.zephyrproject.org/latest/develop/toolchains/zephyr_sdk.html) | ≥ 0.16 |
| [West](https://docs.zephyrproject.org/latest/develop/west/index.html) | ≥ 1.2 |
| Python | ≥ 3.10 |
| CMake | ≥ 3.20 |
| nRF Connect for Desktop *(optional)* | Latest |
| LLVM/Clang (for eBPF compilation) | ≥ 16 |

### Clone & Initialise

```bash
# Create a West workspace
mkdir rage-workspace && cd rage-workspace

# Initialise with this repo as the manifest
west init -m https://github.com/canonical/PROJECT-RAGE --mr main

# Fetch all dependencies (Zephyr, nRF Connect SDK modules, etc.)
west update

# Export Zephyr CMake package
west zephyr-export
```

### Build the First Exercise

```bash
cd PROJECT-RAGE/01-zephyr-hello-thingy91

west build -b thingy91/nrf9160/ns

# Flash to a connected Thingy:91 (SWD via 10-pin header)
west flash
```

### Monitor Serial Output

```bash
minicom -D /dev/ttyACM0 -b 115200
# or:
screen /dev/ttyACM0 115200
```

---

## Goals & Milestones

| # | Milestone | Status |
|---|---|---|
| 1 | Repository & workshop scaffolding | 🟡 In Progress |
| 2 | eBPF interpreter running on Zephyr (host simulation) | ⬜ Planned |
| 3 | eBPF interpreter running on Thingy:91 (target) | ⬜ Planned |
| 4 | Network packet filter hook (LTE socket) | ⬜ Planned |
| 5 | Sensor telemetry hook | ⬜ Planned |
| 6 | OTA bytecode loading via MQTT | ⬜ Planned |
| 7 | End-to-end demo: push filter → observe effect | ⬜ Planned |

---

## Contributing

We welcome contributions! To get involved:

1. Fork this repository and create a feature branch.
2. Follow the [Zephyr coding style](https://docs.zephyrproject.org/latest/contribute/coding_guidelines/index.html) for C/C++ files.
3. Open a pull request describing your changes and which milestone it targets.

For questions, open a [GitHub Issue](https://github.com/canonical/PROJECT-RAGE/issues) or find us in the `#project-rage` channel on the Canonical engineering Mattermost.

---

## License

This project is licensed under the **Apache License 2.0** — see [LICENSE](LICENSE) for details.

Zephyr RTOS is also Apache 2.0 licensed. The Nordic nRF Connect SDK includes components under the [Nordic 5-clause license](https://developer.nordicsemi.com/nRF_Connect_SDK/doc/latest/nrf/licenses.html); see their documentation for details.
