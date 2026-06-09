# Doc 05 - Cloud equivalent sizing notes

Brief reference for future non-AWS OpenStack/Sunbeam deployments.

These are not implemented Terraform stacks yet. They are equivalent host shapes
for the current topology:

- 3 control nodes (HA control plane); the primary also runs `network` and carries
  the API VIPs + provider NIC. Use 1 for a non-HA control plane.
- 3 compute/storage workers.
- Workers keep one dedicated, unformatted Ceph data disk each.
- Nested virtualization/KVM must be available on every compute worker.

## Baseline Requirements

| Role | Minimum | Practical disk note |
| --- | ---: | --- |
| Control | 4 vCPU, 16 GiB RAM | 100 GiB root minimum. |
| Worker | 4 vCPU, 32 GiB RAM | 100 GiB root plus 250 GiB Ceph data disk. |

Keep 3 workers unless the Sunbeam/Ceph topology is changed. The default control
plane is 3 nodes (HA); set `control_count = 1` for a single non-HA control node.

## AWS Reference

| Role | Current default | Cost-down equivalent |
| --- | --- | --- |
| Control | `m8i.xlarge` | `m8i.xlarge` |
| Worker | `m8i.2xlarge` | `r8i.xlarge` |
| Disk | gp3 | gp3 |

Notes:

- Nested virtualization is supported on virtual `C8i`, `M8i`, and `R8i`.
- Reasonable Spot caps: control `0.12` USD/hour, worker `0.16` USD/hour.
- The existing AWS Terraform already models the required management/provider
  networks, secondary IPs, source/destination check changes, and generated
  Ansible inventory.

## Azure Equivalent

| Role | VM size | Disk |
| --- | --- | --- |
| Control | `Standard_D4s_v5` | Premium SSD `P10`, or Standard SSD `E10` for cheaper labs. |
| Worker | `Standard_E4s_v5` | Root `P10`/`E10`, plus Ceph data `P15`/`E15`. |

Notes:

- `Dsv5` and `Esv5` support nested virtualization.
- Use one management subnet plus one provider subnet.
- Control needs two NICs: management and provider.
- Workers only need the management NIC.
- Enable IP forwarding on the control/provider NIC equivalent to AWS
  `source_dest_check = false`.
- Model MetalLB VIPs and OpenStack floating IPs as reserved private IPs or IP
  configurations on the relevant NIC/subnet.
- Reasonable Spot caps: control `0.08` USD/hour, worker `0.10` USD/hour.

## GCP Equivalent

| Role | Machine type | Disk |
| --- | --- | --- |
| Control | `n2-standard-4` | `pd-balanced`, or `pd-ssd` for safer Ceph/API I/O. |
| Worker | `n2-highmem-4` | Root `pd-balanced`/`pd-ssd`, plus 250 GB Ceph data disk. |

Notes:

- Use N2 Intel shapes for nested virtualization.
- Do not use E2, AMD, Arm, or true memory-optimized GCP families for this.
- Enable nested virtualization in advanced machine features.
- Use management and provider VPC/subnets. GCP multi-NIC instances generally
  attach NICs to separate VPC networks.
- Set `can_ip_forward = true` on the control node.
- Model MetalLB VIPs and OpenStack floating IPs with reserved internal IPs or
  alias ranges.
- GCP Spot has no AWS/Azure-style bid cap; use Spot pricing and design for
  preemption.

## Rough Daily Cost Notes

Captured on 2026-06-08, London-region equivalents, before data transfer,
snapshots, support, and tax. **These rows assume a single control node**; the
default HA control plane runs 3, so add roughly **2× the per-control-node cost**
(~2 extra `m8i.xlarge`-equivalents). Multi-node Ceph/control traffic also incurs
inter-AZ transfer only if you span AZs — this topology stays in one AZ.

| Option | On-demand/day | Spot/day |
| --- | ---: | ---: |
| AWS cost-down: `m8i.xlarge` + 3x `r8i.xlarge`, gp3 | ~33 USD | ~12 USD |
| Azure Premium SSD: `D4s_v5` + 3x `E4s_v5` | ~35 USD | ~12 USD |
| Azure Standard SSD: `D4s_v5` + 3x `E4s_v5` | ~31 USD | ~7 USD plus disk ops |
| GCP `pd-balanced`: `n2-standard-4` + 3x `n2-highmem-4` | ~35 USD | ~10 USD |
| GCP `pd-ssd`: `n2-standard-4` + 3x `n2-highmem-4` | ~39 USD | ~13 USD |

For disposable labs, Spot is acceptable. For data you care about, keep at least
the Ceph workers on on-demand or expect rebuilds after evictions.
