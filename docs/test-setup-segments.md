# Segmented test setup: three networks, results out of management

**Status: design, not built yet.** The configs in [configs/segments/](../configs/segments/) are drafts. Items still to check on the switch are listed in section 9.

**Decided, not yet tested:** the Pi reflector has **two network interfaces**, its built-in port as the trunk and a USB Ethernet adapter on the management LAN ([D-001](decisions.md#d-001-pi-reflector-with-two-network-interfaces-option-b), with the shopping list).

![Segmented test topology](test-topology.svg)

## 1. What we want

The container runs network tests out of three separate segments. All results and telemetry leave through the management interface only.

| Segment | Container interface | Runs tests | Sends results / telemetry | Accepts inbound |
|---|---|---|---|---|
| **Management** (Mgmt-vrf) | eth0 `192.168.100.20` | Yes, to the management reflectors | **Yes**: OTLP metrics + syslog to the laptop | Operators only (status page, IOx) |
| **Trusted** (VLAN 20, VRF USERS) | eth1 `10.20.0.20` | Yes | No | No services listen here |
| **Untrust** (VLAN 30, VRF UNTRUST) | eth2 `10.30.0.20` | Yes, send only | No | **No**: the switch passes only replies to the container's own tests |

The tests go *out of* each segment, through its gateway, to a reflector beyond it. That measures the path a real user or device on that segment would take.

## 2. What else we need beyond a flat network

The lab today is one flat management network: the laptop is cabled straight into Gi0/0. A flat L2 network can't do this on its own, for three reasons:

- **Nothing is "beyond" a segment.** A test only crosses a gateway if there's a router and a network on the other side. **In the lab, the C9300X plays the network:** it runs VRF-lite with a gateway (SVI) for each segment. It also has an "external" VLAN per segment (120 and 130), where the reflector lives.
- **One reflector has to appear in several places.** The Pi joins the switch on an **802.1Q trunk**, with an address in each external VLAN. A second, USB NIC puts it on the management LAN.
- **Gi0/0 is a single routed port.** The container's eth0 is bridged onto it. To put the laptop *and* the Pi on the management side, add a small **unmanaged switch** behind Gi0/0.

### Kit list

| Item | Why |
|---|---|
| **1G copper SFP (GLC-TE)** | The C9300X-12Y has only SFP28 ports. The Pi needs a copper port. Check the module is supported (section 9) |
| **5-port unmanaged gigabit switch** | The out-of-band management LAN: Gi0/0, the laptop and the Pi's management leg |
| **USB Ethernet adapter for the Pi** | The Pi's management leg (`192.168.100.50`). Its built-in port is the trunk. Decision [D-001](decisions.md#d-001-pi-reflector-with-two-network-interfaces-option-b): USB 3, RTL8153 chipset |
| 2 patch cables | Pi to the SFP, and Pi to the unmanaged switch |
| **Fetched before the lab** (air-gapped) | The laptop's observability stack (`otelcol-contrib`, Prometheus, Grafana: see [observability/](../observability/README.md)); on the Pi, `socat`, `iperf3` and `python3` (optionally a TWAMP-light reflector such as twampy) |
| Optional: a 2nd copper SFP and USB NIC for the laptop | Puts the laptop in VLAN 20 or 30 as a client, for manual tests |

No more switches are needed for the lab. The switch stack only comes in for the production-like step (section 7).

## 3. How the app ports work

The C9300X has two **internal** 10G ports into the app-hosting complex: `AppGigabitEthernet1/0/1` and `1/0/2` (`show app-hosting infra`). They're switchports on the switch side. Make one a trunk, and IOx gives the container one interface per VLAN:

```
interface AppGigabitEthernet1/0/1
 switchport mode trunk
 switchport trunk allowed vlan 20,30

app-hosting appid hello
 app-vnic management guest-interface 0            ! eth0: Gi0/0 bridge, Mgmt-vrf side
  guest-ipaddress 192.168.100.20 netmask 255.255.255.0
 app-vnic AppGigabitEthernet trunk
  vlan 20 guest-interface 1                       ! eth1
   guest-ipaddress 10.20.0.20 netmask 255.255.255.0
  vlan 30 guest-interface 2                       ! eth2
   guest-ipaddress 10.30.0.20 netmask 255.255.255.0
 app-default-gateway 192.168.100.1 guest-interface 0
```

Full draft: [app-hosting-hello-segments.cfg](../configs/segments/app-hosting-hello-segments.cfg).

What this means for the container:

- **IOx allows only one default gateway.** It stays on eth0, so results and telemetry always leave through management. For the other segments, the container adds **per-destination routes**, such as `10.120.0.0/24 via 10.20.0.1 dev eth1`. Setting routes needs the `NET_ADMIN` capability (`run-opts --cap-add=NET_ADMIN`).
  - Tested locally: BusyBox `ip route` works with `NET_ADMIN` and fails without it.
- **Per-destination routes can't send the same destination out of two segments.** That would need policy routing (`ip rule from 10.20.0.20 …`). That failed under the local Docker VM's kernel, with both BusyBox and iproute2, and is untested on the switch. The lab gives each segment its own reflector address, so this doesn't arise yet.
- **Turn IP forwarding off.** Docker turns it **on** in containers by default (measured: `ip_forward=1`). A container on both USERS and UNTRUST could then route between them. Use `--sysctl net.ipv4.ip_forward=0` (tested locally), and have the loader check the value at start.
- **Bind the status page to eth0.** BusyBox httpd listens on every interface today, so it would be reachable from trusted and untrust. Image 2.3 binds it to `192.168.100.20:8000`.
- **Source per segment:** `ping -I eth1` and `nc -s 10.20.0.20` both work. HTTP probes follow the routes, because BusyBox `wget` can't bind to a source address.
- **`AppGigabitEthernet1/0/2` is spare.** It could carry the untrust VLAN on its own port, for physical separation (to check, section 9).

## 4. Addressing plan

The full list, including ports and service ports, is in [lab-addressing.md](lab-addressing.md). That file is the single source; this table is a summary of it.

| Network | VLAN | VRF | Subnet | Switch | Container | Pi | Laptop |
|---|---|---|---|---|---|---|---|
| Management (OOB) | — (Gi0/0) | Mgmt-vrf | 192.168.100.0/24 | .1 | .20 eth0 | .50 (USB NIC) | .10 |
| Trusted | 20 | USERS | 10.20.0.0/24 | .1 (Vlan20) | .20 eth1 | — | — |
| Trusted-external | 120 | USERS | 10.120.0.0/24 | .1 (Vlan120) | — | .50 (eth0.120) | — |
| Untrust | 30 | UNTRUST | 10.30.0.0/24 | .1 (Vlan30) | .20 eth2 | — | — |
| Untrust-external | 130 | UNTRUST | 10.130.0.0/24 | .1 (Vlan130) | — | .50 (eth0.130) | — |

Ports: Gi0/0 goes to the unmanaged switch. `Twe1/0/1` is the trunk to the Pi (120,130). `AppGig1/0/1` is the trunk to the container (20,30). `Twe1/0/12` is kept for the uplink to the stack.

## 5. Changes to the container

**Image 2.3 (container track):**
- At start, the loader adds the routes in `SEGMENT_ROUTES` (`dest,gateway,dev;…`). It checks that `ip_forward` is 0 and raises an `error` event if it isn't.
- httpd is bound to the eth0 address only.
- It reads a new environment variable, `OTLP_ENDPOINT`.

**Code 1.1.0 (code track):**
- `endpoints.conf` gains a fourth column, `segment` (`mgmt`, `trusted` or `untrust`). See [endpoints-segments.conf](../configs/segments/endpoints-segments.conf).
- The segment picks the source: `ping -I`, `nc -s`.
- A new `udp` probe type (send and wait for the echo, with `nc -u`).
- After each cycle, the probe posts the results as **OTLP/HTTP JSON** to `$OTLP_ENDPOINT/v1/metrics` with `wget --post-data`. That needs no new packages. Metrics:
  - `probe.up` (0 or 1)
  - `probe.duration` (ms)

  Attributes: `segment`, `probe.name`, `probe.type`, `probe.target`, `code.version`, `image.version`. The service name is `hello`.
- Results keep going to `status.txt` and `probe.log`. State changes still go to syslog, as now.

Telemetry and syslog both go to `192.168.100.10`, which is only reachable over eth0. So nothing is ever reported out of trusted or untrust.

## 6. Build it, in order

| Step | What | With |
|---|---|---|
| 0 | Before the lab (with internet): install the observability stack ([observability/](../observability/README.md)); install `socat`, `iperf3` and `python3` on the Pi | — |
| 1 | Cabling: Gi0/0, laptop and the Pi's USB NIC into the unmanaged switch; the Pi's eth0 into `Twe1/0/1` with the GLC-TE | — |
| 2 | Pi: build the SD card, then VLAN interfaces, return routes, forwarding off, reflector services | [pi-reflector-build.md](pi-reflector-build.md): `pi-reflector-setup.sh mgmt`, then `segments` |
| 3 | Switch: VLANs, VRFs, SVIs, untrust ACL, AppGig trunk, Pi trunk | `scripts/switch-apply.sh configs/segments/switch-segments.cfg` |
| 4 | Laptop: start the observability stack (and the syslog collector, as now) | `scripts/obs-stack.sh start`; Grafana "Lab probes" at http://127.0.0.1:3000 |
| 5 | Container: build and ship image 2.3; apply the segment app config; `reapply` | `build-image.sh`, `ship-image.sh`, `app-ctl.sh configure`, `reapply` |
| 6 | Code: 1.1.0 with the segment endpoints | `build-code.sh`, `ship-code.sh` |
| 7 | Run the test plan below | — |

### Test plan

| # | Check | How | Expected |
|---|---|---|---|
| 1 | The container has 3 interfaces with the right IPs | `app-ctl.sh exec 'ip -br addr; ip route'` | eth0/eth1/eth2 as planned; routes for 10.120/24 and 10.130/24 |
| 2 | Forwarding is off in the container | `app-ctl.sh exec 'cat /proc/sys/net/ipv4/ip_forward'` | `0` |
| 3 | Each segment reaches its reflector | `status.txt` | All `mgmt-*`, `trusted-*` and `untrust-*` probes OK |
| 4 | The tests really cross the gateways | `show ip arp vrf USERS`, `show ip arp vrf UNTRUST`; ACL counters | The container's MAC behind Vlan20 / Vlan30; ACL `UNTRUST-TO-CONTAINER` permit hits |
| 5 | VRFs are isolated | On the switch: `ping vrf USERS 10.130.0.50`, `ping vrf UNTRUST 10.120.0.50`, `show ip route vrf USERS` | Both pings fail; USERS has only 10.20/24 and 10.120/24 |
| 6 | Untrust is send-only | From the Pi: `nc -z -w2 -s 10.130.0.50 10.30.0.20 8000`, `ping -I eth0.130 10.30.0.20` | Both fail; the ACL `deny … log` line appears in syslog |
| 7 | Trusted exposes nothing | From the Pi: `nc -z -w2 -s 10.120.0.50 10.20.0.20 8000` | Fails: httpd is bound to eth0 only |
| 8 | Telemetry goes only out of management | `lab-logs/obs/otel/metrics.jsonl` and Grafana; `tcpdump` on the Pi's eth0.120 and eth0.130 | Metrics for all 3 segments arrive at the laptop; no OTLP or syslog packets on the Pi's segment interfaces |
| 9 | A segment fails and management reports it | Unplug the Pi's trunk cable (or `shut` Twe1/0/1) | trusted/untrust probes go to FAIL; `probe.up=0` metrics and syslog warnings still arrive over management |
| 10 | The reflector goes down | Stop `reflector-http` on the Pi | Only the HTTP probes fail; ping and UDP stay OK |
| 11 | Survives a power cut | As in [stability-and-logging.md](stability-and-logging.md) | Back in about 3–3½ min with all three segments; `unclean start` event |
| 12 | The collector goes down | `scripts/obs-stack.sh stop`, wait 2 min, `start` | Probes keep running and `status.txt` stays current; metrics resume when the collector is back (the gap is expected: no buffering); no worker restarts |

## 7. Trunking into a switch stack: the production-like step

Once the lab works, the network role moves from the C9300X to a switch stack, giving a pseudo network with real paths out of the USERS and management VRFs. Draft: [uplink-to-stack.cfg](../configs/segments/uplink-to-stack.cfg).

**Recommended: an L2 handoff, with the gateways on the stack.**
- The C9300X becomes an access switch for VLANs 20 and 30. Remove its SVIs and VRFs, and trunk VLANs 20 and 30 up a spare SFP28 port (`Twe1/0/12`) to the stack:
  - allowed-VLAN list only
  - an unused native VLAN
  - `nonegotiate`
  - STP root on the stack
- The stack takes over the **same gateway IPs** (`10.20.0.1` in VRF USERS, `10.30.0.1` in VRF UNTRUST). The container, its routes and its endpoints don't change.
- The stack routes USERS onwards to the users network, and UNTRUST to the internet edge or firewall. The untrust replies-only ACL moves with the gateway.
- **Alternative: VRF-lite routed handoff.** Keep the SVIs on the C9300X, and connect each VRF to the stack over its own transit VLAN or subinterface, with static routes or a per-VRF routing protocol. Use this only if the C9300X must stay the gateway. It's more config to maintain, for no gain here.

**Management:**
- Gi0/0 is a routed port in Mgmt-vrf, so it **can't** be a trunk. Patch it into an access port in the stack's management VLAN.
- Then set `ip route vrf Mgmt-vrf 0.0.0.0 0.0.0.0 <mgmt-gw>`, and point the container's `app-default-gateway` at that gateway. Telemetry can then reach collectors beyond the local subnet.
- With no out-of-band network, carry management in-band instead: add VLAN 10 to the AppGig trunk and the uplink, in a MGMT VRF on the stack, and move the container's default gateway to that interface.

## 8. Why this shape

- **One container, three vantage points:** the same code and probe types measure each segment, labelled by `segment`, so results are directly comparable.
- **The VRFs are the isolation:** the switch never routes between them. Inside the container, forwarding is off and nothing listens on eth1 or eth2. On untrust, an ACL also blocks anything that isn't a reply.
- **The management plane is the only way out for data:** if a segment breaks, its failure is still reported, because reporting doesn't depend on that segment.
- **Lab to production without touching the container:** the gateway IPs stay the same; only where they live changes.

## 9. To check on the switch (next lab session)

- [ ] **GLC-TE** (1G copper) works in a C9300X-12Y SFP28 port on 17.12.04: `show interfaces transceiver`, `show interfaces status`. Fallback: `SFP-10G-T-X`, which negotiates down to 1G.
- [ ] IOx accepts `--cap-add=NET_ADMIN` and `--sysctl` in `run-opts`. If `--sysctl` is refused, the loader can write `/proc/sys/net/ipv4/ip_forward`, since it has `NET_ADMIN`.
- [ ] The exact `app-vnic AppGigabitEthernet trunk` syntax on 17.12.04 (`app-vnic ?`), and whether an app can pick `AppGigabitEthernet1/0/2`.
- [ ] `ip_forward` inside an IOx container (the default may differ from Docker's).
- [ ] Policy routing (`ip rule`) in the switch's kernel, needed later to test the same destination from two segments.
- [ ] The front-panel interface names (`TwentyFiveGigE1/0/1`…12) in `show interfaces status`.
- [ ] VRF-lite and SVIs on the current licence (network-advantage: expected to be fine).
