# Debugging RTX 3090 VFIO throttling, PCIe drops, and repaste

Replacing a passed-through GeForce RTX 2080 SUPER with a second-hand Palit GeForce RTX 3090 GameRock in a dual-GPU VFIO host produced a cascade of symptoms that initially looked like passthrough overhead, case airflow starvation, or a PSU transient issue:

- Unigine Superposition 1080p Extreme scored **3,354** instead of ~12,000+.
- Locking both GPU fans to 100% only raised the score to **5,953** at **90.0°C**.
- Real 3D games froze within seconds while Windows kept running, with the GPU physically dropping off the PCIe bus (`config` returning all `0xFF`, libvirt error `Unknown PCI header type '127'`) and pegging its fans to fail-safe 100%.

Capping board power to **220 W** (`nvidia-smi -pl 220`) with the side panel off isolated the real fault immediately: even at **70.3 W GPU chip draw** and 100% fan speed, the core hit **89.0°C** and **Hot Spot 103.5°C** while GDDR6X memory stayed at **60.0°C** and all three 8-pin rails held **12.1–12.2 V**. Opening the card revealed a baked, pumped-out bare crater in the 2021 factory thermal paste. Repasting the GA102 die raised Superposition 1080p Extreme **3.6×** to **12,107** at **77.0°C** max and eliminated the PCIe drops completely.

## Test environment

Property | Value
---|---
Date | 3–4 December 2026
Host platform | ASUS ROG Crosshair VIII Hero, AMD Ryzen 7 3700X, Corsair RM850 (`CP-9020196`, single 70.8 A / 849.6 W +12 V rail)
Host OS | Linux Mint 22.3, kernel `6.8.0-139-generic`, QEMU `8.2.2`, libvirt `10.0.0`
Host GPU | AMD Radeon RX 6900 XT (`1002:73bf`, `amdgpu`)
Guest GPU (VFIO) | Palit GeForce RTX 3090 GameRock 24 GB (`10de:2204` / subsystem `1569:f278`, GA102-300-A1, 370 W stock / 420 W max, 3 × 8-pin, PCIe 4.0 x8 behind `0000:00:03.2`, IOMMU group 30)
Guest OS | Windows 11 25H2 (build 26200), NVIDIA driver `621.47` (`32.0.16.2147`)

Related: [Windows 11 Gaming VM with GPU pass-thru](./Windows-11-Gaming-VM.md), [Looking Glass B7 with IVSHMEM](./Looking-Glass-B7.md).

Follow-up: [RTX 3090 VFIO airflow tests and CoolerControl fan curves](RTX-3090-passthrough-airflow-and-fan-curves.md).

## 1. Initial symptom: 3,354 in Superposition 1080p Extreme

After swapping the RTX 2080 SUPER for the Palit RTX 3090 GameRock and updating VFIO IDs (`10de:2204,10de:1aef`), the Windows 11 gaming guest booted cleanly over Looking Glass, but **Unigine Superposition 1080p Extreme** scored only **3,354** — roughly a quarter of a healthy bare-metal RTX 3090 (~11,900–12,700).

GPU telemetry showed the card hitting **92°C** during the run (against an **83°C** target, **93°C** max operating, **95°C** slowdown, and **98°C** shutdown limit reported by `nvidia-smi -q`). The bottleneck was thermal throttling rather than PCIe 4.0 x8 passthrough overhead.

## 2. Case geometry, aging case fans, and host RX 6900 XT idle floor

Physical inspection showed two compounding airflow constraints inside the dual-GPU chassis:

- The 6 cm tall, 3-slot Palit RTX 3090 GameRock sits ~1–1.5 cm above the PSU shroud, with its GDDR6X backplate ~5 mm below the host Radeon RX 6900 XT. Swapping the two slots is not viable because the taller 3090 would choke even harder against the upper card and CPU cooler.
- The chassis's 3-pin DC case fans on the internal fan hub moved very little air (replacement Arctic P14 3-pin fans were ordered; software overrides on `CHA_FAN2` do not persist across reboots).
- At desktop idle, the host RX 6900 XT's kernel curve stopped its fan completely, leaving both stacked cards sitting in still air.

