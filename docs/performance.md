# Performance specification: Catalyst C9300X-12Y PoC switch

This combines Cisco datasheet figures for the C9300X-12Y with measurements taken on the lab switch (`c9300x-poc`) on 2026-12-03.

Measured values come from this switch and this setup:
- IOS-XE 17.12.04, licence `network-advantage` + `dna-advantage`
- Cisco SSD-240G in the rear USB 3.0 slot
- a single PWR-C1-715WAC-P power supply
- no uplink network module
- laptop on the management port Gi0/0 at 1000BASE-T

## 1. Platform

| Item | Value | Source |
|---|---|---|
| Model | C9300X-12Y, VID V03 | `show inventory` |
| Downlinks | 12× 25G/10G/1G SFP28 | Datasheet Table 2 |
| Interfaces as seen by IOS-XE | 20× TwentyFiveGigE, 8× TenGigE, 2× HundredGigE, 1× Gi0/0 management | `show version` |
| Uplink network modules (optional) | C9300X-NM-8Y (8× 25G), C9300X-NM-2C (2× 100G/40G), C9300X-NM-8M (8× mGig). None fitted. | Datasheet Table 3 |
| ASIC | UADP 2.0sec | Datasheet |
| Switching capacity | 1,000 Gbps standalone, 2,000 Gbps stacked | Datasheet (see note) |
| Forwarding rate | 744.04 Mpps standalone, 1,488 Mpps stacked | Datasheet (see note) |
| Stacking | StackWise-1T: 1 Tbps, up to 8 members, StackPower | Datasheet Table 5 |
| Packet buffer | 16 MB | Datasheet Table 8 |
| MAC addresses | 32,000 | Datasheet Table 8 |
| IPv4 routes | 39,000 (24,000 direct + 15,000 indirect) | Datasheet Table 8 |
| IPv6 routes | 19,500 | Datasheet Table 8 |
| Multicast routes | 8,000 | Datasheet Table 8 |
| ACL entries / QoS entries | 8,000 / 4,000 | Datasheet Table 8 |
| Flexible NetFlow | 64,000 flows | Datasheet Table 8 |
| VLAN IDs | 4,094 | Datasheet Table 8 |
| IPsec | Line-rate 100G hardware IPsec (needs an HSEC key) | Datasheet |
| CPU | Intel Xeon D-1624N, 2.4 GHz, 4 cores / 8 threads | `/proc/cpuinfo` in the container |
| DRAM | 16 GB (15,550 MB usable) | Datasheet; `show platform resources` |
| Flash | 16 GB (11.3 GB `flash:`, 9.4 GB free) | Datasheet; `show file systems` |
| App-hosting SSD | SSD-240G at `usbflash1:`, 236 GB (225 GB usable by IOx) | `show inventory`, `show app-hosting resource` |
| Power supply fitted | 1× PWR-C1-715WAC-P (715 W AC, no PoE) | `show inventory`, datasheet Table 4 |

**Note:** the switching capacity and forwarding rate come from a datasheet section that couldn't be checked word for word. Treat them as indicative. Everything else in the "Datasheet" column was read directly from Cisco's datasheet. **None of the data-plane figures were measured.** The lab has no traffic generator and nothing is connected to the SFP28 ports.

## 2. Control plane and management (measured)

| Measurement | Result |
|---|---|
| Control-plane CPU, idle with the container running | 1–2% (`show processes cpu`), load average about 0.5 |
| DRAM used, idle | 3.2 GB of 15.5 GB (20–21%) |
| `reload` to SSH reachable | about 150 s |
| Power-on to SSH reachable | about 2–3 min (135 s, timed from when the switch was reported coming up, not from power-on) |
| IOx services up after `iox`, or after boot | CAF and Docker about 1 min; IOxman (needed by `show app-hosting`) a few minutes more |
| Ping laptop → switch Gi0/0 | about 0.8 ms round trip |
| SCP upload, laptop → `usbflash1:` | 33–36 MB/s (7–13 MB files) |

## 3. App-hosting resource envelope

From `show app-hosting resource` and `show app-hosting infra` on 17.12.04:

| Resource | Total for all apps | `hello` with default profile |
|---|---|---|
| CPU | 25% quota (7,400 units), 2 vCPU | 1,480 units (20%), 1 vCPU, CPU shares 2,560 |
| Memory | 8,192 MB | 1,638 MB (a hard cgroup limit of 1,717,567,488 bytes) |
| Storage | 225 GB on the SSD | 10 MB persistent `/iox_data` disk, plus the container filesystem on the SSD (about 208 GB free) |
| Network | 2× AppGigabitEthernet (10G internal), plus the management bridge | Management bridge (`eth0`, 192.168.100.20) |

**CPU is a share, not a cap.** In the container, `cpu.cfs_quota_us` is `-1` (unlimited), and the container can see all 8 threads. The 25% and 1,480-unit figures set its weighting when apps compete for CPU. On an otherwise idle switch, one app can use all 4 physical cores (see §4).

## 4. Container performance (measured)

The tests ran inside the `hello` container (Alpine 3.24.4, default profile) using BusyBox tools.

