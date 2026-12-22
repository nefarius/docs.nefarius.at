# RTX 3090 VFIO airflow tests and CoolerControl fan curves

After [repasting the passed-through RTX 3090](RTX-3090-passthrough-thermals-and-repaste.md), I tested how much the case panels, intake filter, and Linux host fans affected its temperatures in a dual-GPU system. The biggest cooling difference came from removing the GPU-side panel. With the case fully closed, driving the case fans or the Radeon fans harder produced little sustained improvement. Removing the intake filter looked helpful in a cold-start run, but the result disappeared when I repeated it at a matched starting temperature.

## Test setup

| Item | Configuration |
| --- | --- |
| Host | Linux Mint 22.3, CoolerControl 5.1.2, Radeon RX 6900 XT above the RTX 3090 |
| Guest | Windows 11 under KVM/QEMU with a passed-through Palit GeForce RTX 3090 GameRock |
| Case fans | Three fans on the host's `nct6798` Fan2 channel, referred to here as Chassis Fan 2 |
| Workload | UNIGINE Superposition 1.1, **1080p Extreme**, DirectX, fullscreen |
| GPU load | Roughly **368 W** of RTX package power during the final minute across these runs |
| Telemetry | LibreHardwareMonitor in the guest and Linux hwmon on the host, sampled about once per second |

The first runs were started manually. For the later runs, Vestigo clicked **Run** in the existing Superposition launcher after host-side logging was active, then captured the result window. The same 1080p Extreme preset was used throughout. UNIGINE's standalone command-line automation requires a Pro license. [Superposition manual](https://benchmark.unigine.com/docs/superposition/Superposition_Benchmark_User_Manual.pdf#page=21)

The scores and core peaks below come from Superposition. Memory junction is the mean of LibreHardwareMonitor readings in the final 60 seconds of the loaded portion of each run, using samples at **90% GPU load or higher** and **over 250 W** package power. The case and RX readings were sampled alongside the RTX so actual fan response could be checked. On auto, Chassis Fan 2 followed the motherboard temperature input configured in the BIOS.

## Benchmark results

**Default** means both side panels installed, the front door closed, and the intake filter installed. The panel-off runs had the front door open and the filter removed. **Normal RX** means roughly 42% duty, supplied by the old fan-floor service early in testing and by CoolerControl in the later controlled runs. Chassis Fan 2 stayed on firmware auto unless marked 100%.

| Run | Case | Chassis Fan 2 | RX fans | Score | RTX core peak | RTX memory junction, final minute |
| ---: | --- | --- | --- | ---: | ---: | ---: |
| 1 | Default | Auto | Normal | 11,882 | 82°C | 84.2°C |
| 2 | Default | 100% | Normal | 11,900 | 82°C | 84.3°C |
| 3 | Front open, filter out, sides on | Auto | Normal | 11,880 | 82°C | 84.6°C |
| 4 | GPU-side panel off | Auto | Normal | 11,928 | 79°C | 82.4°C |
| 5 | GPU-side panel off | Auto | 70% | 11,983 | 77°C | 77.3°C |
| 6 | Both side panels off | Auto | 70% | 11,764 | 75°C | 74.4°C |
| 7 | Both side panels off | Auto | Normal | 12,023 | 76°C | 77.8°C |
| 8 | Both side panels off | Auto | 70% | 12,077 | 75°C | 76.1°C |
| 9 | Both side panels off, pair 1 | Auto | 42% | 12,040 | 77°C | 78.6°C |
| 10 | Both side panels off, pair 1 | Auto | 70% | 12,012 | 77°C | 77.7°C |
| 11 | Both side panels off, pair 2 | Auto | 42% | 11,989 | 78°C | 80.3°C |
| 12 | Both side panels off, pair 2 | Auto | 70% | 11,997 | 77°C | 78.6°C |
| 13 | Both side panels off, pair 3 | Auto | 42% | 12,022 | 78°C | 81.4°C |
| 14 | Both side panels off, pair 3 | Auto | 70% | 11,996 | 77°C | 78.8°C |
| 15 | Both side panels off, exploratory | Auto | 100% | 12,056 | 76°C | 75.6°C |
| 16 | Front open, filter out, sides on, 37°C start | 100% | 42% | 11,916 | 81°C | 79.7°C |
| 17 | Default, reference | Auto | 42% | 11,903 | 81°C | 83.2°C |
| 18 | Default | 100% | 42% | 11,852 | 82°C | 83.7°C |
| 19 | Default | 100% | 100% | 11,918 | 82°C | 81.9°C |
| 20 | Default | Auto | 70% | 11,878 | 82°C | 83.0°C |
| 21 | Front open, filter in, sides on, 45°C start | 100% | 42% | 11,928 | 82°C | 83.4°C |
| 22 | Front open, filter out, sides on, 44°C start | 100% | 42% | 11,917 | 82°C | 83.5°C |

