# Decision log

Decisions about the PoC, newest first. Each one records what was chosen, what else was considered, and its test status. A decision stays **Decided, not yet tested** until the lab proves it. Then it becomes **Confirmed**, or is replaced by a new entry.

| # | Decision | Date | Status |
|---|---|---|---|
| [D-002](#d-002-isolated-lab-login-on-the-pi) | Isolated lab login on the Pi: dedicated user, lab-only key, no password | 2026-12-04 | **Decided, not yet tested** |
| [D-001](#d-001-pi-reflector-with-two-network-interfaces-option-b) | Pi reflector with two network interfaces (Option B) | 2026-12-04 | **Decided, not yet tested** |

---

## D-002: Isolated lab login on the Pi

**Status:** Decided, not yet tested.
**Context:** [pi-reflector-build.md](pi-reflector-build.md). The Pi runs headless (no screen or keyboard), and Raspberry Pi OS Trixie Lite has no default user, so a login has to be created at first boot through cloud-init.

### Decision

| | |
|---|---|
| User | **`labadmin`**: a dedicated lab account, not anyone's personal username |
| Authentication | **SSH key only**, with a **lab-only key** `~/.ssh/lab_reflector_ed25519` (comment `lab-reflector`), made just for the lab. No password (`lock_passwd: true`), `ssh_pwauth: false` |
| Privilege | Passwordless `sudo`; **root login off** (`disable_root: true`) |
| Where it's defined | [configs/segments/pi-user-data.yaml](../configs/segments/pi-user-data.yaml), a template with a key placeholder, rendered onto the card by `scripts/pi-prepare-card.sh`. The script refuses to continue if any personal key ends up in `user-data` |

### Options considered

| Option | Why not chosen |
|---|---|
| The operator's personal user and personal SSH key | Ties the lab to a personal identity, and spreads the personal key to lab kit. This was set up first and then **withdrawn before anything was written to the card** |
| Lab user with a password only | The password sits (hashed) on the card, and has to be typed at each login |
| Lab user with a key and a fallback password | More resilient if the key is lost, but more exposure. Reflashing the card is cheap (minutes), so the fallback isn't worth it |

### Consequences

- **The lab key is the only way in.** If it's lost, reflash the card (about 5 minutes).
- The key has **no passphrase**, so the scripts can use it. Anyone with the file can log in. Add a passphrase with `ssh-keygen -p -f ~/.ssh/lab_reflector_ed25519` if needed.
- **The key never goes in the repo.** Only the template, with `LAB_PUBLIC_KEY`, does.

### How we'll confirm it

- [ ] `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@192.168.100.51` works after the first boot
- [ ] Password login is refused: `ssh -o PubkeyAuthentication=no labadmin@192.168.100.51` fails
- [ ] `sudo -n true` works as labadmin; `ssh root@…` is refused

---

## D-001: Pi reflector with two network interfaces (Option B)

**Status:** Decided, not yet tested. Pi 4 (4 GB) bought 2026-12-04; the rest of the kit is to be bought. Build: [pi-reflector-build.md](pi-reflector-build.md).
**Context:** [test-setup-segments.md](test-setup-segments.md), [test-topology.svg](test-topology.svg)

### Decision

The Raspberry Pi reflector gets **two network interfaces**:

| Pi interface | Connects to | Carries | Address |
|---|---|---|---|
| Built-in Ethernet `eth0` | C9300X `TwentyFiveGigE1/0/1`, through a 1G copper SFP (GLC-TE) | 802.1Q trunk, VLANs 120 and 130 | `10.120.0.50` (eth0.120), `10.130.0.50` (eth0.130) |
| **USB 3 gigabit Ethernet adapter** | 5-port unmanaged switch: the out-of-band management LAN, with Gi0/0 and the laptop | Untagged management | `192.168.100.50` |

The laptop stays the telemetry receiver (OTel :4318, syslog :5514). It is **not** the management reflector.

### Options considered

| Option | Summary | Why not chosen |
|---|---|---|
| **A**: Pi with one interface, the laptop as management reflector | Pi on the trunk only; laptop stays cabled straight into Gi0/0; no unmanaged switch | The management test target and the telemetry receiver would be the same box. If the laptop fails, both go together, and management tests never leave a single host. Less like production |
| **B**: Pi with two interfaces (**chosen**) | Built-in port as the trunk; USB adapter on the management LAN; unmanaged switch behind Gi0/0 | — |
| **C**: Pi with one interface carrying all three networks | Gi0/0 and the laptop patched into front ports, so management runs over the data plane | Two more copper SFPs, and management would depend on the data plane, which defeats out-of-band management |

### Why B

- The management, trusted and untrust tests each target a reflector **separate from the collector**, as in production.
- Losing the reflector (for example in test plan step 10) doesn't take telemetry with it, and losing the laptop doesn't remove the test target.
- Management stays **out of band**: it only uses Gi0/0, never the front ports.

### Consequences

- More kit: a USB Ethernet adapter and a 5-port unmanaged switch (see the shopping list below).
- The laptop moves from Gi0/0 to the unmanaged switch. Its address (`192.168.100.10`) doesn't change.
- **The Pi sits in three networks, so it must never route between them.** `pi-reflector-setup.sh` sets `ip_forward=0` and `rp_filter=1`, and test plan steps 5–7 check the isolation.
- `pi-reflector-setup.sh` assumes the USB adapter shows up as `eth1` (`MGMT_IF`). Check with `ip link` the first time. It runs in two stages (management first), so it never removes the address you're logged in on.

### Shopping list

| Item | Spec / notes |
|---|---|
| Raspberry Pi | **Pi 4 Model B, 4 GB: bought 2026-12-04.** (A Pi 5 would also do.) Built-in gigabit Ethernet and USB 3 |
| Power supply | Official Raspberry Pi 15 W USB-C supply (Pi 4) |
| microSD card | 32 GB or more, A2 class, flashed with Raspberry Pi OS Lite (64-bit, Trixie) **before** the lab. See the [build record](pi-reflector-build.md) |
| Case | 3D-printed in PETG, with a 30 mm fan or heatsinks (a Pi 4 under sustained iperf3 throttles when hot). See the [build record](pi-reflector-build.md) |
| **USB 3 gigabit Ethernet adapter** | **Realtek RTL8153** chipset (in-kernel `r8152` driver, works out of the box on Raspberry Pi OS). ASIX AX88179 also works. Plug it into a **blue USB 3 port**. Avoid USB 2-only or 2.5G adapters that need extra drivers |
| 1G copper SFP | Cisco **GLC-TE** (1000BASE-T), for the Pi's trunk on `Twe1/0/1`. Check it's supported in the C9300X-12Y SFP28 ports first. Fallback: SFP-10G-T-X |
| 5-port unmanaged gigabit switch | Any basic desktop switch, for the out-of-band management LAN |
| Patch cables | 3 × Cat6: Pi trunk, Pi management, laptop to the unmanaged switch (Gi0/0 to the unmanaged switch uses the existing cable) |
| Optional | The Pi 4 has no real-time clock: after a power-off it has no correct time until set (e.g. `sudo date -s` from the laptop). Reflectors only echo, so this affects only the Pi's own logs |

Before the lab (needs internet): `sudo apt install -y socat iperf3 python3` on the Pi, and install the observability stack on the laptop ([observability/](../observability/README.md)).

### How we'll confirm it

D-001 is **Confirmed** when these pass in the lab:

- [ ] The USB adapter comes up at 1 Gb/s with no extra drivers (`ethtool eth1`, `ip -br link`)
- [ ] The GLC-TE links at 1 Gb/s in `Twe1/0/1` (`show interfaces status`, `show interfaces transceiver`)
- [ ] The container reaches the Pi on all three addresses: test plan step 3
- [ ] The Pi doesn't route between segments: test plan steps 5–7
- [ ] Telemetry still arrives with the Pi unplugged: test plan step 9
- [ ] Probes keep running with the laptop's collector stopped: test plan step 12
