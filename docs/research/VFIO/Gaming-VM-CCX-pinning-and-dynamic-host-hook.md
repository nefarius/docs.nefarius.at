# Profiling a CPU-bound UE5 gaming VM, fixing Zen 2 CCX pinning, and adding a dynamic libvirt hook

While running **Gothic 1 Remake** (Unreal Engine 5.4, D3D12) inside the Windows 11 VFIO gaming VM (`win11-gs-gaming-vm`), frame rates sat around **39–41 FPS** at 1080p even though the passed-through RTX 3090 was only pulling ~255 W. Profiling via Vestigo, DXGI ETW, and 1 kHz kernel `SampleProf` showed that the workload was **CPU-bound** — and uncovered three compounding configuration issues: an inverted Zen 2 CCX/L3 pin map, host governor/slice tweaks that only matched a second VM (`win11-dev-vm`), and an under-sized Windows pagefile pushing commit charge to 90%.

Related:

- [Windows 11 Gaming VM with GPU pass-thru](Windows-11-Gaming-VM.md)
- [Guest CPU topology vs pin map](Guest-CPU-topology-vs-pin-map.md)
- [CPU governor for pinned KVM vCPUs](CPU-governor-for-pinned-vCPUs.md)
- [Host CPU affinity for pinned VMs](Host-CPU-affinity-for-pinned-VMs.md)

## Test setup

| Item | Configuration |
| --- | --- |
| Host | Linux Mint 22.3, kernel `6.8.0-139-generic`, ASUS ROG Crosshair VIII Hero (BIOS `4805`) |
| Host CPU | AMD Ryzen 7 3700X (8 cores / 16 threads, two 4-core CCXs: `0-3,8-11` and `4-7,12-15`, 16 MiB L3 per CCX) |
| Host memory | 62 GiB RAM, `hugepages=12288` (24 GiB static 2 MiB hugepages dedicated to the gaming VM) |
| Guest | Windows 11 26H2 (`10.0.26300.10251`), Q35/KVM, VBS/HVCI off, 0.5 ms timer, High Performance power plan |
| Guest GPU | Passed-through Palit GeForce RTX 3090 24 GB (driver `32.0.16.2147`, PCIe Gen 4 x8, 256 MiB BAR1), Looking Glass B7 D12 synchronous capture |
| Workload | Gothic 1 Remake (`G1R-Win64-Shipping.exe`, UE `5.4.3.0`, D3D12), `1920×1080` borderless, `sg.ResolutionQuality=75` (`1440×810` internal), all scalability groups `3`, `-ModsDirectory=.../EmptyMods` |
| Telemetry | Vestigo (`sample_process_metrics`, `sample_performance_counters`, `probe_scheduler_jitter`, `capture_kernel_latency_summary`, `get_memory_pressure`), `logman` DXGI ETW `Present` traces, 1 kHz `NT Kernel Logger` `SampleProf`, `nvidia-smi dmon` |

## Baseline diagnosis (6c/12t)

### Why the workload was CPU-bound (despite 89% in Task Manager)

Windows PDH `\GPU Engine(...engtype_3D)\Utilization Percentage` reported **89.0%** for `G1R-Win64-Shipping`, which at a glance looked GPU-bound. Hardware telemetry told a different story:

- **`nvidia-smi`**: GPU SM utilization averaged **53%** (`41–59%`), VRAM controller utilization **8–12%**, power draw **240–265 W / 370 W**, clocks steady at **1920 MHz / 9751 MHz** at **67–69°C** (`P0`, zero throttling), and VRAM usage **6.8 / 24 GiB**.
- **DXGI ETW (`Microsoft-Windows-DXGI`, 5 s)**: **38.65 FPS** (`25.87 ms` avg, `25.77 ms` P50), with `IDXGISwapChain::Present()` blocking for only **0.28 ms** avg (`0.46 ms` P95).
- **Single-thread RHI/Render limiter**: Every `Present` call (`198/198`) came from a single UE5 thread (`TID 2552`), running at **84.1% of one logical core** (~`21.8 ms` of CPU per `25.9 ms` frame, `82.3%` user / `1.9%` kernel). A 2-second 1 kHz `SampleProf` capture (`11,287` samples in `G1R`) attributed `TID 2552` to ~50% `G1R-Win64-Shipping.exe`, ~33% `nvwgf2umx.dll`, ~12% kernel, and ~5% `D3D12Core.dll`. Overall process CPU was `68.9%` game binary, `13.1%` kernel, `9.5%` `nvwgf2umx.dll`, `2.0%` `fmod`, `1.7%` `D3D12Core.dll`, and `0.1%` `HydraHook-Locksmith.dll`.
- **Six-core SMT saturation**: Total VM CPU averaged **55–59%** (peaking **71.4%**) across 12 logical CPUs — roughly 6.6–7.1 active threads competing on 6 physical cores across 14 busy UE5 threads (`TID 2552` at `84.1%`, four more threads at `43–53%`, one high-priority submission thread at `32.5%`, and eight TaskGraph workers at `29–34%`), generating **80,530 context switches/s** avg (**146,862/s** max).

