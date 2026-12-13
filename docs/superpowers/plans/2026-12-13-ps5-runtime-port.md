# Port of the ReXGlue Runtime to PS5 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A ReXGlue project (generated C++ from an Xbox 360 XEX) builds for PS5 as a title (`eboot.bin`, packaged the way PS5_Vulkan's link recipe does it) and reaches its first frame on the console.

**Architecture:** The codegen stays on the PC, unchanged. The runtime (kernel, XAM, PPC, GPU, HID, APU, UI, filesystem) gets a PS5 platform: a CMake toolchain file for the PayloadSDK compiler, PS5 variants of the `src/base` platform files, a statically linked RADV Vulkan instead of a runtime-loaded loader, and PS5 input, audio and video-out backends in place of SDL3 and XInput. Packaging reuses PS5_Vulkan's `radv-link.sh` link recipe and `native-tool` signing.

**Tech Stack:** C++20 with the PS5 clang (`prospero-clang++`), CMake + Ninja, the PS5 libc++ and libc from PS5_Vulkan, RADV (Vulkan 1.4) from PS5_Mesa, `libps5platform.a` from PS5_PayloadSDK, `ps5-native-tool` from PS5_Vulkan.

**Spec:** None written yet. The decisions this plan depends on are in the Global Constraints below and in the Architecture paragraph; they were agreed in conversation on 2026-12-13.

## Global Constraints

- Output is a PS5 title: `dist/<TITLE_ID>/eboot.bin`, `sce_sys/param.json`, `sce_module/libc.prx`, `shaders/`, `assets/`, built by the PS5_Vulkan link recipe. A payload ELF is out of scope.
- The PC build (Windows, Linux, macOS), the codegen tool and the existing unit tests must keep passing unchanged at every task boundary.
- The Vulkan library is linked statically on PS5 (RADV from `PS5_Vulkan/.deps/native/radv-release`). The console cannot load a Vulkan loader at run time, so `kVulkanLoader` and any `dlopen` of Vulkan are not used on PS5.
- Guest memory on PS5 uses the platform's memory calls, not `mmap` with `MAP_FIXED` into arbitrary addresses, unless the Phase 0 spike proves it works on the console.
- No SDL3, XInput, D3D12 or Tracy is linked into a PS5 build.
- Host-side tools (codegen, `rexglue` CLI) are built for the PC, never for PS5.
- Title id, name and flexible memory follow the PS5_Vulkan `new-title.py` rules (`PPSA` plus five digits; flexible memory 1 GiB).

## Decisions (2026-12-13)

- **Acceptance target:** Dead Space 2, Disc 1 `default.xex` (Title ID `454108DF`, Title Update 2), already recompiled in the DS2 project (`src_tu2/`). The XEX itself is not in any repository; the user copies it to the console.
- **Guest memory:** the title asks for **1 GiB** of flexible memory (`kernel.flexibleMemorySize = 1073741824`, replacing the DS2 project's current 754974720). The guest keeps its **512 MB**. The extra memory goes to caches, not to guest RAM.
- **Cache:** the texture cache budget uses the custom-texture subsystem reused from the fork (`src/gpu/custom_texture/`, `texture_cache.cpp`). The budget is configurable (the DS2 menu offers 512 MB or 1024 MB).
- **Settings menu:** the DS2 settings menu (`src/app/ds2_settings_menu.cpp` in the DS2 project) is the in-game menu. The generic ImGui overlay of the runtime is replaced by it on PS5 (Task 16 changes accordingly).
- **Where the port lives:** the code is kept in this repository (`rexglue-sdk-prospero`). The fork `renan-marcel/rexglue-sdk-ps5` is only a source, and nothing is pushed to it.

## Reuse from `renan-marcel/rexglue-sdk-ps5`

Source: branch `ps5/build-fix-install`, which is `origin/development` plus two commits:

| Fork commit | Here | What it brings |
|---|---|---|
| `2423a30d` feat(ps5): port the PlayStation 5 platform onto development | `a113a6b3` | 111 files: `src/base/*_prospero.cpp` (memory, mapped memory, fibers, UTF-8), `src/apu/prospero`, `src/hid/prospero`, `src/ui/prospero`, the Vulkan display surface (`src/gpu/xenos/host/vulkan/vulkan_display_surface.*`), the custom-texture subsystem and texture cache, `src/texpack`, kernel memory changes, `REXGLUE_PROSPERO` |
| `599c1a67` Install only the SDK targets this configuration builds | `ec7134f6` | Keeps only the targets that exist on the configuration (SDL3, XInput and the null GPU are absent on PS5) before the install and export rules run |

Merge results (cherry-pick, `-x`):
- 47 files were new, 52 modified files matched the fork's base and applied cleanly, and 9 modified files needed a manual merge.
- Conflicts resolved: `CMakeLists.txt` keeps this repository's Clang minimum (20 on Linux, 22 on Windows, newer than the fork's 18). `include/rex/path_settings.h` takes the fork's PS5 `user_root` and `user_config_file` and keeps this repository's `cache_root`. `cmake/rexglue_install.cmake` keeps this repository's install-times logic and adds the fork's target filter.

