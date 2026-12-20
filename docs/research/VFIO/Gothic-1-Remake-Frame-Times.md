# Why Gothic 1 Remake ran at 45 FPS

In my [Looking Glass tests at 60 and 120 Hz](Looking-Glass-KVMFR-virtiofs.md#gothic-1-remake-at-60-and-120-hz), the same courtyard stayed near 45 FPS across both refresh rates and both shared memory configurations. The RTX 3090 was only about 60% busy. Gothic used about half of the guest's 16 logical CPUs. Where was the rest of the frame going?

The clearest clue came from one thread. At the original settings, Gothic's rendering hardware interface thread (`RHIThread`) used **20.45 ms of CPU time per frame**. At 60 FPS the entire frame budget is **16.67 ms**. Spare capacity on other cores can't help a thread that has to finish its work before the next frame can proceed.

## The two settings I changed

I started with **Gothic (Sehr hoch)** and set **Shading-Qualität** and **Sichtweitenqualität** (view distance) to **Niedrig**. I left shadows (`Schattenqualität`), textures and the other quality settings at the original preset.

I reloaded the same quicksave before each of the two final runs, first with those changes and then with the original preset restored. Both used the normal 60 FPS cap.

| Measurement over 45 seconds | Original | Low shading and view distance |
|---|---:|---:|
| Mean FPS | 44.60 | **59.16** |
| Median frame interval | 21.87 ms | 16.41 ms |
| 99th percentile frame interval | 32.38 ms | 26.35 ms |
| Frames longer than 33⅓ ms | 17 of 2,007 | 4 of 2,662 |
| RHI thread CPU time per frame | 20.45 ms | 14.18 ms |
| Game thread CPU time per frame | 18.50 ms | 12.53 ms |
| GPU active time per frame | 13.61 ms | 12.30 ms |
| Mean GPU utilization | 59.71% | 69.51% |
| Mean GPU power | 276 W | 306 W |

That gave me **32.6% more frames per second**. The trade-offs were reduced shading detail, shorter draw distance and about 30 W more GPU power as the card processed more frames. The 99th percentile still exceeded 16.67 ms, so I wouldn't call this a locked 60 FPS.

## Where the CPU time went

I divided the CPU time each thread accumulated by the number of frames presented over approximately the same period. For example, the RHI thread used 91.22% of one logical CPU in the restored run. Dividing 912.2 ms of CPU time per second by 44.60 FPS gives 20.45 ms per frame. The game thread also exceeded the budget. The threads and GPU work concurrently, so adding their times would double-count overlapping work.

I also took a separate Windows ETW trace with the original graphics settings and a 90 FPS cap. Over 11.6 seconds the guest scheduler showed the RHI thread running 91.6% of the time, ready to run for 2.8% and waiting for 5.6%. Of 10,506 CPU samples on that thread, 5,514 landed in Gothic's executable, 3,686 in NVIDIA's user-mode driver (`nvwgf2umx.dll`) and 604 in `D3D12Core.dll`. The remaining samples were elsewhere.

This points to CPU work preparing and submitting graphics commands. The trace doesn't identify a specific engine function or establish a driver fault. Guest scheduling also misses time when Linux deschedules a virtual CPU.

### Would a higher cap or different CPU placement help?

Raising the cap from 60 to 90 FPS moved the initial result from 45.33 to 46.13 FPS. Linux scheduler counters showed that some virtual CPUs shared with host applications spent substantial time waiting to run. I temporarily pinned the RHI thread to vCPU 2 and the game thread to vCPU 4, on separate physical cores with little host contention.

The three runs at the higher cap averaged **46.13 FPS before pinning, 46.48 while pinned and 46.51 after restoring normal scheduling**. The pinned run had a better 99th percentile (26.12 ms versus 29.74 and 31.01 ms), but one pass was too little evidence to recommend a permanent affinity change.

## How I narrowed down the preset

I kept the 90 FPS ceiling while comparing individual settings so that faster runs could exceed 60 FPS.

| Settings lowered from Gothic | Mean FPS | RHI CPU ms/frame | GPU active ms/frame |
|---|---:|---:|---:|
| None, after restoring scheduling | 46.51 | 19.51 | 13.57 |
| Shadows only | 45.89 | 19.52 | 12.82 |
| View distance only | 50.51 | 17.87 | 13.73 |
| Shading only | 57.20 | 15.01 | 12.79 |
| Shading and view distance | 60.17 | 14.42 | 12.50 |
| Full Low preset | 61.95 | 13.86 | 10.13 |

Shadows and shading saved almost the same amount of GPU time. Only shading substantially reduced CPU time on the RHI thread. If I wanted to keep distant objects visible, I'd lower shading first. The full Low preset also changed the saved resolution quality field, so it was a broader comparison.

## Measurements and limits

I launched vanilla Gothic 1 Remake (CL 176207) with an empty mods directory on my [Windows 11 gaming VM](Windows-11-Gaming-VM.md). The Ryzen 7 3700X exposed eight cores and 16 threads to Windows. I used the RTX 3090 at 1920×1080, 120 Hz, borderless, with VSync, upscaling and frame generation off. Looking Glass stayed windowed with KVMFR for this investigation.

The character stood still in the courtyard from a day 13, 17:42 quicksave. NPCs, lighting and the idle camera continued to move during the shorter tests. A guard crossed the camera around the post-processing test. I used these runs to pick settings for the final comparison. I haven't measured traversal, combat or input latency here.

- [All 15 runs with settings and thread measurements (CSV)](../assets/looking-glass/gothic-game-runs.csv)
- [One-second intervals from the two final runs (CSV)](../assets/looking-glass/gothic-game-seconds.csv)

I used PresentMon 2.6.0 in the guest, Windows thread CPU time deltas and NVIDIA telemetry sampled about once per second. I excluded the first two seconds and the last second of each capture. FPS is 1,000 divided by the mean `msBetweenPresents` in milliseconds. I calculated percentiles from individual intervals across each run. The one-second CSV groups presents by timestamp and uses `over33ms` for intervals exceeding 1,000/30 ms. The two final runs are `combo60` and `restored`.