WDDM's `3D` engine counter counts wall time during which *any* command packet is in flight in the 3D queue (including sync/barrier stalls and low-occupancy draws). The RTX 3090 was receiving a steady stream of CPU-throttled D3D12 submissions (~14–15 `dxgkrnl`/`nvlddmkm` interrupts and DPCs per frame) without saturating SM compute, VRAM bandwidth, or power.

Ruled-out subsystems at baseline:

- **Storage**: VirtIO SCSI averaged `0.25–0.64 ms` service time; `G1R` read ~2.7 MB/s once loaded.
- **PCIe / Looking Glass**: Gen 4 x8 pushed ~820–1,320 MB/s RX and ~760–985 MB/s TX (~7% of link bandwidth, 0 replays). `looking-glass-host` used `0.16%` CPU and `2.6%` GPU Copy engine.
- **Background hooks/apps**: `HydraHookManager.exe` (`0.19%` CPU), `HydraHook-Locksmith.dll` (`0.1%` of `G1R` samples), `dwm.exe` (`0.9%` CPU, `0.06%` GPU 3D).

### Three hidden configuration mismatches

1. **Inverted Zen 2 CCX / L3 pin map**:
   - With `<cache mode='passthrough'/>` on a 6-core guest, QEMU exposed **Guest L3 #0 (`16 MiB`) on `vCPU 0–7`** (`Mask=0xFF`) and **Guest L3 #1 (`16 MiB`) on `vCPU 8–11`** (`Mask=0xF00`).
   - The domain's `<cputune>` pinned `vCPU 0–3` to **Host CCX 0** (`2,10, 3,11`) and `vCPU 4–11` to **Host CCX 1** (`4,12, 5,13, 6,14, 7,15`).
   - Windows therefore scheduled cooperating threads across `vCPU 0–7` expecting shared L3 cache when `0–3` and `4–7` were on opposite physical CCXs across Infinity Fabric, while treating `4–7` and `8–11` as separate L3 domains even though they shared Host CCX 1.

2. **Host governor and slice tweaks matched `win11-dev-vm`, not `win11-gs-gaming-vm`**:
   - The host's static configuration (`/etc/default/vm-cpu-governor` `VM_CPUS=8-15`, `/etc/default/vm-host-cpus` `HOST_CPUS=0-7`, `/etc/default/irqbalance` `IRQBALANCE_BANNED_CPULIST=8-15`) was written for `win11-dev-vm` (`cpuset='8-15'`, `cores='8' threads='1'`).
   - Under `acpi-cpufreq`, every logical CPU has an independent governor policy (`affected_cpus` is a single CPU). Leaving `cpu0–7` on `ondemand` meant **half of the gaming VM's vCPUs (`2-7`, thread 0 of every core)** ran `ondemand` while their SMT siblings ran `performance`.
   - Keeping `user.slice` and `system.slice` on `AllowedCPUs=0-7` allowed host desktop and service processes (`Xorg`, `cinnamon`, `brave`, `rustdesk`, `looking-glass-client`, `libvirtd`) onto thread 0 of **all 8 physical cores**, including Host CCX 1 (`4-7`).

3. **90% Windows commit charge from a 1.5 GiB automatic pagefile**:
   - `AutomaticManagedPagefile = True` left `C:\pagefile.sys` at only **1,536 MiB**, capping total commit at `25.48 GiB`.
   - `G1R-Win64-Shipping` held `15.61 GiB` private commit (vs `4.73 GiB` working set), pushing system commit to **90.05%** (`22.92 / 25.48 GiB`) and **Memory Compression** to **2.08 GiB**, even though `11.15 GiB` of physical RAM was still free and `G1R` had 0 hard faults.

## Changes applied