![Dual-GPU layout showing the Radeon RX 6900 XT directly above the Palit RTX 3090 GameRock and its three 8-pin connectors](../images/rtx-3090-thermals/dual-gpu-layout.jpg)

To keep air moving between the two cards at idle, a small systemd service (`/etc/systemd/system/amdgpu-fan-floor.service`) originally ran `/usr/local/sbin/amdgpu-fan-floor` on the Linux host, holding the RX 6900 XT (`1002:73bf`) at a quiet idle PWM floor (`FLOOR_PWM=110`, ~1,200 RPM) while still ramping smoothly with edge, junction, and memory temperatures and restoring automatic control (`pwm1_enable=2`) on exit:

```ini
# /etc/amdgpu-fan-floor.conf
FLOOR_PWM=110
RAMP_START_MC=70000
RAMP_END_MC=90000
PWM_HOT=230
JUNCTION_FULL_MC=98000
MEM_HIGH_MC=90000
INTERVAL_SEC=2
```

## 3. Palit Fan Stop, NVAPI fan control, and the 100% fan A/B test

At ~44–52°C idle, the RTX 3090 reported **0% / 0 RPM** on both fan channels — Palit's hardware **Fan Stop** (`ClientFanArbiters`) keeping the fans parked until ~60°C. Because `nvidia-smi` cannot override GeForce fan duty, controlling the fans programmatically inside the guest requires the private/partner `nvapi64.dll` Client Fan Coolers / Arbiters calls used by Palit ThunderMaster 4.18.0.4.