### What changed under load

- **Default case, higher host fan speeds (runs 17–20).** Chassis Fan 2 rose from about **835 to 1,400 RPM** at 100%, while sustained RTX core temperature went from **80.6°C to 81.2°C**. Raising only the RX to 70% left all three sustained RTX temperatures within **0.4°C** of the reference. Running both host fans at 100% lowered sustained memory junction by **1.3°C** while the core was **0.6°C** warmer. These one-pass comparisons provide little reason to use the louder settings with the case closed.
- **Intake filter, matched start (runs 21–22).** With the door open and both side panels on, removing the filter changed sustained core, hot spot, and memory junction temperatures by **−0.2°C, −0.1°C, and +0.1°C**, respectively. The scores differed by **11 points**. The earlier **79.7°C** sustained memory reading without the filter came from a run that started **8°C cooler** than the filter-in run. The matched repeat is the better comparison.
- **GPU-side panel (runs 3–4).** With the front already open and filter removed, taking the GPU-side panel off lowered peak core **82°C → 79°C**, peak hot spot **94.3°C → 92.0°C**, and peak memory junction **86°C → 84°C**. The RTX's own fans ran roughly **290 RPM slower** in the final minute at the same package power.
- **Higher RX fan speed with both panels off (runs 9–14).** Three alternating 42% and 70% passes averaged **12,017** and **12,002**. The paired score changes at 70% were **−28, +8, and −26 points**. Memory junction averaged about **1.8°C cooler** in the final minute at 70%. The 100% exploratory pass scored **12,056**, with **75.6°C** sustained memory junction. One 100% pass is insufficient to estimate a repeatable score gain.

The alternating passes started with the RTX core within **1°C within each pair**, at 40–42°C across the series. Memory junction starting temperatures still varied. Other entries are mostly single runs, and case and starting temperatures varied across the session. The comparison supports the cooling observations on this particular case layout. Small score changes are too variable to attribute to fan speed or thermal throttling alone.

## Bringing Windows GPU telemetry into CoolerControl