### 1. 8c/16t domain XML with 4+4 CCX-aligned pinning

Updated `win11-gs-gaming-vm` via `virsh -c qemu:///system define` to expose all 8 physical cores / 16 threads in a symmetric 4+4 CCX layout. Based on each core's ACPI CPPC `highest_perf` rank (see [Host boost clocks and CPPC core ranking](#host-boost-clocks-and-cppc-core-ranking)), **Guest L3 #0 (`vCPU 0–7`) is pinned to Host CCX 0 (`0-3,8-11`)** — putting both 4.4 GHz preferred cores (`cpu0`/`cpu3`, `highest_perf=196`) at Guest Cores 0–1 — while **Guest L3 #1 (`vCPU 8–15`)**, QEMU's emulator, and both IOThreads sit on **Host CCX 1 (`4-7,12-15`)**. `<memory>` stayed at `25165824 KiB` (`24 GiB`) to match the kernel's `hugepages=12288`.

```xml
  <vcpu placement='static'>16</vcpu>
  <iothreads>2</iothreads>
  <cputune>
    <!-- Guest L3 #0 -> Host CCX 0 (highest_perf: 0=196, 3=196, 1=191, 2=186) -->
    <vcpupin vcpu='0' cpuset='0'/>
    <vcpupin vcpu='1' cpuset='8'/>
    <vcpupin vcpu='2' cpuset='3'/>
    <vcpupin vcpu='3' cpuset='11'/>
    <vcpupin vcpu='4' cpuset='1'/>
    <vcpupin vcpu='5' cpuset='9'/>
    <vcpupin vcpu='6' cpuset='2'/>
    <vcpupin vcpu='7' cpuset='10'/>
    <!-- Guest L3 #1 -> Host CCX 1 (highest_perf: 4=181, 7=176, 5=171, 6=166) -->
    <vcpupin vcpu='8' cpuset='4'/>
    <vcpupin vcpu='9' cpuset='12'/>
    <vcpupin vcpu='10' cpuset='7'/>
    <vcpupin vcpu='11' cpuset='15'/>
    <vcpupin vcpu='12' cpuset='5'/>
    <vcpupin vcpu='13' cpuset='13'/>
    <vcpupin vcpu='14' cpuset='6'/>
    <vcpupin vcpu='15' cpuset='14'/>
    <emulatorpin cpuset='6,14'/>
    <iothreadpin iothread='1' cpuset='6,14'/>
    <iothreadpin iothread='2' cpuset='5,13'/>
  </cputune>
```

```xml
  <cpu mode='host-passthrough' check='none' migratable='on'>
    <topology sockets='1' dies='1' cores='8' threads='2'/>
    <cache mode='passthrough'/>
    <feature policy='require' name='topoext'/>
  </cpu>
```

After cold-booting the guest, `GetLogicalProcessorInformationEx` inside Windows confirmed two symmetric 16 MiB L3 domains: `0xFF` (`vCPU 0–7`) and `0xFF00` (`vCPU 8–15`).

### 2. Dynamic libvirt QEMU hook for `win11-gs-gaming-vm`

Because `win11-dev-vm` still uses `8-15`, the static `0-7` / `8-15` baseline was kept untouched and a dynamic hook ([`host/libvirt-hook-qemu`](host/libvirt-hook-qemu)) was installed under `/etc/libvirt/hooks/qemu.d/` (libvirt `>= 6.5` runs executable scripts in `qemu.d/` alongside any existing `/etc/libvirt/hooks/qemu` handler without replacing it):

- **`prepare:begin`**: switches all CPUs (`0-15`) to `performance` and sets runtime `AllowedCPUs=4-7,12-15` on `user.slice` and `system.slice`, keeping **Host CCX 0 (`0-3,8-11`)** clear of host userspace while leaving Host CCX 1 for Looking Glass, Xorg, and desktop apps.
- **`release:end`**: restores the base governor from `/etc/default/cpufrequtils` (falling back to `powersave` automatically if `amd_pstate=active` is enabled and `ondemand` is not offered), re-runs `/usr/local/sbin/set-vm-cpu-governor`, and restores `user.slice`/`system.slice` `AllowedCPUs` from `/etc/default/vm-host-cpus`. If any restore step fails, the hook logs the error and exits non-zero so `libvirtd` records the incomplete restore; while the configured `GAMING_VM` remains stopped, re-run `sudo /etc/libvirt/hooks/qemu.d/50-gaming-vm-tuning <GAMING_VM> release end` (substituting the domain configured as `GAMING_VM`, e.g., `win11-gs-gaming-vm`) to reconcile manually without overwriting a newly started VM session.

