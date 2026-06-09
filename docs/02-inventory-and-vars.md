# Doc 02 — Editing the inventory & variables with your real values

This walks you line-by-line through the **only two files you must edit** before
deploying:

1. **`inventory/hosts.yml`** — which servers exist, their IPs and FQDNs.
2. **`group_vars/all.yml`** — channel, networking, MetalLB, DNS, Ceph disk, demo.

Prereq: all six servers pass [Doc 01](01-server-prerequisites.md). When you
finish here, run `make preflight` then `make deploy` (see the
[README](../README.md)).

---

## 1. Gather your values first (worksheet)

Fill this in on paper/notepad before editing anything. Every row maps to a
field below.

| # | What                                  | Your value | Goes into                          |
|---|---------------------------------------|------------|------------------------------------|
| 1 | SSH/sudo username on the nodes        |            | `deploy_user`                      |
| 2 | Primary control node IP + FQDN        |            | inventory `cloud-1` (control_primary)|
| 2b| Control nodes 2 & 3 IP + FQDN (HA)    |            | inventory `cloud-2`,`cloud-3` (control_join)|
| 3 | Worker 1 IP + FQDN                    |            | inventory `cloud-4`                |
| 4 | Worker 2 IP + FQDN                    |            | inventory `cloud-5`                |
| 5 | Worker 3 IP + FQDN                    |            | inventory `cloud-6`                |
| 6 | Management subnet (CIDR)              |            | `management_cidr`                  |
| 7 | MetalLB range (free IPs, mgmt subnet) |            | `metallb_range`                    |
| 8 | Provider subnet (CIDR)                |            | `external_network_cidr`            |
| 9 | Provider gateway                      |            | `external_network_gateway`         |
| 10| Floating-IP pool (free IPs)           |            | `external_ip_range`                |
| 11| Provider NIC on control node (or "")  |            | `external_nic`                     |
| 12| Provider VLAN id (or 0)               |            | `external_vlan`                    |
| 13| DNS resolvers for instances           |            | `dns_nameservers`                  |
| 14| Spare Ceph disk device on workers     |            | `ceph_osd_disk`                    |
| 15| Demo user password                    |            | `demo_user_password`               |

