# Doc 01 — Server provisioning & prerequisites

Everything you must do on the **six physical servers** (3 control + 3 workers, the
default HA topology) *before* you touch this repo's automation. When every box
passes the [per-node checklist](#9-per-node-verification-checklist) at the bottom,
you're ready for [Doc 02 — inventory & variables](02-inventory-and-vars.md) and
then `make deploy`. For a non-HA build, use a single control node (`cloud-1`).

> The automation (the `common` role) handles `/etc/hosts`, chrony config,
> passwordless sudo and the `snap_daemon` group **for you**. This document covers
> only what has to be true *before* Ansible can log in and take over: firmware,
> OS install, disks, networking and an SSH-reachable sudo user.

The six servers, using the names this repo's examples assume:

| Inventory name | Role in the cloud            | Sunbeam roles      | Needs spare disk? |
|----------------|------------------------------|--------------------|-------------------|
| `cloud-1`      | primary control (bootstrap)  | `control,network`  | No                |
| `cloud-2`      | control plane (HA)           | `control`          | No                |
| `cloud-3`      | control plane (HA)           | `control`          | No                |
| `cloud-4`      | worker 1                     | `compute,storage`  | **Yes** (Ceph)    |
| `cloud-5`      | worker 2                     | `compute,storage`  | **Yes** (Ceph)    |
| `cloud-6`      | worker 3                     | `compute,storage`  | **Yes** (Ceph)    |

You can name them anything — just keep the names consistent between the OS
hostname and `inventory/hosts.yml`.

---

## 1. Hardware checklist

| Resource                 | Each control (`cloud-1/2/3`) | Each worker (`cloud-4/5/6`)                    |
|--------------------------|------------------------------|------------------------------------------------|
| CPU cores                | ≥ 4                          | ≥ 4 (8+ recommended)                           |
| RAM                      | ≥ 16 GiB (32 recommended)    | ≥ 32 GiB                                        |
| OS disk                  | ≥ 100 GiB SSD                | ≥ 250 GiB SSD                                  |
| **Spare Ceph disk**      | not required                 | **1 dedicated, unpartitioned disk** (e.g. `sdb`) |
| Hardware virtualization  | helpful, not required        | **required** (VT-x / AMD-V)                     |
| NICs                     | primary: 1 (lab) or 2 (prod); others: 1 | 1                                   |
| Network                  | all on one management subnet, mutual reachability       |        |

These thresholds are also enforced by `make preflight` (see
`group_vars/all.yml`: `min_cores`, `min_ram_mb_control`, `min_ram_mb_compute`,
`min_root_disk_gb`). If your hardware is intentionally smaller, lower those
numbers there.

---

## 2. BIOS / firmware settings

Do this from each server's BIOS/UEFI setup screen (usually `F2`/`Del`/`F11` at
power-on) **before** installing the OS.

### 2.1 Enable hardware virtualization — *all workers, mandatory*

Find and **enable**:

- Intel: **Intel Virtualization Technology (VT-x)**, sometimes under
  *Advanced → CPU Configuration*.
- AMD: **SVM Mode** (Secure Virtual Machine).

Without this, KVM is unavailable and Nova falls back to slow QEMU software
emulation. `make preflight` greps `/proc/cpuinfo` for `vmx`/`svm` and will
**fail** the worker if this is off. (Optional: enable **VT-d / AMD-Vi / IOMMU**
too — only needed later if you ever want PCI/GPU passthrough.)

### 2.2 Storage controller → expose the Ceph disk as a *raw* device — *workers*

MicroCeph needs a **whole, raw block device** — not a hardware-RAID virtual
disk and not a formatted partition. How you achieve that depends on your
controller:

- **Plain AHCI/SATA or NVMe (no RAID card):** nothing to do — disks are already
  presented raw.
