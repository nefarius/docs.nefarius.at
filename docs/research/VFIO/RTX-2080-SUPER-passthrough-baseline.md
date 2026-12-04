# RTX 2080 SUPER passthrough baseline

Captured 3 December 2026, before replacing the passed-through GeForce RTX 2080 SUPER with a GeForce RTX 3090. This is the live host and domain state, not the intended post-upgrade configuration.

Property | Value
---|---
Date | 3 December 2026
Kernel | 6.8.0-139-generic
Distribution | Linux Mint 22.3
QEMU | 8.2.2
libvirt | 10.0.0

Related: [Windows 11 Gaming VM with GPU pass-thru](./Windows-11-Gaming-VM.md).

## Host GPUs

The RX 6900 XT stays on the host. The RTX 2080 SUPER is the only card bound to VFIO, and both Windows guests below claim that same card.

Role | Device | BDF | PCI IDs | IOMMU group | Driver at capture
---|---|---|---|---|---
Host display | Radeon RX 6900 XT VGA | `0c:00.0` | `1002:73bf` / subsystem `1002:0e3a` | 28 | `amdgpu`
Host display | Navi 21 HDMI/DP audio | `0c:00.1` | `1002:ab28` | 29 | `snd_hda_intel`
Host display | Navi 21 USB | `0c:00.2` | `1002:73a6` | 30 | `xhci_hcd`
Host display | Navi 21 USB serial | `0c:00.3` | `1002:73a4` | 31 | `i2c-designware-pci`
Guest VFIO | RTX 2080 SUPER VGA | `0d:00.0` | `10de:1e81` / subsystem `10de:13a0` (rev a1) | 32 | `vfio-pci`
Guest VFIO | TU104 HD Audio | `0d:00.1` | `10de:10f8` / subsystem `10de:13a0` | 32 | `vfio-pci`
Guest VFIO | TU104 USB 3.1 xHCI | `0d:00.2` | `10de:1ad8` / subsystem `10de:13a0` | 32 | `vfio-pci`
Guest VFIO | TU104 USB Type-C UCSI | `0d:00.3` | `10de:1ad9` / subsystem `10de:13a0` | 32 | `vfio-pci`

The 2080 SUPER sits behind bridge `0000:00:03.2`. Its four functions share IOMMU group 32, so a guest that takes the VGA function also takes audio, xHCI, and UCSI. At capture, `win11-dev-vm` was running and held the card, so each `0d:00` function had `driver_override=vfio-pci`. `win11-gs-gaming-vm` was shut off.

## Boot configuration

`/etc/modules-load.d/vfio.conf` loads `vfio`, `vfio_pci`, `vfio_iommu_type1`, and `vfio_virqfd`.

`/etc/modprobe.d/blacklist-nouveau.conf` blacklists `nouveau` and sets `modeset=0`. `/etc/modprobe.d/blacklist-nvidia.conf` blacklists `nvidia`, `nvidia_drm`, `nvidia_modeset`, `nvidia_uvm`, and `nvidia-peermem`. There is no `vfio-pci` options file and no per-device `vfio_pci.ids` modprobe line.

The active GRUB line is missing the `vfio_pci.ids=` key. The four NVIDIA IDs are a bare kernel token:

```text
# /etc/default/grub
GRUB_CMDLINE_LINUX_DEFAULT="kvm.ignore_msrs=1 hugepages=12288 10de:1e81,10de:10f8,10de:1ad8,10de:1ad9 video=efifb:off video=vesafb:off video=simplefb:off"
```

`/proc/cmdline` matches that string. Libvirt `managed="yes"` is what attaches `vfio-pci` when a domain starts. A commented older line in the same file did use `vfio_pci.ids=`, but for the AMD IDs `1002:73bf,1002:ab28`.

## Domains

Both inactive domain definitions pass through `0000:0d:00.0`–`0000:0d:00.3` with `managed="yes"` and no ROM file. They cannot run at the same time. Guest PCI addresses differ.

### win11-gs-gaming-vm

`<kvm><hidden state="on"/></kvm>` is set, and Hyper-V `<vendor_id state="on" value="0123456789ab"/>` is set. CPU topology is 6 cores / 2 threads. The guest video device is `<model type="none"/>`.

Host function | Guest PCI address
---|---
`0d:00.0` | `0000:04:00.0` (`bus=0x04`)
`0d:00.1` | `0000:05:00.0` (`bus=0x05`)
`0d:00.2` | `0000:07:00.0` (`bus=0x07`)
`0d:00.3` | `0000:09:00.0` (`bus=0x09`)

### win11-dev-vm

No `<kvm>` hidden state and no Hyper-V `vendor_id`. CPU topology is 8 cores / 1 thread. The guest video device is `<model type="none"/>`. The running QEMU process likewise has no `kvm=off` and no `hv-vendor-id`.

Host function | Guest PCI address
---|---
`0d:00.0` | `0000:05:00.0` (`bus=0x05`)
`0d:00.1` | `0000:08:00.0` (`bus=0x08`)
`0d:00.2` | `0000:09:00.0` (`bus=0x09`)
`0d:00.3` | `0000:0a:00.0` (`bus=0x0a`)

## After the card swap

Read the replacement card with `lspci -nnk` first (PCI IDs, function list, and BDF) before editing either domain XML or GRUB. Keep only the functions that card actually exposes in both domains.

If it stays behind `0000:00:03.2` at `0d:00.*`, those addresses can stay for the functions that still exist. If the BDF moves, update both domains together.

Put the new IDs in a real `vfio_pci.ids=` parameter and keep `video=efifb:off video=vesafb:off video=simplefb:off`. Then run `sudo update-grub`, reboot, and confirm `/proc/cmdline` contains the new ids. Leave the RX 6900 XT on `amdgpu`.