> **Network golden rule:** rows 7 and 10 must contain **only free IP addresses**
> — never a node IP, never the gateway, and never anything inside a DHCP scope.
> See [§4](#4-carving-up-your-subnet-avoiding-ip-conflicts).

---

## 2. Editing `inventory/hosts.yml`

Open `inventory/hosts.yml`. The shipped file is:

```yaml
all:
  vars:
    ansible_user: "{{ deploy_user }}"          # SSH user, set in group_vars/all.yml

  children:
    control:
      children:
        control_primary:
          hosts:
            cloud-1:
              ansible_host: 10.0.0.11          # [FILL IN] bootstrap node IP
              node_fqdn: cloud-1.example.com   # [FILL IN] bootstrap node FQDN
        control_join:
          hosts:
            cloud-2:
              ansible_host: 10.0.0.12          # [FILL IN] control node 2 IP
              node_fqdn: cloud-2.example.com   # [FILL IN] control node 2 FQDN
            cloud-3:
              ansible_host: 10.0.0.13          # [FILL IN] control node 3 IP
              node_fqdn: cloud-3.example.com   # [FILL IN] control node 3 FQDN

    compute:
      hosts:
        cloud-4:
          ansible_host: 10.0.0.14              # [FILL IN] worker 1 IP
          node_fqdn: cloud-4.example.com       # [FILL IN] worker 1 FQDN
        cloud-5:
          ansible_host: 10.0.0.15              # [FILL IN] worker 2 IP
          node_fqdn: cloud-5.example.com       # [FILL IN] worker 2 FQDN
        cloud-6:
          ansible_host: 10.0.0.16              # [FILL IN] worker 3 IP
          node_fqdn: cloud-6.example.com       # [FILL IN] worker 3 FQDN
```

What each piece means:

- **`cloud-1` … `cloud-6`** — the *inventory name*. Match it to each server's
  short hostname (the one you set in Doc 01 §4). Rename freely, but the
  **control_primary group must have exactly one host** (the bootstrap node), the
  **control_join group holds the remaining control nodes** (0 for non-HA, 2 for
  the default 3-node HA control plane), and the **compute group exactly three**.
- **`ansible_host`** — the IP (or DNS name) Ansible SSHes to. Use the static
  management IP you configured in Doc 01 §6.
- **`node_fqdn`** — the **fully-qualified** name Sunbeam uses to register the
  node in the cluster. It **must contain a dot** and **must not** still say
  `example.com` (preflight rejects both).
  - Have real DNS? Use the real FQDNs.
  - **No DNS?** Make up a consistent domain like `cloud-1.lab.local` — the
    `common` role writes every node's `node_fqdn → ansible_host` mapping into
    each `/etc/hosts`, so they resolve cluster-wide without a DNS server.
- **`ansible_user`** — leave as `{{ deploy_user }}`; it pulls from
  `group_vars/all.yml`, so you set the username in exactly one place.

### Worked edit

For the bootstrap control node at `10.20.0.11` named `cloud-1.dc.example.com`:

```yaml
    control:
      children:
        control_primary:
          hosts:
            cloud-1:
              ansible_host: 10.20.0.11
              node_fqdn: cloud-1.dc.example.com
```

…and the same pattern for the two extra control nodes under `control_join:` and
the three workers under `compute:`. **Adding a 4th worker later?** Add another
`cloud-7:` block under `compute:` and re-run the join (README day-2). For a
non-HA deployment, leave `control_join` empty (or omit it).

---

## 3. Editing `group_vars/all.yml`

Open `group_vars/all.yml` and set each `[FILL IN]`. Field by field:

### Channel & user

```yaml
snap_channel: "2024.1/stable"   # leave as-is unless you deliberately want another release
deploy_user: "ubuntu"           # the username from your worksheet (row 1)
```

`primary_roles` / `control_join_roles` / `worker_roles` just below them encode the
`control,network` (primary) ÷ `control` (extra control nodes) ÷ `compute,storage`
(workers) split — **don't change these** unless you truly understand the
`network`⊥`compute` constraint.

### Management network

```yaml
management_cidr: "10.0.0.0/24"          # the subnet your 6 nodes sit on (row 6)
metallb_range:   "10.0.0.20-10.0.0.29"  # FREE IPs on that subnet (row 7)
```

- `management_cidr` is the subnet of the node IPs you put in the inventory.
- `metallb_range` is a small block (10 IPs is plenty) that Kubernetes hands to
  the **public OpenStack API endpoints**. These are *additional* IPs — they must
  be free, on the management subnet, and outside any DHCP scope.

### External / provider network (floating IPs)

```yaml
external_network_cidr:    "10.0.0.0/24"            # provider subnet (row 8)
external_network_gateway: "10.0.0.1"               # its gateway (row 9)
external_ip_range:        "10.0.0.100-10.0.0.200"  # floating-IP pool (row 10) — FREE IPs
external_nic:             "eth1"                    # provider NIC on the CONTROL node (row 11)
external_vlan:            0                         # VLAN id, or 0 for untagged/flat (row 12)
```

- **Single-NIC / flat lab:** set `external_nic: ""`. Then
  `external_network_cidr` is usually the **same subnet** as `management_cidr`,
  and the floating-IP pool is just another free slice of it.
- **Dual-NIC / production:** `external_nic` is the **name of the provider NIC on
  `cloud-1`** (the IP-less NIC from Doc 01 §6.2) — e.g. `eno2`. The provider
  subnet is typically **separate** from management.
- `external_ip_range` is the pool tenants draw floating IPs from. Free IPs only.
- Set `external_vlan` to the tag if the provider network is VLAN'd, else `0`.

### DNS / NTP

```yaml
dns_nameservers: "8.8.8.8 8.8.4.4"   # resolvers handed to instances (row 13), space-separated
ntp_servers:     "ntp.ubuntu.com"    # chrony source on all nodes
```

### Storage (Ceph)

```yaml
ceph_osd_disk: "/dev/sdb"            # the spare disk on each worker (row 14)
```

This is the **default for every worker**. If one worker's disk has a different
name, override just that host — see [§5](#5-per-host-overrides-host_vars).

### Demo project (smoke test)

```yaml
run_demo_setup: true
demo_internal_cidr: "192.168.122.0/24"   # private tenant net — keep unless it clashes
demo_user_password: "change-me-demo-pass" # row 15 — CHANGE THIS (see §6 for vault)
demo_remote_access_location: "remote"
```

`run_demo_setup: true` creates a demo user/project/private network so
`make verify` can boot a test VM. Fine to leave on; set `false` if you want a
bare cloud.

### Proxy (only if your site forces outbound through a proxy)

```yaml
proxy_required: false
http_proxy:  ""
https_proxy: ""
no_proxy: "127.0.0.1,localhost,{{ management_cidr }}"
```

Most installs leave `proxy_required: false`. If you're behind a corporate
proxy, set it `true` and fill the two URLs.

### Thresholds & derived paths

`min_cores`, `min_ram_mb_*`, `min_root_disk_gb` drive `make preflight` — lower
them only for deliberately small hardware. The `remote_home` / `*_remote_path` /
`openrc_local_path` block is **derived automatically** — leave it.

---

## 4. Carving up your subnet (avoiding IP conflicts)

The #1 deployment failure is overlapping IP ranges. On a single `/24` lab,
divide it into **four non-overlapping zones**:

| Zone                       | Example (`10.0.0.0/24`) | Rule                                  |
|----------------------------|-------------------------|---------------------------------------|
| Node IPs (inventory)       | `.11 .12 .13` (control) `.14 .15 .16` (workers) | one per server, static |
| `metallb_range` (API VIPs) | `.20 – .29`             | free, not DHCP, not node IPs          |
| `external_ip_range` (FIPs) | `.100 – .200`           | free, not DHCP, not the above         |
| DHCP scope (if any)        | `.30 – .99`             | must **not** overlap the three above  |
| Gateway                    | `.1`                    | excluded from all ranges              |

If your router hands out DHCP, **shrink or move its scope** so the MetalLB and
floating ranges sit outside it. On separate management/provider subnets the
MetalLB range lives on the management subnet and the floating range on the
provider subnet — same "free IPs only" rule applies to each.

---

## 5. Per-host overrides (`host_vars/`)

Everything in `group_vars/all.yml` is a default for all matching hosts. To
change one value on **one** node, create `host_vars/<inventory-name>.yml`. The
common case is a different Ceph disk:

```yaml
# host_vars/cloud-3.yml   — this worker's spare disk is an NVMe
ceph_osd_disk: /dev/nvme1n1
```

The inventory name in the filename (`cloud-3`) must match the host key in
`inventory/hosts.yml`. Any variable can be overridden this way.

---

## 6. Protect the demo password (and any secret)

`demo_user_password` ships as a placeholder. For anything beyond a throwaway
lab, store it encrypted with **Ansible Vault** instead of plaintext:

```bash
# Encrypt a single value and paste the output in place of the plaintext:
ansible-vault encrypt_string 'YourStrongPassword' --name 'demo_user_password'

# Then run plays with:
ansible-playbook playbooks/site.yml --ask-vault-pass     # or --vault-password-file .vault_pass
```

`.vault_pass` and `*-openrc` are already in `.gitignore`, so secrets and the
generated admin credentials won't be committed.

---

## 7. Two complete worked examples

### Example A — single-NIC flat home lab

One subnet `192.168.1.0/24`, one NIC per box, router at `.1` doing DHCP on
`.50–.99`. We park nodes low and the cloud ranges high.

`inventory/hosts.yml`:

```yaml
all:
  vars:
    ansible_user: "{{ deploy_user }}"
  children:
    control:
      children:
        control_primary:
          hosts:
            cloud-1: { ansible_host: 192.168.1.11, node_fqdn: cloud-1.lab.local }
        control_join:
          hosts:
            cloud-2: { ansible_host: 192.168.1.12, node_fqdn: cloud-2.lab.local }
            cloud-3: { ansible_host: 192.168.1.13, node_fqdn: cloud-3.lab.local }
    compute:
      hosts:
        cloud-4: { ansible_host: 192.168.1.14, node_fqdn: cloud-4.lab.local }
        cloud-5: { ansible_host: 192.168.1.15, node_fqdn: cloud-5.lab.local }
        cloud-6: { ansible_host: 192.168.1.16, node_fqdn: cloud-6.lab.local }
```

`group_vars/all.yml` (the values that change from defaults):

```yaml
deploy_user: "ubuntu"
management_cidr: "192.168.1.0/24"
metallb_range:  "192.168.1.20-192.168.1.29"

external_network_cidr:    "192.168.1.0/24"      # same subnet — flat
external_network_gateway: "192.168.1.1"
external_ip_range:        "192.168.1.200-192.168.1.240"
external_nic:             ""                     # share the management NIC
external_vlan:            0

dns_nameservers: "192.168.1.1"
ceph_osd_disk:   "/dev/sdb"
```

(Made-up `*.lab.local` FQDNs are fine — `/etc/hosts` is populated for you.)

### Example B — dual-NIC production

Management on `10.20.0.0/24` (NIC `eno1`, has IPs); provider on `10.20.10.0/24`
VLAN 30 via NIC `eno2` (no IP) on the control node; real DNS.

`inventory/hosts.yml`:

```yaml
all:
  vars:
    ansible_user: "{{ deploy_user }}"
  children:
    control:
      children:
        control_primary:
          hosts:
            cloud-1: { ansible_host: 10.20.0.11, node_fqdn: cloud-1.dc.example.com }
        control_join:
          hosts:
            cloud-2: { ansible_host: 10.20.0.12, node_fqdn: cloud-2.dc.example.com }
            cloud-3: { ansible_host: 10.20.0.13, node_fqdn: cloud-3.dc.example.com }
    compute:
      hosts:
        cloud-4: { ansible_host: 10.20.0.14, node_fqdn: cloud-4.dc.example.com }
        cloud-5: { ansible_host: 10.20.0.15, node_fqdn: cloud-5.dc.example.com }
        cloud-6: { ansible_host: 10.20.0.16, node_fqdn: cloud-6.dc.example.com }
```

`group_vars/all.yml` (changed values):

```yaml
deploy_user: "ubuntu"
management_cidr: "10.20.0.0/24"
metallb_range:  "10.20.0.20-10.20.0.29"          # free IPs on the MGMT subnet

external_network_cidr:    "10.20.10.0/24"        # separate PROVIDER subnet
external_network_gateway: "10.20.10.1"
external_ip_range:        "10.20.10.50-10.20.10.200"
external_nic:             "eno2"                  # the IP-less provider NIC on cloud-1
external_vlan:            30

dns_nameservers: "10.20.0.2 10.20.0.3"
ceph_osd_disk:   "/dev/sdb"
demo_user_password: "{{ vault_demo_password }}"  # supplied via Ansible Vault
```

---

## 8. Validate before you deploy

```bash
# Inventory parses and groups look right (3 control + 3 compute)
ansible-inventory --graph

# Ansible can reach every node over SSH with sudo
make ping

# Full hardware/OS/inventory assertions on all six nodes
make preflight
```

- `ansible-inventory --graph` should show `@control` with one host and
  `@compute` with three.
- `make preflight` is where placeholder FQDNs, wrong OS, missing KVM, a missing
  Ceph disk, or a too-small box will fail loudly — fix those before deploying.

When all three are green, you're ready for **`make deploy`** — see
[README → Step 2](../README.md#step-2--deploy).