- **HBA that supports IT / JBOD / pass-through mode:** switch the controller (or
  at least the spare disk's slot) to **HBA / JBOD / pass-through** so the OS sees
  the bare disk.
- **RAID-only controller that can't do JBOD:** create a separate **single-disk
  RAID-0** virtual disk for the spare, and leave it **uninitialised /
  unpartitioned** at the OS level. This works but true HBA/JBOD is preferred.

> Put the **OS on one disk/volume** and dedicate a **second, separate disk** to
> Ceph. Do **not** carve Ceph out of the OS disk.

### 2.3 Other firmware settings

- **Boot mode:** UEFI is fine. **Secure Boot** can stay enabled — the Canonical
  snaps are signed.
- **Power profile:** set to *Performance* / disable deep C-state power capping if
  you want predictable latency (optional).
- **Boot order:** boot the OS disk first; keep a USB/virtual-media option for the
  installer.

---

## 3. Plan your disks before installing

On each **worker**, identify which device is the OS disk and which is the spare
Ceph disk. After install you'll confirm with `lsblk`. A healthy worker looks
like:

```
NAME   SIZE TYPE MOUNTPOINTS
sda    250G disk            <- OS installed here (has partitions)
├─sda1 ...  part /boot/efi
└─sda2 ...  part /
sdb    500G disk            <- SPARE: no partitions, no mountpoint  ✅ Ceph
```

Rules:

- The Ceph disk (**`sdb`** in the examples — set the real name in
  `ceph_osd_disk`) must have **no partitions and no filesystem**. The OS
  installer must **not** touch it.
- If a disk name differs on one box (e.g. `nvme1n1`), that's fine — you'll
  override it per-host in `host_vars/` (covered in Doc 02).
- Reusing a disk that previously held data? Wipe it (see
  [§8](#8-preparing-or-wiping-the-spare-ceph-disk)).

---

## 4. Install Ubuntu Server 24.04 LTS (all six nodes)

1. Download **Ubuntu Server 24.04 LTS** (`ubuntu-24.04.x-live-server-amd64.iso`)
   and boot it (USB or BMC virtual media).
2. In the installer:
   - **Network:** you can accept DHCP now; we set a **static** address in
     [§6](#6-networking-static-ip-via-netplan) right after. (Static at install
     time is fine too.)
   - **Storage:** select the **OS disk only**. Use the guided layout on that one
     disk. **Do not select, format, or add the spare Ceph disk** to the layout —
     leave it completely alone.
   - **Profile / hostname:** set the hostname to the **short name** that matches
     the inventory — `cloud-1` … `cloud-6`. (The full FQDN is handled later via
     `/etc/hosts` by the automation.)
   - **Create a user:** this becomes your `deploy_user` (the examples use
     `ubuntu`). Remember the username — it goes in `group_vars/all.yml`.
   - **Install OpenSSH server:** ✅ **tick this box.** It's the one mandatory
     installer add-on.
   - **Snaps:** select **none** of the optional featured snaps (Docker, etc.) —
     Sunbeam installs what it needs.
3. Finish, reboot, remove the install media.

> Repeat for all six servers. Keeping them identical (same Ubuntu point
> release, same username) avoids surprises.

---

## 5. Base OS configuration (run on every node after first boot)

SSH in (or use the console) as your deploy user and run:

```bash
# Fully patch the OS
sudo apt update && sudo apt -y upgrade

# Confirm the release and hostname
lsb_release -a            # Ubuntu 24.04.x LTS
hostnamectl               # Static hostname: cloud-N

# (optional) set a sane timezone
sudo timedatectl set-timezone Etc/UTC
```

### 5.1 Deploy user, sudo and SSH key

The automation logs in as `deploy_user` and needs **sudo**. There are two ways
to satisfy the *first* run; pick one:

**Option A — passwordless sudo now (smoothest).** On each node:

```bash
echo "$USER ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/90-cloud-deploy
sudo chmod 440 /etc/sudoers.d/90-cloud-deploy
sudo visudo -c            # must print: parsed OK
```

(The `common` role later installs its own managed NOPASSWD drop-in, so this is
only to bootstrap the very first play. You may remove this file afterwards if
you prefer — the managed one persists.)

**Option B — keep a sudo password.** Leave sudo as-is and run the first
prepare step with `-K` to be prompted once:
`ansible-playbook playbooks/10-prepare-nodes.yml -K`.

**Install your SSH public key** so Ansible can log in without a password. Run
this **from your Ansible controller / workstation** (not on the servers), once
per node:

```bash
ssh-copy-id ubuntu@<node-ip>     # repeat for all four IPs
ssh ubuntu@<node-ip> 'echo ok && sudo -n true && echo sudo-ok'
```

Seeing `ok` and `sudo-ok` (with Option A) means that node is reachable and
ready.

### 5.2 Swap (optional)

Kubernetes components generally prefer swap **off**. The Canonical K8s snap
manages this itself, so you can usually leave the installer's default. If you
want to be conservative:

```bash
sudo swapoff -a
sudo sed -i.bak '/\bswap\b/s/^/#/' /etc/fstab   # keep it off across reboots
```

### 5.3 Firewall

The nodes must talk freely to each other across the management subnet (Juju,
K8s, OVN, Ceph use many ports). Simplest correct options:

```bash
# Lab / trusted network — just disable the host firewall:
sudo ufw disable

# OR, if you must keep ufw on, allow everything from the management subnet:
sudo ufw allow from 10.0.0.0/24     # <-- your real management_cidr
```

Don't hand-craft per-port rules; the charm/OVN/Ceph port set is large and
changes between releases.

---

## 6. Networking (static IP via netplan)

Each node needs a **stable** management IP (the address you'll put in
`inventory/hosts.yml`). On Ubuntu Server that's a netplan file under
`/etc/netplan/`.

> **Interface names:** Ubuntu 24.04 uses predictable names like `enp1s0`,
> `eno1`, `ens18` — **not** `eth0`. Run `ip -br link` to see yours and
> substitute the real names below.

### 6.1 Single-NIC (lab / flat network)

Everything — management, API endpoints and floating IPs — shares one subnet and
one NIC. Edit `/etc/netplan/00-installer-config.yaml`:

```yaml
network:
  version: 2
  ethernets:
    enp1s0:                      # <- your real NIC name
      dhcp4: no
      addresses: [10.0.0.11/24]  # <- this node's static mgmt IP
      routes:
        - to: default
          via: 10.0.0.1          # <- your gateway
      nameservers:
        addresses: [8.8.8.8, 8.8.4.4]
```

With this topology you'll set `external_nic: ""` in `group_vars/all.yml`
(Doc 02) — OpenStack shares the management NIC.

### 6.2 Dual-NIC (recommended for production)

NIC 1 carries management/API traffic **with** an IP. NIC 2 is the **provider**
interface for external/floating-IP traffic — it must be **up but carry no IP**;
Sunbeam/OVN attaches it to the external bridge. Only the **control node**
strictly needs the provider NIC, but cabling all nodes identically is tidy.

```yaml
network:
  version: 2
  ethernets:
    eno1:                        # management NIC  (has an IP)
      dhcp4: no
      addresses: [10.20.0.11/24]
      routes:
        - to: default
          via: 10.20.0.1
      nameservers:
        addresses: [10.20.0.2]
    eno2:                        # provider NIC  (NO IP — L2 only)
      dhcp4: no
      dhcp6: no
      optional: true
      # deliberately no addresses: OVN owns this interface
```

If the provider network is **VLAN-tagged**, either tag it on the switch and
present it untagged here, or define a VLAN in netplan and point `external_nic`
at that — and set `external_vlan` accordingly in Doc 02.

### 6.3 Apply and verify

```bash
sudo netplan generate
sudo netplan apply
ip -br addr                      # mgmt NIC shows the static IP; provider NIC shows UP, no IP
ping -c2 10.0.0.1                # gateway reachable
```

---

## 7. If these servers were cloned from a template/image

Cloned VMs/images often share identifiers that **break clustering**. On each
clone, make them unique:

```bash
# Unique machine-id
sudo rm -f /etc/machine-id /var/lib/dbus/machine-id
sudo systemd-machine-id-setup
sudo ln -sf /etc/machine-id /var/lib/dbus/machine-id

# Unique SSH host keys
sudo rm -f /etc/ssh/ssh_host_*
sudo dpkg-reconfigure openssh-server
sudo systemctl restart ssh

# Unique hostname (must match the inventory short name)
sudo hostnamectl set-hostname cloud-2     # per node

sudo reboot
```

Also confirm each NIC has a **unique MAC** (true for separate physical hardware;
for VMs, ensure the hypervisor didn't duplicate them).

---

## 8. Preparing or wiping the spare Ceph disk

The disk named in `ceph_osd_disk` must be **empty**. Confirm:

```bash
lsblk -f /dev/sdb     # expect: no FSTYPE, no partitions, no mountpoint
```

If it shows old partitions or a filesystem (reused disk), wipe it — **triple
check the device name; this destroys data:**

```bash
sudo wipefs -a /dev/sdb
sudo sgdisk --zap-all /dev/sdb
```

> Don't `mkfs` or partition it afterwards — MicroCeph wants the raw device.

---

## 9. Per-node verification checklist

Run on **each** server. Don't move to Doc 02 until every box is green.

```bash
# OS is Ubuntu 24.04+
lsb_release -rs

# Cores and RAM meet the thresholds
nproc ; free -g

# (workers) hardware virtualization is on  -> number must be > 0
grep -Ec '(vmx|svm)' /proc/cpuinfo

# (workers) the spare Ceph disk exists and is EMPTY (no partitions/mounts)
lsblk -f

# Static management IP is set and the gateway is reachable
ip -br addr ; ping -c2 <gateway-ip>

# Hostname is the short name that will match the inventory
hostnamectl --static
```

And from your **Ansible controller / workstation**, prove login + sudo to all
four:

```bash
for ip in <cloud-1-ip> <cloud-2-ip> <cloud-3-ip> <cloud-4-ip>; do
  echo "== $ip =="
  ssh -o BatchMode=yes ubuntu@$ip 'hostname; sudo -n true && echo sudo-ok'
done
```

Every node should print its hostname and `sudo-ok`.

---

## 10. Set up the Ansible controller (your workstation)

The machine you run the automation **from** (your laptop, or `cloud-1` itself)
needs Ansible and this repo:

```bash
sudo apt update && sudo apt install -y ansible git
git clone <this-repo-url> onprem-cloud && cd onprem-cloud
make deps          # installs the required Ansible collections
```

---

## You're ready

When all six nodes pass §9 and the controller is set up, continue to
**[Doc 02 — inventory & variables](02-inventory-and-vars.md)** to plug your real
IPs, FQDNs, network ranges and disk names into `inventory/hosts.yml` and
`group_vars/all.yml`. Then `make ping → make preflight → make deploy`
(see the [README](../README.md)).
