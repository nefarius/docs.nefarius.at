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

Because `win11-dev-vm` still uses `8-15`, the static `0-7` / `8-15` baseline was kept untouched and a dynamic hook ([`host/libvirt-hook-qemu`](host/libvirt-hook-qemu)) was installed at `/etc/libvirt/hooks/qemu`:

- **`prepare:begin`**: switches all CPUs (`0-15`) to `performance` and sets runtime `AllowedCPUs=4-7,12-15` on `user.slice` and `system.slice`, keeping **Host CCX 0 (`0-3,8-11`)** clear of host userspace while leaving Host CCX 1 for Looking Glass, Xorg, and desktop apps.
- **`release:end`**: restores the base governor from `/etc/default/cpufrequtils` (falling back to `powersave` automatically if `amd_pstate=active` is enabled and `ondemand` is not offered), re-runs `/usr/local/sbin/set-vm-cpu-governor`, and restores `user.slice`/`system.slice` `AllowedCPUs` from `/etc/default/vm-host-cpus`.

Install and reload `libvirtd` (restarting `libvirtd` does not interrupt running VMs, and is required so `libvirtd` picks up a newly created hook script):

```bash
sudo install -m 0755 docs/research/VFIO/host/libvirt-hook-qemu /etc/libvirt/hooks/qemu
sudo systemctl restart libvirtd
```

Optional overrides can be placed in `/etc/default/vm-gaming-hook` (`GAMING_VM`, `GAMING_HOST_CPUS`, `GAMING_GOVERNOR`).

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

Both passes were captured in the same Gothic 1 Remake save after cold-booting the VM into the new configuration.

| Metric | Baseline (6c/12t, inverted CCX, 1.5 GiB pagefile) | After (8c/16t, 4+4 CCX, hook, 8–16 GiB pagefile) |
| --- | ---: | ---: |
| DXGI ETW FPS (5 s) | `38.65 FPS` | **`42.79 FPS`** (+10.7%) |
| Frame time avg / P50 | `25.87 ms` / `25.77 ms` | **`23.37 ms`** / **`22.50 ms`** |
| Frame time min / P95 / P99 / max | `20.90` / `31.05` / `34.14` / `34.66 ms` | `18.71` / `30.89` / `43.39` / `46.44 ms`\* |
| `Present()` CPU blocking avg | `0.28 ms` | `0.27 ms` |
| Total VM CPU avg (peak) | `55–59%` (`71.4%`) | **`45.4–47.2%`** (`61.9%`) |
| Kernel privileged CPU avg (max) | `10.1%` (`19.1%`) | **`6.6%`** (`13.5%`) |
| Context switches/s avg (max) | `80,530` (`146,862`) | **`59,516`** (`63,382`) |
| Scheduler jitter spikes >2 ms (5 s) | `35` | **`5`** (−86%) |
| Spin-gap P95 / P99 | `1.20 ms` / `2.46 ms` | **`0.60 ms`** / **`1.61 ms`** |
| RTX 3090 SM utilization (`nvidia-smi`) | `52–59%` (avg `53%`) | **`56–64%`** |
| RTX 3090 power draw | `240–265 W` | **`282–299 W`** (of `370 W`) |
| Windows GPU 3D Engine (`G1R`) | `89.0%` | **`91.9%`** (max `93.9%`) |
| Windows commit charge | `90.05%` (`22.9 / 25.5 GiB`) | **`69.4%`** (`22.4 / 32.0 GiB`) |
| Memory Compression working set | `2.08 GiB` | **`13.8 MiB`** (−99.3%) |
| `G1R` working set | `4.73 GiB` | **`8.72 GiB`** |

*\*The post-change run was taken shortly after loading the save while `G1R` was still streaming assets at `43.8 MB/s` and with the camera aimed slightly differently, which accounts for the higher P99/max tail.*

## Remaining bottleneck

Multi-core saturation, cross-CCX straddling, governor mismatch, host desktop contention on CCX 1, and commit pressure are resolved. What remains is the **single-thread Zen 2 ceiling on UE5's RHI/Render `Present` thread** (`TID 1844` at **86.9%** of one logical core, ~`20.3 ms` per `23.4 ms` frame), while the other 12 TaskGraph workers sit at `20–28%` each and the RTX 3090 still has ~`36%` SM and ~`70–85 W` power headroom. Further gains on this CPU require reducing per-frame CPU draw/shadow submission work in-game (View Distance, Shadows/VSM, Foliage, or ClassicRendering presets) or moving to a higher-IPC / 3D V-Cache AM4 CPU.

## Host boost clocks and CPPC core ranking

Under the 16-thread game load, `k10temp` reported `Tctl` at **60.6°C** (`Tccd1` **58.5°C**) and ASUS EC reported VRM at **36.0°C**, yet all cores settled at **4,112–4,172 MHz** rather than the 3700X's 4.4 GHz spec (`cpuinfo_max_freq: 4,426 MHz`). Three factors explain that ceiling:

- **Stock 65 W TDP Precision Boost 2 limits**: 4.4 GHz is a 1–2 thread burst ceiling with idle cores parked in CC6 (`ACPI IOPORT 0x414`). With all cores active under a gaming VM, PB2 hits stock `88 W PPT / 60 A TDC / 90 A EDC` limits and settles near ~4.12–4.17 GHz regardless of cooling headroom.
- **Per-CCX silicon ranking (`/sys/devices/system/cpu/cpu*/acpi_cppc/highest_perf`)**: all four fastest cores live on **CCX 0** (`cpu0=196`, `cpu3=196`, `cpu1=191`, `cpu2=186`), while **CCX 1** holds the four slower cores (`cpu4=181`, `cpu7=176`, `cpu5=171`, `cpu6=166`, all relative to `nominal_perf=135`).
- **`acpi-cpufreq` driver**: even though the BIOS exposes full ACPI CPPC tables and the kernel builds `CONFIG_X86_AMD_PSTATE=y`, Zen 2 desktop defaults to `acpi-cpufreq` unless `amd_pstate=active` is passed on the kernel command line, so Linux does not use CPPC preferred-core scheduling.

