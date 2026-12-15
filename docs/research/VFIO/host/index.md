# Host helper files

Units, helpers, and defaults used by:

- [CPU governor for pinned KVM vCPUs](../CPU-governor-for-pinned-vCPUs.md)
- [Host CPU affinity for pinned VMs](../Host-CPU-affinity-for-pinned-VMs.md)
- [Profiling a CPU-bound UE5 gaming VM, fixing Zen 2 CCX pinning, and adding a dynamic libvirt hook](../Gaming-VM-CCX-pinning-and-dynamic-host-hook.md)

From a repository checkout:

```bash
sudo sh docs/research/VFIO/host/install.sh 8-15
sudo sh docs/research/VFIO/host/install-host-affinity.sh
sudo install -m 0755 docs/research/VFIO/host/libvirt-hook-qemu /etc/libvirt/hooks/qemu
sudo systemctl restart libvirtd
```