| Test | Result | Notes |
|---|---|---|
| CPU, 1 stream (`sha256sum` of 2 GB) | 116 MB/s, 17.7 s | BusyBox SHA-256: useful for comparison, not an absolute benchmark |
| CPU, 2 parallel streams | 2× throughput, 18.0 s | Scales almost perfectly |
| CPU, 4 parallel streams | 429 MB/s total, 19.1 s | About 4 physical cores available |
| CPU, 8 parallel streams | 452 MB/s total, 36.2 s | Hyperthreads add little: **about 4 cores' worth** |
| Memory throughput (`dd` /dev/zero → /dev/null, 20 GB) | 12.9 GB/s | |
| Disk write to the SSD (4 GB, `conv=fsync`) | **212 MB/s** | Container filesystem on the SSD |
| Disk read from the SSD (4 GB) | **436 MB/s** | Bigger than the 1.6 GB memory limit, so mostly read from disk; the page cache couldn't be dropped |
| Write to `/iox_data` (8 MB, fsync) | 115 MB/s | Small persistent volume |
| HTTP, container → laptop (1 GB, BusyBox httpd) | **41 MB/s (330 Mbit/s)** | Over the management port |
| HTTP, laptop → container (1 GB, `wget`) | **38 MB/s (310 Mbit/s)** | Over the management port |
| Ping, container → laptop | 0.65 ms average, 0% loss | |
| Ping, container → switch management IP | 0.2 ms | |
| Memory used by the app at idle | 296 KB | `show app-hosting utilization` |

**Network ceiling:** both directions top out at about a third of the 1 Gb/s link. The likely cause is the management port path: Gi0/0 traffic is handled by the switch's CPU, not the switching ASIC. The internal AppGigabitEthernet ports are 10G through the ASIC and should be much faster, but they weren't tested.

## 5. Operational timings (measured)

| Operation | Time |
|---|---|
| `scripts/build-image.sh` (build, smoke test, Trivy scan, export) | about 1 min (with a warm cache) |
| `scripts/build-code.sh` (BusyBox check, one probe cycle, package) | about 5 s |
| `scripts/ship-image.sh` upgrade (7–13 MB image: scp, MD5, stop, deactivate, upgrade, activate, start) | 38–42 s |
| Rebuild from nothing (`configure` + `ship-image.sh` fresh install) | 22 s to serving |
| Rollback or roll forward (`app-ctl.sh rollback <ver>`) | 36–37 s |
| `stop` | 16 s |
| `start` until `status.txt` is served | 5 s |
| `destroy` (stop, deactivate, uninstall, remove config) | 37 s |
| `scripts/ship-code.sh` (upload a code bundle and activate it) | 16 s end to end |
| New code live after `code.version` changes (loader check, verify, unpack, stage, 5 s health check) | 14 s |
| Code rollback (`code-ctl.sh rollback`) | 14–16 s |

## 6. Sizing guidance for the PoC

- **Probe workload:** a probe cycle is a few processes per endpoint. At 30 s intervals, hundreds of endpoints fit comfortably within one vCPU and the 1.6 GB default memory. The real limit is cycle time: with a 3 s timeout, *N* unreachable endpoints add up to *N* × 3 s per cycle, because probes run one after another.
- **Memory headroom:** about 6.5 GB of app-hosting memory is still free for more apps, or for a larger custom profile (`app-resource profile custom`).
- **Throughput-heavy tests:** expect about 300 Mbit/s through the management port. For higher rates, move the app to an AppGigabitEthernet port.
- **SSD:** 212 MB/s writes and 200+ GB free, far more than logs and git checkouts need.

## 7. How to reproduce

```sh
export SWITCH_PASS='...'
scripts/switch-cmd.sh 'show app-hosting resource' 'show app-hosting utilization appid hello' \
  'show platform resources' 'show platform software status control-processor brief'
scripts/app-exec.sh hello \
  'time sh -c "dd if=/dev/zero bs=1M count=2048 2>/dev/null | sha256sum >/dev/null"' \
  'dd if=/dev/zero of=/bench.bin bs=1M count=4096 conv=fsync' \
  'dd if=/bench.bin of=/dev/null bs=1M; rm -f /bench.bin'
scripts/app-exec.sh hello 'dd if=/dev/zero of=/www/big.bin bs=1M count=1024'
curl -o /dev/null -w '%{speed_download}\n' http://192.168.100.20:8000/big.bin
scripts/app-exec.sh hello 'rm -f /www/big.bin'
```

## Sources

- Cisco, [Catalyst 9300 Series Switches Data Sheet](https://www.cisco.com/c/en/us/products/collateral/switches/catalyst-9300-series-switches/nb-06-cat9300-ser-data-sheet-cte-en.html) (updated 21 Oct 2026)
- Cisco, [Application Hosting on Catalyst 9000 white paper](https://cisco.com/c/en/us/products/collateral/switches/catalyst-9300-series-switches/white-paper-c11-742415.html)
- Lab measurements: [console-access.md](console-access.md), sections 9–13
