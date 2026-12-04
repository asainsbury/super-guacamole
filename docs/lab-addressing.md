# Lab addressing plan

The single list of every IP address and VLAN used in the lab. Configs and docs in this repo must match it. Change an address here first, then in the configs. Checked on 2026-12-04: every address in `configs/`, `docs/`, `scripts/`, `container/` and `code/` appears below.

**Scope:**
- **All addresses here are lab-only.** They're private (RFC 1918) ranges on the air-gapped bench, and are never routed outside it.
- **Before connecting the lab to any real network**, for example the trunk into a switch stack ([test-setup-segments.md](test-setup-segments.md) section 7), check these ranges against the network team's IP plan. Re-address if they overlap. The `10.x` ranges are the most likely to clash with a corporate network.

## Management (out of band): `192.168.100.0/24`, Mgmt-vrf, no gateway beyond the switch

| Address | Device / interface | Status |
|---|---|---|
| 192.168.100.1 | C9300X `GigabitEthernet0/0` (Mgmt-vrf) | In use |
| 192.168.100.10 | Laptop USB Ethernet (`en5`): SSH/SCP, syslog collector :5514, OTel collector :4318 (Grafana :3000 and Prometheus :9090 are loopback only), apt proxy :3128 (only while updating the Pi) | In use |
| 192.168.100.20 | Container `hello` eth0 (management vNIC): status page :8000, telemetry source | In use |
| 192.168.100.50 | Raspberry Pi USB Ethernet adapter: management reflector (D-001) | Planned |
| 192.168.100.51 | Raspberry Pi `eth0`, **first-boot setup address only**: removed in stage 2 of `pi-reflector-setup.sh` | Planned, temporary |
| 192.168.100.99 | **Reserved, deliberately unused**: the `unreachable-demo` probe targets it to show a FAIL. Never assign it | Reserved |

## Test segments (VLANs and VRFs on the C9300X)

| VLAN | Name | VRF | Subnet | .1 | .20 | .50 | Status |
|---|---|---|---|---|---|---|---|
| 20 | TRUSTED | USERS | 10.20.0.0/24 | Switch Vlan20 (gateway) | Container eth1 | — | Planned |
| 120 | TRUSTED-EXTERNAL | USERS | 10.120.0.0/24 | Switch Vlan120 | — | Pi eth0.120 | Planned |
| 30 | UNTRUST | UNTRUST | 10.30.0.0/24 | Switch Vlan30 (gateway) | Container eth2 | — | Planned |
| 130 | UNTRUST-EXTERNAL | UNTRUST | 10.130.0.0/24 | Switch Vlan130 | — | Pi eth0.130 | Planned |
| 999 | (unused native VLAN on trunks) | — | — | — | — | — | Planned, stack step only |

Conventions: `.1` is always the gateway, `.20` the container, `.50` the Pi reflector. Spare: `.51`–`.99` for extra test hosts. `.10` in each segment is reserved for an optional laptop client (second SFP + USB NIC).

## Ports

| Port | Use | Status |
|---|---|---|
| C9300X `Gi0/0` | Management (Mgmt-vrf) to the unmanaged switch (today: straight to the laptop) | In use |
| C9300X `AppGigabitEthernet1/0/1` | Internal trunk to the container: VLANs 20, 30 | Planned |
| C9300X `AppGigabitEthernet1/0/2` | Spare (possible separate untrust port) | Spare |
| C9300X `TwentyFiveGigE1/0/1` | Trunk to the Pi's eth0, VLANs 120, 130 (GLC-TE) | Planned |
| C9300X `TwentyFiveGigE1/0/12` | Future uplink trunk to the stack, VLANs 20, 30 | Reserved |
| C9300X CONSOLE | USB serial to the laptop, 9600 8N1 | In use |

## Service ports

| Port | Where | What |
|---|---|---|
| UDP 5514 | Laptop | Syslog collector (switch + container) |
| TCP 4318 | Laptop | OTel collector, OTLP/HTTP ([observability/](../observability/README.md)) |
| TCP 8000 | Container eth0 only | Status pages (`status.txt`, `loader.txt`) |
| ICMP, TCP 8080, UDP 7, UDP 862, TCP 5201 | Pi (all addresses) | Reflector: echo, HTTP, UDP echo, TWAMP-light (optional), iperf3 |
