# Looking Glass with KVMFR and virtiofs on the same Windows VM

I wanted to use DMA for [Looking Glass B7](Looking-Glass-B7.md) without losing the shared drive in my [Windows 11 gaming VM](Windows-11-Gaming-VM.md). An earlier attempt to use `/dev/kvmfr0` had broken the virtiofs share on `Z:`. The fix turned out to be on the Linux side, in the library that the file server uses to map guest memory.

With **virtiofsd 1.15.0** serving the same directory, I could switch Looking Glass to KVMFR and keep the drive. The Linux client went from **18.49% to 8.78% of one logical CPU** at roughly the same guest update rate. That's a 52.5% reduction in client CPU time for the synthetic animation. In [Gothic 1 Remake](#gothic-1-remake-at-60-and-120-hz), the client used about 46% less CPU with KVMFR.

## Why the drive disappeared

The clue was in the `virtiofsd` log. On this host libvirt keeps it under `/var/log/libvirt/qemu/` with a name ending in `-fs0-virtiofsd.log`.

```text
MmapRegion(SeekEnd(Os { code: 29, kind: NotSeekable, message: "Illegal seek" }))
```

QEMU may also log `vhost_set_mem_table failed`. That message alone doesn't identify the cause. Check what the daemon reported at the same time.

[virtiofs uses a vhost-user connection](https://libvirt.org/kbase/virtiofs.html) to access shared guest memory. When QEMU sent its memory table, the old Rust `vm-memory` library tried to check a mapping's bounds by seeking to the end of the backing file. That worked for regular memory files. The KVMFR character device rejected the seek, so the daemon exited. [QEMU issue 1877](https://gitlab.com/qemu-project/qemu/-/issues/1877) describes the same failure. [Upstream removed that check](https://github.com/rust-vmm/vm-memory/pull/320) and left validation to `mmap`.

I tested this separately with an empty export and a private Unix socket. I sent each daemon a vhost-user `SET_MEM_TABLE` request with one 32 MiB region, then checked whether it still answered `GET_FEATURES`. No Windows driver, game or real shared files were involved.

| Linux daemon | Bundled vm-memory | memfd | /dev/kvmfr0 |
|---|---|---|---|
| Ubuntu 1.10.0-1ubuntu0.1 | 0.14.0 | Passed | Exited with `Illegal seek` |
| Upstream 1.15.0 | 0.18.0 | Passed | Passed |

That isolated the mapping failure. I still needed a live guest to test file access and GPU DMA.

## Build a separate daemon

The test host ran Linux Mint 22.3, kernel 6.8.0-139-generic, QEMU 8.2.2, libvirt 10.0.0 and KVMFR 0.0.9. I left `/usr/libexec/virtiofsd` and the system-wide vhost-user descriptor alone. My development VM can still use the distribution package and ordinary IVSHMEM.

With Git, a Rust toolchain and the [virtiofsd build dependencies](https://gitlab.com/virtio-fs/virtiofsd/-/tree/v1.15.0) installed, build the release with its locked dependencies. On Mint the development packages are `libcap-ng-dev` and `libseccomp-dev`.

```bash
git clone --branch v1.15.0 --depth 1 https://gitlab.com/virtio-fs/virtiofsd.git
cd virtiofsd
git rev-parse HEAD  # 697f63cebc85d7fa06995599116e0e15b4591d7c
cargo build --locked --release
cargo test --locked --release
sudo install -D -o root -g root -m 0755 target/release/virtiofsd /usr/local/libexec/virtiofsd-1.15.0
/usr/local/libexec/virtiofsd-1.15.0 --version
```

My build passed 85 unit tests and four documentation tests. The default features include seccomp.

On this Mint host the existing AppArmor profile is named `virtiofsd`. I added this one executable transition to `/etc/apparmor.d/local/usr.sbin.libvirtd` and reloaded the parent profile with `sudo apparmor_parser -r -T /etc/apparmor.d/usr.sbin.libvirtd`.

```text
/usr/local/libexec/virtiofsd-1.15.0 Px -> virtiofsd,
```

!!! warning "Check host policy before switching"
    Profile names and daemon paths vary. Check the [KVMFR permissions and cgroup instructions](https://looking-glass.io/docs/B7/ivshmem_kvmfr/) on your distribution. On my host the QEMU user belonged to `kvm`, the device was group-writable, and both the QEMU AppArmor rules and `cgroup_device_acl` already included `/dev/kvmfr0`. That ACL affects other VMs too. Preserve its other entries.

## Change one thing per boot

Close the client and shut down Windows fully before each domain change. A Windows restart leaves the QEMU process in place. Save the original inactive XML somewhere private and record a baseline with the original configuration first.

```bash
umask 077
vm=win11-gs-gaming-vm
virsh -c qemu:///system dumpxml --inactive "$vm" > baseline.xml
cp baseline.xml daemon.xml
```

### First boot with the new file server

In `daemon.xml`, add the `binary` element to the existing virtiofs device. Keep your source, mount tag and PCI address. The relevant part of my device looked like this.

```xml
<filesystem type="mount" accessmode="passthrough">
  <driver type="virtiofs" queue="1024"/>
  <binary path="/usr/local/libexec/virtiofsd-1.15.0"/>
  <source dir="/home/nefarius/VM-Shared"/>
  <target dir="vm-shared"/>
</filesystem>
```

I kept the 24 GiB of shared guest RAM backed by 2 MiB hugepages and the existing 128 MiB `<shmem name="looking-glass">` device. The guest needed no software changes.

```bash
virsh -c qemu:///system define --validate daemon.xml
virsh -c qemu:///system start "$vm"
virsh -c qemu:///system dumpxml "$vm" | grep 'binary path'
```

Check that the live XML points to the versioned daemon. Open Looking Glass using `/dev/shm/looking-glass` and test the share before continuing. I wrote a fresh 4 MiB file on `Z:`, compared SHA-256 on both systems, appended a marker from Linux, read it back in Windows and deleted the test file. I repeated this on every configuration and once more after the final benchmark.

### Second boot with DMA

With the guest shut off again, copy `daemon.xml` to `kvmfr.xml`. Remove only the Looking Glass `<shmem>` device. Add `xmlns:qemu="http://libvirt.org/schemas/domain/qemu/1.0"` to the opening `<domain>` tag and put the following inside the domain, outside `<devices>`.

```xml
<qemu:commandline>
  <qemu:arg value="-object"/>
  <qemu:arg value='{"qom-type":"memory-backend-file","id":"lgmem","mem-path":"/dev/kvmfr0","size":33554432,"share":true}'/>
  <qemu:arg value="-device"/>
  <qemu:arg value='{"driver":"ivshmem-plain","id":"shmem0","memdev":"lgmem","bus":"pci.16","addr":"0x1"}'/>
</qemu:commandline>
```

!!! warning "The bus, slot and size are specific to this guest"
    I used `virsh -c qemu:///system domxml-to-native qemu-argv daemon.xml` to find the original IVSHMEM bus and slot. Check yours before reusing them. Verify that `/dev/kvmfr0` is a character device before starting QEMU. The byte count must match the loaded module's allocation. My 32 MiB device fits 1920×1080 BGRA SDR. The Linux monitor's 2560×1440 output comes from client-side scaling. [Recalculate the allocation](Looking-Glass-B7.md) before increasing the guest resolution or enabling HDR.

```bash
test -c /dev/kvmfr0 &&
  virsh -c qemu:///system define --validate kvmfr.xml &&
  virsh -c qemu:///system start "$vm"
```

I kept the normal desktop launcher for the development VM. My separate gaming launcher runs this command.

```bash
looking-glass-client app:shmFile=/dev/kvmfr0 win:fullScreen=yes
```

Look for **both** the device and the DMA message in the client log. The running client also held two DMA buffer descriptors under `/proc/<pid>/fd`.

```text
KVMFR Device     : /dev/kvmfr0
Using DMA buffer support
Format: FRAME_TYPE_BGRA 1920x1080 (1920x1080) stride:1920 pitch:7680 rotation:0 hdr:0 pq:0
```

## Measure the client CPU cost

The Windows 11 guest used a GeForce RTX 3090, a 120 Hz dummy plug mode and the Looking Glass B7 D12 capture backend. The B7+ Linux client used an RX 6900 XT under X11, fullscreen at 2560×1440 and about 144 Hz. All runs used the same FSR 1 preset at 65% sharpness. I enabled `input:rawMouse=yes` for captured input. The benchmark needed no mouse movement.

I ran a [fixed-seed WPF animation](../assets/looking-glass/motion.ps1) in the guest so I could compare the same moving scene across boots. Run it in an interactive Windows PowerShell STA session. It exits after 228 seconds or when you press Escape. Start sampling within a few seconds and leave the animation unobstructed.

For a quick repeat on a Linux host with one client and one QEMU guest, run the following in a second terminal with `sysstat` installed. Each invocation prints a one-minute average. Keep the same scene visible for all three runs.

```bash
for run in 1 2 3; do
  pidstat -u -p "$(pgrep -d, -x 'looking-glass-c|qemu-system-x86')" 1 60
done
```

For the recorded runs I sampled the Linux client's and QEMU's user plus system CPU time from `/proc/<pid>/stat` once a second. I divided the change in CPU seconds by elapsed wall time and multiplied by 100. **100% means one logical CPU**. The table shows three 60-second means per configuration and their median. I discarded an interrupted batch and reran all three samples.

| Daemon | IVSHMEM backing | Client CPU by run (%) | Median client | Median QEMU |
|---|---|---|---:|---:|
| 1.10.0 | File, 128 MiB | 18.61, 19.01, 19.04 | 19.01% | 106.14% |
| 1.15.0 | File, 128 MiB | 18.49, 18.44, 18.63 | 18.49% | 112.27% |
| 1.15.0 | KVMFR, 32 MiB | 9.05, 8.43, 8.78 | 8.78% | 111.84% |

[Download all 540 one-second CPU samples (CSV)](../assets/looking-glass/cpu-samples.csv)

Compare the last two rows to hold the daemon version constant. The client saved about 9.71 percentage points of one logical CPU. QEMU varied from 99.81% to 130.10% in the file-backed 1.15.0 runs alone. I wouldn't infer a QEMU improvement from those medians.

I checked the Looking Glass overlay 15 times per configuration. The guest update rate stayed near 118 updates per second. These spot checks tell me the client kept up with the animation. I measured game frame times separately below.

## Gothic 1 Remake at 60 and 120 Hz

Would the CPU saving hold up in a game? I launched vanilla Gothic 1 Remake from the same shortcut each time and loaded the same courtyard quicksave. I left the character standing still while NPCs and the idle camera moved. The game kept its 60 FPS cap with VSync off.

I kept virtiofsd 1.15.0 and the same fullscreen client settings throughout. I checked the guest's 1920×1080 output and refresh rate before and after each capture. I ran KVMFR at 120 Hz then 60 Hz, switched to file backing and reversed the order.

| Guest | IVSHMEM backing | Client CPU | QEMU CPU | Mean FPS | 99th percentile frame time |
|---|---|---:|---:|---:|---:|
| 60 Hz | File | 9.60% | 941.71% | 45.27 | 33.73 ms |
| 60 Hz | KVMFR | 5.21% | 951.56% | 44.90 | 33.87 ms |
| 120 Hz | File | 9.47% | 935.78% | 44.65 | 34.35 ms |
| 120 Hz | KVMFR | 5.07% | 950.03% | 45.26 | 33.06 ms |

**KVMFR saved about 4.4 percentage points of one logical CPU at either refresh rate.** That's roughly 46% of the client's CPU time, or 0.27 percentage points of total capacity on this 16-thread Ryzen 7 3700X. QEMU used slightly more CPU in both KVMFR runs, so I can't claim an overall host CPU saving.

I kept **KVMFR at 120 Hz**. The client cost was almost identical at 60 Hz. The game averaged about 45 FPS in all four runs, and the small FPS difference between transports changed direction with refresh rate. This scene can't tell me how well the setup handles a game rendering above 60 FPS.

I followed up on [why Gothic 1 Remake stayed near 45 FPS](Gothic-1-Remake-Frame-Times.md). With KVMFR and 120 Hz held constant, changing two in-game settings brought the same courtyard to 59.16 FPS.

### How I measured it

I used seconds 10–100 of one capture per configuration. The [CSV with all twelve 30-second windows](../assets/looking-glass/gothic-windows.csv) splits each capture into three consecutive intervals. The table uses the full 90 seconds for each row. PresentMon 2.6.0 measured time between presents in the guest. I calculated FPS as 1,000 divided by the mean interval in milliseconds. These measurements don't cover physical display delivery or input latency.

I estimated other host activity by subtracting QEMU, Looking Glass and virtiofsd from busy CPU time. The difference between transports was 0.09 percentage points of total host capacity at 120 Hz and 0.75 points at 60 Hz. I kept the busier middle interval of the file-backed 60 Hz run. Client CPU stayed between 9.53% and 9.63% across its three intervals. The host and guest collectors started a few seconds apart, so the windows are approximate matches.

## Roll back

Close the client and shut down the guest. Restore `daemon.xml` to keep the newer file server with ordinary shared memory, or restore `baseline.xml` to undo both changes. If you have edited the domain since making the backup, review the differences first.

```bash
virsh -c qemu:///system define --validate baseline.xml &&
  virsh -c qemu:///system start "$vm"
```

Launch the client with `app:shmFile=/dev/shm/looking-glass` and repeat the drive check. Only remove the versioned binary and its AppArmor rule after confirming no domain still references them.