LibreHardwareMonitor exposes a JSON sensor tree at `http://<windows-guest>:8085/data.json`. A small host-side bridge, published as [CoolerControl-LHM](https://github.com/nefarius/CoolerControl-LHM), reads the selected RTX node and exposes a dedicated device through CoolerControl's device-service API over a local Unix socket. It reports both fan channels separately, with RPM and duty, plus core, hot spot, memory junction, package power, and core and memory clocks. LibreHardwareMonitor reported both fans at **0 RPM and 0%** at idle. Under load both tachometer readings were present, which confirmed that the idle zeroes were valid fan-stop readings.

The bridge polls once per sample, omits unavailable readings, and retries with backoff after network or VM interruptions. CoolerControl handles stale readings on its side. CoolerControl's Custom Devices plugin can report temperatures and fan readings, while the device-service API also carries watts and MHz in native units. The integration only reads guest telemetry. The RTX fans remain under the guest GPU's own control. [CoolerControl device-service API](https://docs.coolercontrol.org/development/grpc) · [Custom Devices plugin](https://gitlab.com/coolercontrol/cc-plugin-custom-device)

## CoolerControl configuration used after testing

The closed case with the filter installed is the practical daily setup. The benchmark results support leaving the case fans and RX near their normal speeds. To experiment with extra airflow when the RTX warms up, I installed two modest Graph Profiles, initially using **NVIDIA GeForce RTX 3090 (Windows VM) → GPU Core** as the source. These control the Linux host's RX fan channel and the three case fans on Chassis Fan 2.

| RTX core | RX 6900 XT Fan1 duty | Chassis Fan 2 duty |
| ---: | ---: | ---: |
| 0–57°C | 42% | 50% |
| 65°C | 55% | 60% |
| 85°C | 65% | 70% |
| 100°C | 100% | 100% |

CoolerControl interpolates between the curve points. Both curves share a Standard Function named **RTX airflow hysteresis** with a **3°C threshold**, **20 s delay**, **Only Downward** enabled, and a **2 percentage point** minimum change. Threshold Hopping is off. During a short warm-up, both fan channels ramped at load, held speed on cooldown, and returned to their 42% and 50% idle duties. This checked the control loop. The benchmark table records the earlier fixed-duty and firmware-auto runs. [CoolerControl profiles](https://docs.coolercontrol.org/cooling/profiles) · [CoolerControl hysteresis functions](https://docs.coolercontrol.org/cooling/functions)

The old `amdgpu-fan-floor.service` wrote RX PWM every two seconds and overrode CoolerControl's requests. It was disabled at boot after assigning the RX profile, and the unit file was annotated with `# Replaced by CoolerControl RTX airflow profiles.`. While guest telemetry is available, both profiles follow the RTX core temperature. For host workloads that heat the RX independently, a separate local RX temperature curve can be combined with the RTX curve using a Maximum Mix Profile. [CoolerControl Mix Profiles](https://docs.coolercontrol.org/cooling/mix-profiles)

## Fan behavior during VM shutdown and startup

With the original **GPU Core** input, shutting down the VM made the input stale and sent both host fan channels to full speed. Both profiles now use the bridge's **Airflow Temperature (VM-aware)** sensor. The curves and hysteresis above stay the same.

While libvirt confirms that the VM is shut off, the sensor reports the highest of four live host readings after offsets. These are CPU `Tctl` − 10°C, RX edge, RX junction − 10°C, and RX memory − 5°C. A live shutdown check showed the RX fans at **42% (1,236 RPM)** and Chassis Fan 2 at **50% (802 RPM)**. Keep using the raw **GPU Core** sensor for charts of the RTX itself.

The first version of the VM-aware sensor still briefly sent both fans to full speed during Windows startup while LibreHardwareMonitor's endpoint was unavailable. Bridge version 0.3.0 adds a **60 s startup grace period** after the bridge observes libvirt change from `shut off` to `running`. During this window, the curves use the same live host readings until the first valid RTX core sample, then switch to the RTX. Configure the window with `vm_fallback.startup_grace_seconds` in the bridge's `config.toml`. A value of 0 disables it.

If the core reading drops out after that first sample, or if it is still missing at the end of the grace period, CoolerControl applies its normal full-speed fail-safe. A failed or unknown libvirt state cancels startup grace, and restarting the bridge while the VM is running grants no new window. The startup and dropout paths were checked with automated tests.

## Caching DNS lookups in the LibreHardwareMonitor bridge

When the bridge polled `http://<windows-guest>.lan:8085/data.json` every **2 seconds** by spawning a fresh `curl` process per sample, each poll issued one `A` and one `AAAA` query. Because local `.lan` records served through Pi-hole and OpenWrt carry **TTL = 0**, `systemd-resolved` could not cache them and forwarded every lookup over the network — totaling **85,432 queries in 24 hours** (`42,614` `A` and `42,614` `AAAA`) for the gaming VM hostname alone.

To stop the DNS churn without hardcoding an IP address, [CoolerControl-LHM](https://github.com/nefarius/CoolerControl-LHM) 0.5.0 caches `socket.getaddrinfo()` results in memory for **300 seconds** (5 minutes) and passes the resolved IPv4 and bracketed IPv6 addresses to `curl` via `--resolve <host>:<port>:<addrs>`. This keeps `curl`'s existing flags, TLS SNI, timeout, and response size limits intact while cutting steady-state DNS traffic for the guest hostname from roughly **85,400 queries/day** to **~576 queries/day** (a **99.3%** reduction).

- **IP-literal URLs** bypass the resolver cache completely.
- **Immediate invalidation on error or shutdown:** any `curl` failure/timeout or a non-`running` libvirt state clears the cached addresses so a new DHCP lease after a guest reboot or address change is resolved on the next poll.
- **Verification:** automated unit tests cover cache reuse, TTL expiry, error invalidation, IPv6 formatting, and IP-literal bypass, and `lhm-device --check` confirmed live guest telemetry over `--resolve`.