This led to building [OpenThunderControl](https://github.com/nefarius/OpenThunderControl) (`otc`), a NativeAOT-ready .NET 10 CLI targeting those same NVAPI interfaces. To separate Palit's late VBIOS fan curve from heatsink performance, Superposition 1080p Extreme was re-run with both GameRock fan channels held at **Manual 100% (~2,900 RPM)**:

```powershell
.\otc.exe set 100 --hold
```

Result with fans locked at 100%:

- **Score:** **5,953** (up from 3,354, still half of a normal 3090)
- **FPS:** Min **26.65**, Avg **44.53**, Max **118.68**
- **Max GPU temp:** **90.0°C**
- `nvidia-smi -q` event counters showed active **SW Thermal Slowdown** and **SW Power Capping**.

![Superposition 1080p Extreme scoring 5953 at 90 C max even with both GPU fans held at 100 percent](../images/rtx-3090-thermals/superposition-before-repaste-100pct-fan.png)

Max FPS (**118.7**) matching a healthy 3090 at the start of the run before collapsing to 26–44 FPS confirmed the card and VFIO link could deliver normal throughput while cool, but could not shed heat under sustained load even at 2,900 RPM.

## 4. In-game freezes and the GPU dropping off PCIe (`header type 127`)

Launching a real 3D workload (*Gothic 1 Remake*) froze the image within a few seconds. Crucially, the exact same failure reproduced both with `otc` and after switching to Palit's official **ThunderMaster**, ruling out `otc`.

Inspecting the host and guest right after the freeze showed that **Windows itself did not crash** — the guest still replied to ping (`0.28 ms`) and game audio kept playing — while the **RTX 3090 physically fell off the PCIe bus**:

```text
vfio-pci 0000:0c:00.0: vfio_bar_restore: reset recovery - restoring BARs
vfio-pci 0000:0c:00.0: timed out waiting for pending transaction; performing function level reset anyway
```

Host PCI state while wedged:

- Both `0000:0c:00.0` (VGA) and `0000:0c:00.1` (audio) returned all `0xFF` in `/sys/bus/pci/devices/0000:0c:00.*/config` (`vendor=0xffff`, header type `0x7f` / `127`), `current_link_speed=Unknown`, and `current_link_width=63`.
- Parent root port `0000:00:03.2` logged `<MAbort+` with **zero** AER errors observed. That alone does not rule out PCIe link noise, because errors may not be reported or captured.
- The card's fan MCU defaulted to fail-safe **100% PWM**.
- Starting the VM again failed immediately in libvirt:

```text
libvirt.libvirtError: internal error: Unknown PCI header type '127' for device '0000:0c:00.0'
```

- `virsh shutdown` was ignored while `nvlddmkm` was stuck on `0xFFFF` reads, requiring `virsh destroy`.
- Software bus recovery (unbinding `vfio-pci`, removing `0c:00.0`/`0c:00.1`, waking root port `00:03.2` from `D3hot` to `D0`, toggling Secondary Bus Reset bit 6 in `BRIDGE_CONTROL`, and writing `/sys/bus/pci/rescan`) did **not** revive the card.

!!! note "Recovery requires a full host power-off"
    Once GA102 drops off the bus into `0xFF` / `D3cold` (`Unable to change power state from D3cold to D0, device inaccessible`), only a **full host power-off (~10 seconds)** reliably power-cycles the GPU and its fan MCU so `0c:00.0` and `0c:00.1` re-enumerate cleanly at PCIe 4.0 x8.

## 5. Isolating power delivery vs. thermal interface (`nvidia-smi -pl 220`)

A 3090 dropping off PCIe seconds into a 3D load usually points to either **12 V power-delivery droop** (370 W sustained + 450–600 W transients) or **hardware thermal shutdown**.

1. **Power wiring check:** The Corsair **RM850** (`CP-9020196`) is a single-rail 70.8 A / 849.6 W unit. All three 8-pin plugs on the GameRock were properly seated and latched (two Corsair Type 4 PCIe cables, one pigtailed to the middle + left sockets and one dedicated to the right socket; RX 6900 XT idle at ~37 W).
2. **Controlled 220 W test with side panel off:** After a full power cycle, GPU-Z Sensors (**Log to file** enabled) was opened alongside *Gothic 1 Remake*, with board power capped to 220 W in an elevated PowerShell prompt:

```powershell
nvidia-smi -pl 220
```

At **220 W** the card survived long enough to capture the smoking gun in GPU-Z:

Metric | Reading at 220 W cap | Interpretation
---|---|---
GPU Chip Power | **70.3 W** (206.6 W board / 55.8% TDP) | Barely a third of normal core power
GPU Temp / Hot Spot | **89.0°C / 103.5°C** | At the cliff of thermal shutdown at 70 W
GPU Clock / Voltage | **990 MHz @ 0.712 V** (`PerfCap: Thrm`) | Heavy thermal throttling
Fans (side panel OFF) | **100%** (3,533 / 2,892 RPM) | Cooler running full blast in open air
Memory Temp | **60.0°C** | Heatsink itself stayed cool — heat was not leaving the GPU die
8-Pin #1 / #2 / #3 | **12.2 V / 12.1 V / 12.1 V** | Power delivery rock solid, zero droop

![GPU-Z sensors at 220 W power cap showing 89 C core, 103.5 C Hot Spot, 60 C memory, 990 MHz clock, and 12.1 to 12.2 V across all three 8-pin rails](../images/rtx-3090-thermals/gpuz-220w-hotspot-103c.jpg)

The 220 W capture supports a die-to-coldplate thermal-interface failure. Steady 12.1–12.2 V at the cap does not exclude a transient PSU or cable fault at the stock 370 W load. At full 370 W stock power, the die spiked straight past the **98°C core / ~110°C Hot Spot** hardware thermal trip within seconds and dropped off PCIe.

## 6. Teardown and repaste

Disassembling the second-hand Palit RTX 3090 GameRock (die date code `2130A1`, week 30 of 2021) confirmed the diagnosis on sight: the factory thermal paste had baked dry and pumped out, leaving a large bare crater across the center of the GA102 die and nickel-plated coldplate.

![Palit RTX 3090 GameRock coldplate showing a large dried, pumped-out bare patch in the center of the GPU die imprint](../images/rtx-3090-thermals/coldplate-dried-paste.jpg)

!!! warning "Do not blindly replace stock Palit RTX 3090 GameRock thermal pads"
    Palit uses non-standard thermal pad thicknesses on the 3090 GameRock (including **0.75 mm** and **2.25 mm**). Replacing intact stock pads with standard 1.0 mm / 2.5 mm aftermarket pads can hold the coldplate fractionally off the bare GA102 die and cause 105°C+ Hot Spots. Because GDDR6X memory ran at a healthy 60°C, the original pads were left in place, with minor torn edges smoothed flat so nothing doubled up.

Repaste procedure:

1. Cleaned the GA102 silicon die and coldplate thoroughly with isopropyl alcohol.
2. Verified no torn VRAM pad bits overlapped or curled along the coldplate cutout.
3. Spread a thin, even, 100%-coverage layer of non-conductive paste (Arctic MX-4 on hand; for long-term bare-die pump-out resistance, a phase-change pad such as Honeywell PTM7950 or a thick paste like MX-6 / NT-H2 is preferable) across the entire bare die.
4. Reconnected the fan and RGB headers and tightened the four spring-loaded core screws evenly in an X pattern.

## 7. Verification and before/after results

After reinstalling the card, the host enumerated `0000:0c:00.0` and `0000:0c:00.1` cleanly at **PCIe 4.0 x8** on `vfio-pci`.

Fan header check inside the Windows guest:

```powershell
.\otc.exe set 50 --duration 5
```

Both channels spun cleanly (**1,617 / 1,606 RPM**), and idle dropped to **31.7°C** core / **41.6°C** Hot Spot / **40.0°C** Memory at 0% fan.

Under full stock **370 W** load, GPU-Z showed a textbook healthy cooler:

- **GPU Temp:** **62.2°C**
- **Hot Spot:** **74.6°C** (**12.4°C** core-to-hotspot delta)
- **Memory Temp:** **72.0°C** (healthy GDDR6X load temperature)
- **Fans:** **61%** (~2,030 RPM)
- **PerfCap Reason:** solid green **Pwr** (normal 370 W boost, zero thermal throttling)
- **8-Pin voltages:** **12.1–12.2 V**

![GPU-Z sensors after repaste showing 62.2 C core, 74.6 C Hot Spot, 72.0 C memory, 61 percent fan speed, and green Pwr PerfCap](../images/rtx-3090-thermals/gpuz-after-repaste.png)

Re-running **Unigine Superposition 1080p Extreme** at stock **370 W** (side panel off) produced **12,107** — squarely in the bare-metal stock RTX 3090 range (~11,900–12,700):

![Superposition 1080p Extreme scoring 12107 at 77 C max after repasting the RTX 3090](../images/rtx-3090-thermals/superposition-after-repaste.png)

Run | Score | Avg / Min FPS | Max GPU °C | Limiting factor
---|---|---|---|---
Initial run (baked paste, stock Auto) | **3,354** | ~25 FPS | 92.0°C | Die thermal interface + late VBIOS curve
100% fan hold via `otc` (baked paste) | **5,953** | 44.5 / 26.7 | 90.0°C | Dried/pumped-out die paste
**After repaste (stock 370 W)** | **12,107** | **90.6 / 70.7** | **77.0°C** | Normal 370 W power limit (`Pwr`)

*Gothic 1 Remake* ran stably at full 370 W (~55 FPS vanilla, ~66 FPS with classic rendering mod) with zero freezes or PCIe drops.

## Diagnostic takeaways

- **Don't blame VFIO or PCIe x8 before checking thermals and clocks.** A card hitting normal Max FPS at the start of a benchmark and collapsing on Min/Avg while near 90°C is thermal-throttling, not bandwidth-starved.
- **`nvidia-smi -pl <low-watts>` + GPU-Z "Log to file" supports a thermal-interface diagnosis when Hot Spot is high, Memory is cool, and the 12 V rails stay at 12.1–12.2 V under the cap.** Steady voltage at 220 W does not rule out a transient PSU or cable fault at the stock 370 W load.
- **A GPU that drops to `0xFFFF` / `header type 127` with zero AER errors while the guest stays pingable** is almost always a GPU hardware reset/thermal trip or rail brownout, and on GA102 typically requires a full host power-off rather than a PCIe Secondary Bus Reset.
- **Always inspect paste imprint before swapping thermal pads** on a used card — especially Palit GameRock models with non-standard pad thicknesses.