Install (`install -D` creates `/etc/libvirt/hooks/qemu.d/` if it does not yet exist) and reload `libvirtd` (restarting `libvirtd` does not interrupt running VMs, and is required so `libvirtd` picks up a newly created hook script):

```bash
sudo install -D -m 0755 docs/research/VFIO/host/libvirt-hook-qemu /etc/libvirt/hooks/qemu.d/50-gaming-vm-tuning
sudo systemctl restart libvirtd
```

If `win11-gs-gaming-vm` is already running when you install the hook, restarting `libvirtd` sends a `reconnect` event rather than `prepare:begin`. Stop and start the VM once so the gaming profile is applied.

Optional overrides can be placed in `/etc/default/vm-gaming-hook` (`GAMING_VM`, `GAMING_HOST_CPUS`, `GAMING_GOVERNOR`). Stop the currently active gaming VM before changing `GAMING_VM` so its `release:end` cleanup runs before retargeting.

### 3. Explicit Windows pagefile sizing

Disabled `AutomaticManagedPagefile` and set `C:\pagefile.sys` to **8,192 MiB initial / 16,384 MiB maximum**:

```powershell
$cs = Get-CimInstance Win32_ComputerSystem
Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false }
New-CimInstance -ClassName Win32_PageFileSetting -Property @{
    Name        = 'C:\pagefile.sys'
    InitialSize = 8192
    MaximumSize = 16384
}
```

## Before vs. after measurements

All three passes were captured in the same Gothic 1 Remake save after cold-booting the VM:

- **Pass 1**: 8c/16t symmetric 4+4 CCX layout (initially with Guest L3 #0 on Host CCX 1), dynamic hook, 8–16 GiB pagefile, stock BIOS + `acpi-cpufreq`.
- **Pass 2**: Guest L3 #0 swapped onto the higher-binned Host CCX 0 (`4-7,12-15` for host slices), BIOS PBO + `+100 MHz` Boost Override enabled, and `amd_pstate=guided` added to `GRUB_CMDLINE_LINUX_DEFAULT`.

| Metric | Baseline (6c/12t, inverted CCX) | Pass 1 (8c/16t, L3 #0 on CCX 1) | Pass 2 (L3 #0 on CCX 0 + PBO + `amd_pstate=guided`) |
| --- | ---: | ---: | ---: |
| DXGI ETW FPS (5 s) | `38.65 FPS` | `42.79 FPS` (+10.7%) | **`45.89 FPS`** (**+18.7%**) |
| Frame time avg / P50 | `25.87` / `25.77 ms` | `23.37` / `22.50 ms` | **`21.79` / `21.42 ms`** |
| Frame time min / P95 / P99 / max | `20.90` / `31.05` / `34.14` / `34.66 ms` | `18.71` / `30.89` / `43.39` / `46.44 ms`\* | **`17.57` / `25.38` / `33.76` / `44.16 ms`** |
| `Present()` CPU blocking avg | `0.28 ms` | `0.27 ms` | — |
| Main UE5 `Present` thread | `84.1%` | `86.9%` | **`89.1%`** (`TID 9732`) |
| Total VM CPU avg (peak) | `55–59%` (`71.4%`) | `45.4–47.2%` (`61.9%`) | — |
| Kernel privileged CPU avg (max) | `10.1%` (`19.1%`) | `6.6%` (`13.5%`) | — |
| Context switches/s avg (max) | `80,530` (`146,862`) | `59,516` (`63,382`) | — |
| Scheduler jitter spikes >2 ms (5 s) | `35` | `5` (−86%) | — |
| Spin-gap P95 / P99 | `1.20` / `2.46 ms` | `0.60` / `1.61 ms` | — |
| RTX 3090 SM utilization (`nvidia-smi`) | `41–59%` (avg `53%`) | `56–64%` | **`61–73%`** |
| RTX 3090 power draw | `240–265 W` | `282–299 W` | **`292–305 W`** (of `370 W`) |
| Windows GPU 3D Engine (`G1R`) | `89.0%` | `91.9%` (max `93.9%`) | — |
| Windows commit charge | `90.05%` (`22.9 / 25.5 GiB`) | `69.4%` (`22.4 / 32.0 GiB`) | — |
| Memory Compression working set | `2.08 GiB` | `13.8 MiB` (−99.3%) | — |
| `G1R` working set | `4.73 GiB` | `8.72 GiB` | `8.45 GiB` |

*\*Pass 1 was taken shortly after loading the save while `G1R` was still streaming assets at `43.8 MB/s`, which elevated its P99/max tail.*

## Remaining bottleneck

Multi-core saturation, cross-CCX straddling, governor mismatch, host desktop contention, and commit pressure are resolved. What remains is the **single-thread Zen 2 ceiling on UE5's RHI/Render `Present` thread** (`TID 9732` at **89.1%** of one logical core in Pass 2), while the RTX 3090 now runs at **61–73% SM** and **~300 W** (of 370 W). Further gains on this CPU require reducing per-frame CPU draw/shadow submission work in-game (View Distance, Shadows/VSM, Foliage, or ClassicRendering presets) or moving to a higher-IPC / 3D V-Cache AM4 CPU.

## Host boost clocks and CPPC core ranking

Under the stock 16-thread game load, `k10temp` reported `Tctl` at **60.6°C** (`Tccd1` **58.5°C**) and ASUS EC reported VRM at **36.0°C** (`30.0 A` at `1.34 V`), yet all cores settled at **4,112–4,172 MHz** rather than the 3700X's 4.4 GHz spec (`cpuinfo_max_freq: 4,426 MHz`). Three factors explained that ceiling:

- **Stock 65 W TDP Precision Boost 2 limits**: 4.4 GHz is a 1–2 thread burst ceiling with idle cores parked in CC6 (`ACPI IOPORT 0x414`). With all cores active under a gaming VM, PB2 hits stock `88 W PPT / 60 A TDC / 90 A EDC` limits and settles near ~4.12–4.17 GHz regardless of cooling headroom.
- **Per-CCX silicon ranking (`/sys/devices/system/cpu/cpu*/acpi_cppc/highest_perf`)**: all four fastest cores live on **CCX 0** (`cpu0=196`, `cpu3=196`, `cpu1=191`, `cpu2=186`), while **CCX 1** holds the four slower cores (`cpu4=181`, `cpu7=176`, `cpu5=171`, `cpu6=166`, all relative to `nominal_perf=135` stock / `132` with PBO).
- **`acpi-cpufreq` driver**: even though the BIOS exposes full ACPI CPPC tables and the kernel builds `CONFIG_X86_AMD_PSTATE=y`, Zen 2 desktop defaults to `acpi-cpufreq` (`amd_pstate: driver load is disabled, boot with specific mode to enable this`) unless `amd_pstate=guided` or `amd_pstate=active` is passed on the kernel command line.

### Enabling PBO + `amd_pstate=guided`

Enabling **Precision Boost Overdrive** with `+100 MHz` Boost Clock Override in BIOS (`Advanced → AMD Overclocking → Precision Boost Overdrive`) and adding `amd_pstate=guided` to `GRUB_CMDLINE_LINUX_DEFAULT` produced:

- **Driver & scheduler**: `scaling_driver = amd-pstate`, `amd_pstate/status = guided`, `amd_pstate/prefcore = enabled`, keeping `ondemand` and `performance` governors intact for `/etc/default/cpufrequtils` and `/etc/libvirt/hooks/qemu.d/50-gaming-vm-tuning`.
- **Frequency range**: `scaling_min_freq` dropped from `2,200 MHz` to **`550 MHz`** at idle, while `cpuinfo_max_freq` rose from `4,426 MHz` to **`4,524 MHz`** (light single-thread bursts reached **`4,250 MHz`** on `cpu0`).
- **Sustained all-core gaming load**: `asusec` CPU current rose from `30.0 A` to **`38.0 A`** at `1.35 V` while `Tctl` stayed at **`60.6°C`** (`Tccd1` `59.8°C`, VRM `36.0°C`). True `acpi_cppc/feedback_ctrs` average frequency remained at **`4,107–4,125 MHz`** under full 16-thread load due to Zen 2's FIT V/F curve, with CCX 0 consistently holding ~25–30 MHz above CCX 1 (`4,125 MHz` vs `4,098–4,105 MHz`). Combined with moving Guest L3 #0 onto CCX 0, Gothic 1 Remake rose from `42.79 FPS` to **`45.89 FPS`** and P95 frame time tightened from `30.89 ms` to **`25.38 ms`**.