Not yet audited (the reused code is not tested on PS5 yet): threads and sockets (`threading_posix.cpp`, `socket_posix.cpp`), dynlib, the GPU present path, and the XAM calls. Phase 0 and Phases 2 to 4 check them one by one.

Validation status: no PC build is possible on this machine yet (the WSL has clang 18 and 19, the project requires 20 or newer), and the Windows machine has no clang on the PATH. The next validation is a configure with the PS5 toolchain in WSL (`-DREXGLUE_PROSPERO=ON`).

## Review Focus

1. A guest function calls an Xbox kernel or XAM export that the PS5 port does not implement. Expected: the call logs the missing export in klog and returns a failure code. It does not jump to address 0.
2. The title starts with no `/app0` game data present, or with a missing asset. Expected: a clear klog error with the path, and a clean exit through the PS5 shell, not a crash.
3. A pad disconnects or is never connected during a frame. Expected: the input system reports an idle pad, and the frame still runs.
4. Guest allocations exceed the console's flexible memory. Expected: the allocation returns null with a logged size, and the caller handles it, instead of an unchecked crash.
5. The title is asked to exit (Quit or the system's exit request). Expected: the runtime shuts down its threads and returns to the PS5 shell through the platform's exit path.

Each line is covered by a test in the task that owns the code (Tasks 4, 6, 9, 10 and 12).

---

## Phase 0: Feasibility spike (gate for the rest of the plan)

Goal: prove on the console the three things the port depends on, before writing the platform layer. Results decide Phases 2 and 4. Output is a short written result per spike in `docs/superpowers/plans/ps5-spike-results.md`.

### Task 1: Guest memory on PS5

**Files:**
- Create: `spikes/ps5/memory/main.cpp`
- Create: `spikes/ps5/memory/CMakeLists.txt`

**Interfaces:**
- Consumes: none
- Produces: the decision, recorded in the results file, between (a) `mmap` with `MAP_FIXED_NOREPLACE` at the guest base, or (b) PS5 flexible memory (`sceKernelMapFlexibleMemory` via `platform/kernel.h`) mapped at a fixed base.

- [ ] **Step 1: Write the spike.** Reserve 4 GiB of address space at the guest base, commit 64 MiB, write and read back a pattern, and report each call's return code through klog.
- [ ] **Step 2: Build it for PS5** with the toolchain in Task 2 (use the PS5_Vulkan build layout until Task 2 exists).
- [ ] **Step 3: Run on the console** with `run.sh --menu` and read klog. Expected: the reservation and commit succeed and the pattern reads back.
- [ ] **Step 4: Record the result** in `ps5-spike-results.md`, naming the calls that worked and the ones that did not.

### Task 2: Threads, fibers and the C++ runtime

**Files:**
- Create: `spikes/ps5/threads/main.cpp`

**Interfaces:**
- Consumes: PS5_Vulkan's `app-symbols.map` and libc++ link (from `build-radv-title.sh`)
- Produces: the result whether `src/base/fiber_posix.cpp` (`ucontext`) and `threading_posix.cpp` (pthreads with affinity and names) compile and run on PS5.

- [ ] **Step 1: Write the spike.** Start 4 pthreads, name them, pin each to a core, and switch between two `ucontext` fibers 10,000 times.
- [ ] **Step 2: Run on the console** and record the result, including which calls are missing from the PS5 libc.
- [ ] **Step 3: Record the result** in `ps5-spike-results.md`.

### Task 3: Vulkan is statically linked and presents a frame

**Files:**
- Create: `spikes/ps5/vulkan/main.cpp` (based on the `rexglue` sample's `ps5/src/main.cpp` and its PS5 window path)

**Interfaces:**
- Consumes: the PS5 Vulkan WSI and video-out path already used by `ps5/src/platform.c` in the sample
- Produces: confirmation that a Vulkan 1.4 instance on RADV presents a frame from a title that links the Vulkan entry points statically.

- [ ] **Step 1: Write the spike** as the sample's `main.cpp`, with the `vkCreateInstance` and a clear-colour present loop.
- [ ] **Step 2: Run on the console** and record the frame rate and any Vulkan errors from klog.
- [ ] **Step 3: Record the result** in `ps5-spike-results.md`.

**Gate:** Tasks 1 to 3 must each report success before Phase 1 starts. If Task 1 fails, Phase 2 uses the flexible-memory path instead of the mmap path, and Task 10 changes accordingly.

---

## Phase 1: Toolchain and build integration

### Task 4: PS5 toolchain file and platform option

**Files:**
- Create: `cmake/toolchains/ps5.cmake`
- Modify: `CMakeLists.txt` (add `REXGLUE_PLATFORM` option with the value `PS5`, and the platform checks at the top)
- Modify: `cmake/rexglue_sdk.cmake` (skip the SDL3, XInput and D3D12 targets when the platform is PS5)
- Test: `tests/unit/cmake/ps5_toolchain_test.cmake` (checks the variables the toolchain sets, configured with `-DPS5_PAYLOAD_SDK=<dir>`)

**Interfaces:**
- Consumes: `PS5_PAYLOAD_SDK` (the PayloadSDK checkout or install) and `PS5_VULKAN_DIR` (PS5_Vulkan checkout), both given as cache variables
- Produces: `REXGLUE_PLATFORM=PS5` (`REXGLUE_IS_PS5` as a bool), the compiler and linker set to `prospero-clang++` and `prospero-lld`, the sysroot at `${PS5_PAYLOAD_SDK}/target`, and no SDL3, XInput, D3D12 or Tracy targets

- [ ] **Step 1: Write the failing CMake test** that configures with the PS5 toolchain and asserts `REXGLUE_IS_PS5` is `ON`, the C++ compiler is `prospero-clang++`, and `REXGLUE_GPU_D3D12` is `OFF`.
- [ ] **Step 2: Run it and confirm it fails** (the toolchain file does not exist yet).
- [ ] **Step 3: Write `cmake/toolchains/ps5.cmake`** based on `PS5_PAYLOAD_SDK/toolchain/prospero.cmake`, adding `PS5_VULKAN_DIR`.
- [ ] **Step 4: Add the platform option** to the top-level `CMakeLists.txt` and the target guards in `rexglue_sdk.cmake`.
- [ ] **Step 5: Run the test** and confirm it passes. Then configure the PC build (no toolchain) and confirm nothing changed in its target list.
- [ ] **Step 6: Commit** with `build: add the PS5 toolchain and platform option`.

### Task 5: Host codegen built for the PC inside a PS5 build

**Files:**
- Modify: `cmake/rexglue_codegen.cmake` (run codegen from a host build of `rexglue`)
- Test: `tests/unit/cmake/ps5_host_codegen_test.cmake`

**Interfaces:**
- Consumes: the platform option from Task 4
- Produces: a host `rexglue` executable, built with the host toolchain, that the PS5 build calls to generate sources

- [ ] **Step 1: Write the failing test** that configures a PS5 build and asserts the codegen tool target is a host (non-cross) executable.
- [ ] **Step 2: Run it and confirm it fails.**
- [ ] **Step 3: Add an ExternalProject or `try_compile`-style host build** of the codegen tool, invoked from `rexglue_codegen.cmake`.
- [ ] **Step 4: Run the test** and confirm it passes.
- [ ] **Step 5: Commit** with `build: build the codegen tool for the host in PS5 builds`.

---

## Phase 2: Platform layer (`src/base`)

Each task adds PS5 files next to the existing `_posix` and `_win` files and selects them in `src/base/CMakeLists.txt`. Test: a PS5 build of `rexbase` compiles, and the host unit tests for that file still pass.

### Task 6: PS5 memory and mapped memory

**Files:**
- Create: `src/base/memory_ps5.cpp`, `src/base/mapped_memory_ps5.cpp`
- Modify: `src/base/CMakeLists.txt`
- Test: `tests/unit/base/memory_ps5_test.cpp` (runs on PS5 only, through the test runner)

**Interfaces:**
- Consumes: the decision from Task 1 (`mmap` or flexible memory)
- Produces: the `rex::memory` reserve, commit, decommit and protect calls used by `memory_posix.cpp`, with the same signatures

- [ ] **Step 1: Write the PS5 test** for reserve, commit, protect and free, with the sizes from Task 1. Assert the null return for an allocation past the flexible-memory limit (Review Focus line 4).
- [ ] **Step 2: Run it on the console** and confirm it fails.
- [ ] **Step 3: Implement** the PS5 variant using the Task 1 result.
- [ ] **Step 4: Run it on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `base: add PS5 memory and mapped memory`.

### Task 7: PS5 threads, fibers and clocks

**Files:**
- Create: `src/base/threading_ps5.cpp`, `src/base/clock_ps5.cpp`
- Modify: `src/base/CMakeLists.txt`
- Test: `tests/unit/base/threading_ps5_test.cpp`

**Interfaces:**
- Consumes: the Task 2 result (which pthread and `ucontext` calls work)
- Produces: the same thread, fiber and clock interfaces as `threading_posix.cpp` and `clock_posix.cpp`

- [ ] **Step 1: Write the PS5 test** for thread start, name, affinity and join, and for a fiber switch.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement** the PS5 variant. Where Task 2 found a missing libc call, provide it through `ps5/src/platform.c`'s existing shims instead of a new mechanism.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `base: add PS5 threads, fibers and clocks`.

### Task 8: PS5 sockets, dynamic loading, crash handling and logging

**Files:**
- Create: `src/base/socket_ps5.cpp`, `src/base/dynlib_ps5.cpp`, `src/base/crash_ps5.cpp`, `src/base/log_sink_ps5.cpp`
- Modify: `src/base/CMakeLists.txt`
- Test: `tests/unit/base/log_sink_ps5_test.cpp`

**Interfaces:**
- Consumes: the sink interface that `src/base/log_sink_posix.cpp` implements, and `platform/klog.h` from the PayloadSDK
- Produces: a log sink that writes to klog (the console's log, read with `ps5_console.py klog`), a socket layer that returns `kNotSupported` where PS5 has no socket, a dynlib layer whose `Open` returns an error (PS5 titles link everything statically), and a crash handler that logs the fault address and exits

- [ ] **Step 1: Write the PS5 log test** asserting each log line reaches klog.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement the four files.** `dynlib_ps5` returns an error for any library name, with the message in the log.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `base: add PS5 sockets, dynamic loading, crash handling and klog`.

### Task 9: PS5 path settings and host file system

**Files:**
- Create: `src/base/path_ps5.cpp`, `src/filesystem/host_file_ps5.cpp`
- Modify: `src/base/CMakeLists.txt`, `src/filesystem/CMakeLists.txt`
- Test: `tests/unit/filesystem/host_file_ps5_test.cpp`

**Interfaces:**
- Consumes: `platform/file.h` from the PayloadSDK
- Produces: the title folder as `/app0`, saves as `/data`, and a host file backend (`host_file_posix.cpp`'s interface) that returns "not found" with a logged path for a missing asset (Review Focus line 2)

- [ ] **Step 1: Write the PS5 file tests** for open, read, a missing file, and the path mapping of `/app0` and `/data`.
- [ ] **Step 2: Run on the console** and confirm they fail.
- [ ] **Step 3: Implement** the PS5 path and file backend.
- [ ] **Step 4: Run on the console** and confirm they pass.
- [ ] **Step 5: Commit** with `filesystem: add the PS5 host file backend and paths`.

---

## Phase 3: Kernel and XAM

### Task 10: Missing exports fail safely

**Files:**
- Modify: `src/kernel/xboxkrnl/xboxkrnl_io.cpp` and the export table in `src/kernel/xboxkrnl/export_table.inc`
- Modify: `src/kernel/xam/xam_forwards.cpp`
- Test: `tests/unit/kernel/missing_export_test.cpp`

**Interfaces:**
- Consumes: the existing export table
- Produces: an unimplemented export that logs its name in klog and returns `kNotImplemented` (Review Focus line 1), with no jump to address 0

- [ ] **Step 1: Write the failing test** that calls an export marked missing and asserts the log line and the return code.
- [ ] **Step 2: Run it and confirm it fails.**
- [ ] **Step 3: Implement** the fallback stub used for every export that has no body.
- [ ] **Step 4: Run the test** and confirm it passes on the PC build. Then run it on the console.
- [ ] **Step 5: Commit** with `kernel: log and fail unimplemented exports instead of jumping to 0`.

### Task 11: Minimal XAM for a title start

**Files:**
- Create: `src/xam/xam_ps5.cpp` (only the calls the first title needs)
- Test: `tests/unit/xam/xam_ps5_test.cpp`

**Interfaces:**
- Consumes: the export registration from Task 10
- Produces: the XAM calls a title makes before its first frame (the list is taken from the first real XEX's imports, recorded in the Phase 8 acceptance step)

- [ ] **Step 1: Write the test** for each XAM call the first title makes, returning the values it expects.
- [ ] **Step 2: Run it and confirm it fails.**
- [ ] **Step 3: Implement** the calls.
- [ ] **Step 4: Run the test** on PC and on the console.
- [ ] **Step 5: Commit** with `xam: add the calls a title needs to start on PS5`.

---

## Phase 4: GPU

### Task 12: Statically linked Vulkan on PS5

**Files:**
- Modify: `src/gpu/xenos/host/library_name.h` (add a PS5 branch that names no loader)
- Create: `src/gpu/xenos/host/vulkan_static_ps5.cpp` (fills the Vulkan entry points from the static link, not `dlopen`)
- Modify: `src/gpu/xenos/CMakeLists.txt` (link RADV from `PS5_VULKAN_DIR` on PS5)
- Test: `tests/unit/gpu/vulkan_static_ps5_test.cpp`

**Interfaces:**
- Consumes: the Task 3 result (the sample's Vulkan path), and RADV's archive at `${PS5_VULKAN_DIR}/.deps/native/radv-release/lib/libvulkan_radeon.ps5.a`
- Produces: a Vulkan provider with the same interface as the existing `vulkan` provider, reporting Vulkan 1.4 on RADV

- [ ] **Step 1: Write the test** that creates an instance and a device on PS5 and reports the API version.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement** the static provider and the link.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `gpu: link Vulkan statically on PS5`.

### Task 13: Presentation through PS5 video-out

**Files:**
- Create: `src/gpu/present_ps5.cpp` (video-out presenter, using the sample's `ps5/src/platform.c` path)
- Modify: `src/gpu/present_thread.cpp` (select the PS5 presenter)
- Test: `tests/unit/gpu/present_ps5_test.cpp`

**Interfaces:**
- Consumes: `platform/videoout.h`, and the swapchain from Task 12
- Produces: a frame presented at 3840x2160, the mode the sample uses

- [ ] **Step 1: Write the test** that presents 60 frames and asserts the frame count reported by video-out.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement** the presenter.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `gpu: present through PS5 video-out`.

---

## Phase 5: Input and audio

### Task 14: PS5 pad input

**Files:**
- Create: `src/hid/ps5/ps5_input_driver.cpp`, `src/hid/ps5/ps5_input_driver.h`
- Create: `src/hid/ps5/CMakeLists.txt`
- Modify: `src/hid/CMakeLists.txt`
- Test: `tests/unit/hid/ps5_input_driver_test.cpp`

**Interfaces:**
- Consumes: `platform/` pad reads from the PayloadSDK (the same pad API the sample uses for its settings window)
- Produces: the input driver interface used by `input_system.cpp`, with an idle pad when no controller is connected (Review Focus line 3)

- [ ] **Step 1: Write the test** for button and stick reads and for an idle pad.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement** the driver.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `hid: add the PS5 pad driver`.

### Task 15: PS5 audio

**Files:**
- Create: `src/apu/ps5/ps5_audio_driver.cpp`, `src/apu/ps5/ps5_audio_driver.h`
- Create: `src/apu/ps5/CMakeLists.txt`
- Modify: `src/apu/CMakeLists.txt`
- Test: `tests/unit/apu/ps5_audio_driver_test.cpp`

**Interfaces:**
- Consumes: the audio driver interface used by `audio_system.cpp`, and the PS5 audio output from the PayloadSDK
- Produces: an audio driver that mixes into the output at the rate the runtime uses

- [ ] **Step 1: Write the test** that opens the output, writes one buffer and closes it.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement** the driver.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `apu: add the PS5 audio driver`.

---

## Phase 6: UI

### Task 16: On-screen UI without SDL3

**Files:**
- Create: `src/ui/ps5/ps5_ui_driver.cpp`, `src/ui/ps5/ps5_ui_driver.h`, `src/ui/ps5/CMakeLists.txt`
- Modify: `src/ui/CMakeLists.txt` (select the PS5 driver, drop `sdl3` targets on PS5)
- Test: `tests/unit/ui/ps5_ui_driver_test.cpp`

**Interfaces:**
- Consumes: the UI driver interface in `ui_system.cpp`, and the ImGui build that the sample already uses
- Produces: the runtime's overlay drawn on PS5, with the file dialog and message box returning "cancelled" until the console versions are written

- [ ] **Step 1: Write the test** that draws one overlay frame and asserts the call returns.
- [ ] **Step 2: Run on the console** and confirm it fails.
- [ ] **Step 3: Implement** the driver.
- [ ] **Step 4: Run on the console** and confirm it passes.
- [ ] **Step 5: Commit** with `ui: add the PS5 overlay driver`.

---

## Phase 7: Packaging

### Task 17: Title packaging from a rexglue project

**Files:**
- Create: `cmake/rexglue_ps5_title.cmake` (function `rexglue_ps5_title(<target> TITLE_ID <id> NAME <name>)`)
- Modify: `cmake/rexglue_project.cmake` (call it when the platform is PS5)
- Test: `tests/unit/cmake/rexglue_ps5_title_test.cmake`

**Interfaces:**
- Consumes: the linked runtime from Phases 2 to 6, the link recipe at `${PS5_VULKAN_DIR}/tools/radv-link.sh` (via `tools/link-title.sh`), and `${PS5_VULKAN_DIR}/tools/build-radv-title.sh` as the reference layout
- Produces: `dist/<TITLE_ID>/eboot.bin`, `sce_sys/param.json`, `sce_module/libc.prx`, and the assets folder

- [ ] **Step 1: Write the test** that builds a title folder and checks each expected file exists.
- [ ] **Step 2: Run it and confirm it fails.**
- [ ] **Step 3: Implement** the function by calling the PS5_Vulkan scripts from CMake.
- [ ] **Step 4: Run the test** and confirm it passes.
- [ ] **Step 5: Commit** with `build: package a rexglue project as a PS5 title`.

---

## Phase 8: Acceptance on the console

### Task 18: A rexglue project reaches its first frame

**Files:**
- Create: `tests/ps5/first_frame/README.md` (the acceptance procedure)
- Create: `tests/ps5/first_frame/run_acceptance.sh`

**Interfaces:**
- Consumes: the packaged title from Task 17 and one real XEX chosen by the user
- Produces: the record of the first frame (the frame count and the last klog lines), with the XEX name and the commit hash

- [ ] **Step 1: Choose the XEX** with the user (open question 1 below) and record its import list.
- [ ] **Step 2: Package it** with `rexglue_ps5_title` and deploy it to the console.
- [ ] **Step 3: Run `run_acceptance.sh`**, which runs the title for 300 frames and collects klog.
- [ ] **Step 4: Check the result** against the acceptance rule below, and record it in the README.
- [ ] **Step 5: Commit** with `test: record the first PS5 frame of <XEX name>`.

**Acceptance rule:** the title draws 300 frames, klog has no crash record and no GPU fault, and every missing export appears in klog with its name (Review Focus line 1).

---

## Answered (2026-12-13)

1. The acceptance XEX is Dead Space 2, Disc 1 `default.xex` (see Decisions). Task 11's XAM list comes from that XEX's imports.
2. Flexible memory is 1 GiB. Phase 0 Task 1 still checks that the console grants it alongside the host allocations.
3. The overlay is the DS2 settings menu, not the generic ImGui overlay (see Decisions). Task 16 becomes "port the DS2 menu to the PS5 build".
