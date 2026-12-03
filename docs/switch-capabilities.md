# Switch capabilities: IOx/IOSP commands, features, Docker version, open CVEs

A reference for lab engineers working on the PoC switch `c9300x-poc` (C9300X-12Y, IOS-XE 17.12.04).
- Every command below was run read-only over SSH on 2026-12-03, using `scripts/switch-cmd.sh`.
- Output is trimmed and sanitised: no Smart Account name, password hashes or keys.
- The CVE section is a desk review, not a scan. **Before relying on it, confirm against the [Cisco Software Checker](https://sec.cloudapps.cisco.com/security/center/softwarechecker.x) for 17.12.4.**

## 1. Command reference

`show io?` lists exactly two command families: `iox-service` and `iosp-server`. There is no `show iosp` on its own; it's `show iosp-server`.

### IOx (app-hosting framework)

| Command | What it shows |
|---|---|
| `show iox-service` | Status of each IOx service, with the Libvirt and **Docker versions** |
| `show iox-service detail` | The same, plus process details (PID, memory, page faults) for `iox_restart.sh`, `run_ioxn_caf.sh`, `libvirtd`, `ioxss`, `dockerd` |
| `show platform software iox` | The same summary as `show iox-service` (an older form of the command) |
| `show app-hosting infra` | IOx version, signature verification, CAF health, working directory, AppGigabitEthernet mapping, CPU quota |
| `show app-hosting resource` | Total and available CPU, vCPU, memory and storage for apps |
| `show app-hosting list` | Apps and their states (DEPLOYED / ACTIVATED / RUNNING / STOPPED) |
| `show app-hosting detail [appid X]` | Per app: image name and version, package path, resource reservation, attached devices, network interfaces, Docker entry point and run options, health |
| `show app-hosting utilization appid X` | CPU, memory and disk the app is actually using |
| `show app-hosting device` | USB devices that can be passed through to apps |
| `show app-hosting debug caf` | Debug level for each CAF category, and **which CAF internal services are turned on** |

```
c9300x-poc#show iox-service
IOx service (CAF)              : Running
IOx service (HA)               : Running
IOx service (IOxman)           : Running
IOx service (Sec storage)      : Running
Libvirtd 5.5.0                 : Running
Dockerd v19.03.13-ce           : Running
Sync Status                    : Disabled

c9300x-poc#show app-hosting infra
IOX version: 2.11.0.2
App signature verification: disabled
CAF Health: Stable
Internal working directory: /vol/usb1/iox
AppGigabitEthernet1/0/1  KR Port - Internal  10G
AppGigabitEthernet1/0/2  KR Port - Internal  10G
CPU: Quota: 25(Percentage)  Available: 20(Percentage)  Quota: 7400(Units)  Available: 5920(Units)

c9300x-poc#show app-hosting resource
VCPU: Count: 2   Memory: Quota: 8192(MB) Available: 6554(MB)   Storage space: Total: 225156(MB) Available: 202932(MB)

c9300x-poc#show app-hosting device
USB port   Device name   Available
   1       Front_USB_1   true

c9300x-poc#show app-hosting debug caf      (services part)
device-service true          network-service true       monitoring-service true
application-management true  security-service true      console-service false
scp-service false            broker-service true        oauth-service false
lifecycle-hooks-service true task-service true          bist-service false
push-service true            hasync-service false       autoconfigcli-service false
smartlicense-service false   layer_reg-service false    datastore-service false
```

### IOSP server

| Command | What it shows |
|---|---|
| `show iosp-server status` | The internal IOS-XE service that other on-box software uses to run IOS commands |

```
c9300x-poc#show iosp-server status
iosp-server: debug=no
  server LIPC_APP:  session iosp_client_app: user="IOSP_CLIENT_APP" priv=15 ... module_cli/eem/plat/icm=allow
  server LIPC_DMI:  session iosp_client_dmi ...; session gnmib: user="NETCONF" ...; session dmiauthd: user="NETCONF" ...
  server LOOPBACK:  session loopback: user="IOSP_LOOPBACK" priv=15 ...
  statistics: num_calls_total=0 num_calls_active=0   (all sessions)
```

How to read it:
- IOSP is the internal channel that apps, NETCONF/gNMI (DMI) and loopback clients use to run CLI, EEM and platform calls at privilege 15.
- All call counters are 0, so nothing on the switch is using it yet. NETCONF and gNMI are both off (§2).
- It isn't something you configure. It's a useful check for whether an on-box agent (for example Guest Shell or a NETCONF client) is driving the CLI.

### Other read-only checks used

```
show version | include IOS XE|uptime|network-|dna-
show license summary | show license usage      (contains the Smart Account name: don't paste it into docs)
show platform | show inventory | show install summary
show ip http server status | show ip ssh | show netconf-yang status
show running-config | include netconf|restconf|gnmi|ip http|iox|ip ssh|scp|snmp
```

## 2. What's available on this switch

| Area | Status | Evidence |
|---|---|---|
| Software | IOS-XE **17.12.04** (Dublin, `17.12.04.0.4826`), INSTALL mode, committed; ROMMON 17.12.1r | `show version`, `show install summary` |
| Licence | `network-advantage` (perpetual) + `dna-advantage` (subscription), IN USE, not enforced, not export-restricted; Smart Licensing Using Policy | `show license usage` |
| Hardware | C9300X-12Y V03, standalone (stack of 1), PSU A only, SSD-240G | `show platform`, `show inventory` |
| IOx app hosting | **Enabled**. All services up: CAF, HA, IOxman, secure storage, Libvirt, Docker | `show iox-service` |
| App resources | 2 vCPU / 25% CPU (7,400 units), 8 GB memory, about 225 GB on the SSD; 2× 10G AppGigabitEthernet | `show app-hosting infra/resource` |
| USB passthrough to apps | Front_USB_1 available | `show app-hosting device` |
| Guest Shell | Available but **turned off** (`guestshell enable` to use it) | `guestshell ?` |
| CAF features off | console, scp, oauth, bist, HA sync, auto-config CLI, smart licence, datastore services | `show app-hosting debug caf` |
| NETCONF-YANG | **Disabled** (would listen on port 830 if enabled) | `show netconf-yang status` |
| RESTCONF / gNMI | Not configured; `show gnmi-yang state` → "process ... not responding" (not running) | running config |
| Model-driven telemetry | Not running (`show telemetry ietf subscription all` → "process not responding") | |
| HTTP/HTTPS server (web UI) | **Enabled**: HTTP on 80 (plus helper port 21111), HTTPS on 443, local authentication | `show ip http server status` |
| SSH | v2, RSA 2048 key; password, keyboard-interactive and public-key login; allows chacha20-poly1305 | `show ip ssh` |
| SCP server | Enabled (`ip scp server enable`) | running config |
| SNMP, IKEv2, DHCP snooping | Not configured | running config |

## 3. IOx and Docker versions

| Component | Version | Notes |
|---|---|---|
| IOx | 2.11.0.2 | `show app-hosting infra` |
| Docker engine (dockerd) | **19.03.13-ce** | `show iox-service`. Upstream 19.03 went **end-of-life in 2021**. Cisco ships and maintains it inside IOS-XE, and any patches Cisco has backported are not visible in the version string. |
| Libvirt | 5.5.0 | `show iox-service` |
| CAF | Running, health Stable. No separate version shown; it ships with IOx 2.11.0.2 | |
| Kernel (host) | 5.15.148 | From the SMART log (`smartctl ... x86_64-linux-5.15.148`) |

## 4. Open CVEs and advisories

How to read this:
- **Affects 17.12.4?** is from public advisory data where I could find it. Where I couldn't confirm it, it says so.
- **Exposed here?** is my judgement for this lab config: management port only, air-gapped, web UI on, SCP on, no SNMP or IKEv2.

### IOS-XE 17.12.4

| Advisory / CVE | Severity | Component | Affects 17.12.4? | Exposed here? | Mitigation |
|---|---|---|---|---|---|
| CVE-2026-20004 (`cisco-sa-iosxe-tls-dos-TVgLDEZL`, Mar 2026 bundle) | High, CVSS 7.4 | TLS library: memory-exhaustion DoS | **Yes**: affected lists include 17.12.1–17.12.4b | **Yes**: the HTTPS server is on port 443 | No workaround per Cisco. Upgrade; until then, turn off HTTPS if not needed, or limit it with an ACL |
| `cisco-sa-scp-dos-duAdXtCg` (Mar 2026 bundle) | See advisory | SCP server: DoS | Not confirmed | **Possibly**: `ip scp server enable` is set (we use it for uploads) | Upgrade; keep SCP reachable only on the management subnet |
| March 2026 bundle (ERP-75297), 12 advisories, incl. CVE-2026-20084 DHCP snooping DoS (8.6), CVE-2026-20012 IKEv2 DoS (8.6), CVE-2026-20110 local CLI DoS (6.5), secure-boot bypass (`cisco-sa-xe-secureboot-bypass-B6uYxYSZ`) | High / Medium | Various | Likely for several. Check each advisory | DHCP snooping and IKEv2 aren't configured, so **not exposed**. The CLI DoS needs a local login. Secure boot needs physical or admin access | Upgrade |
| CVE-2025-20352 (`cisco-sa-snmp-x4LPhte`), exploited in the wild | High | SNMP stack overflow (DoS / RCE) | Affected trains not confirmed for 17.12 | **No**: SNMP isn't configured | Keep SNMP off, or limit it to trusted hosts; upgrade |
| IOS-XE security hardening update (Aug 2026) | Critical | Multiple | Reported as affecting 17.12 **before 17.12.8** (Cisco Community AMA; not confirmed in an advisory) | Unknown | Plan an upgrade to **17.12.8 or later** |
| CVE-2023-20198 / CVE-2023-20273 (web UI implant, 2023) | Critical, 10.0 | Web UI | **No**: fixed in 17.12 from 17.12.2 (CSCwh87343) | Not applicable | Already fixed |
| CVE-2023-48795 "Terrapin" (SSH prefix truncation) | Medium, 5.9 | SSH (chacha20-poly1305, CBC-EtM) | Cisco status unclear (CSCwi59338 / CSCwj31317); chacha20-poly1305 **is offered** on this switch | Low: needs someone in the middle of the management link | `ip ssh server algorithm encryption aes256-gcm aes128-gcm aes256-ctr aes128-ctr` |
| Third-party reports of an April 2026 web UI RCE "CVE-2026-1834", fixed in 17.12.4a | Reported critical | Web UI | **Unverified**: the only source is an exam-dump news site; no Cisco advisory found | If real: yes, the web UI is on | Turn off the web UI (below) and check the Software Checker |

### IOx / app hosting

| Advisory / CVE | Severity | Affects this switch? | Notes |
|---|---|---|---|
| CVE-2023-20076 (`cisco-sa-iox-8whGn5dL`) IOx command injection | Medium, 6.8 | **No**. Affects IOS-XE with IOx on devices *without native Docker*; IOS-XE fixed in 17.6.5 / 17.9.2 / 17.10.1. The Catalyst 9000 has native Docker | Not applicable to 17.12.4 |
| `cisco-sa-iox-priv-escalate-xg8zkypk` (2023) IOx privilege escalation | See advisory | Not confirmed | Check the advisory's product list |

### Docker 19.03.13 (upstream; Cisco may have backported fixes)

| CVE | Severity | Fixed upstream in | Relevance on the switch |
|---|---|---|---|
| CVE-2024-41110 AuthZ plugin bypass | Critical, 10.0 | 23.0.14 / 26.1.4 / 27.1.0 (19.03.x affected) | **Low**: only matters if AuthZ plugins are used, and IOx doesn't expose the Docker API to users |
| CVE-2021-41091 data-dir permissions (unprivileged host users could reach container files) | Moderate | 20.10.9 | Low: needs a local shell on the host OS |
| CVE-2021-21284 / CVE-2021-21285 (user-namespace remap root access; malformed image crashes dockerd) | Medium | 19.03.15 / 20.10.3 | Low to medium: IOx *does* use user-namespace remapping (container root is host uid 1000000). A malicious image could crash dockerd. Only install images you built |
| CVE-2020-15257 containerd-shim API reachable from host-network containers | Medium | containerd 1.3.9 / Docker 19.03.14 | Low: IOx apps here use bridged networking, not host networking |
| CVE-2024-21626 runc "Leaky Vessels" container escape | High, 8.6 | runc 1.1.12 (affects 1.0.0-rc93 to 1.1.11) | **The runc version on the switch isn't visible from the CLI.** The Docker 19.03.13 era bundled runc 1.0.0-rc9x, so it's likely in range unless Cisco backported a fix. Exploiting it needs a malicious image or app |

**Overall risk:**
- The Docker engine is old, but in this design only images we build ourselves (and scan) are installed, and nothing exposes the Docker API.
- The practical risks are a malicious or compromised image, and DoS against services we've left on (HTTPS, SCP).

### Hardening for this lab switch

```
! Web UI isn't used: turn it off (removes CVE-2026-20004 exposure via HTTPS and any web UI issues)
no ip http server
no ip http secure-server
! SSH: drop chacha20-poly1305 (Terrapin)
ip ssh server algorithm encryption aes256-gcm aes128-gcm aes256-ctr aes128-ctr
! Keep SNMP unconfigured; keep SCP (needed for uploads) but only reachable on the management subnet
! Plan: upgrade 17.12.04 to 17.12.8 or later (check with the Cisco Software Checker first)
```

These are **recommendations only**. Nothing was changed on the switch.

## 5. High availability and app recovery

Docker on the switch has no HA of its own: there's no Swarm and no clustering. The **HA** service in `show iox-service` is IOx's own app sync, which works with the switch's active/standby redundancy.

### State on this switch (2026-12-03)

| Command | Result | Meaning |
|---|---|---|
| `show iox-service` | `IOx service (HA): Running`, `Sync Status: Disabled` | The HA service is up, but has no peer to sync to |
| `show app-hosting debug caf` | `hasync-service false` | CAF's app-sync service is off |
| `show redundancy states` | `my state = ACTIVE`, `peer state = DISABLED`, `Mode = Simplex`, operational `Non-redundant` (configured `sso`) | A single supervisor |
| `show switch` | One member, switch 1, Active, Ready | A standalone switch, not a stack |

### How IOx HA is meant to work

This needs a stack (StackWise) or StackWise Virtual pair:

1. The active member runs the app. IOx syncs it to the standby, and `Sync Status` becomes Enabled.
2. On a switchover, the new active **restarts** the app from its synced copy. This is a cold start, not a live migration.

Cisco's 17.12 HA details weren't found, so these points are **unverified**:

- A forum answer says the standby must have its own IOx-compatible SSD.
- It isn't clear whether the `iox_host_data_share` contents (our code bundles, `code.version` and logs) are synced. If they aren't, the loader on the new active has no code to run. Check this before relying on HA.

Cisco's xFSU guide also warns that app hosting may not restart automatically after an Extended Fast Software Upgrade. Recovery may need IOx turned off and on, then the app reinstalled.

### Measured: recovery when the container's main process exits

**Test (2026-12-03):**

1. Sent SIGTERM to PID 1 (`loader.sh`) with `scripts/app-ctl.sh exec 'kill -TERM 1'`. The loader stops its worker and exits 0. SIGKILL can't be tested from inside: the kernel ignores signals to a namespace's PID 1 unless it handles them.
2. Polled `show app-hosting list` and `loader.txt` every 5 s.

| Time after the kill | IOx state | Status page |
|---|---|---|
| 0–1 s | RUNNING | up |
| ~8 s to ~42 s | **STOPPED** | down |
| ~51 s | **RUNNING** (restarted by IOx, no command sent) | up, `last_event=resumed code 1.0.1` |

**Findings:**

- IOx restarts a container whose main process exits, after about **45 s**.
- The restart **writes no syslog message**. There's no `%IM-6-STOP_MSG` or `START_MSG`, unlike a CLI stop/start, so watch `show app-hosting list` or the status page instead.
- The loader came back on the same code version, with no action needed.
- Only a clean exit (code 0) was tested. A non-zero exit or an out-of-memory kill weren't tested.

### Recovery layers on a single switch

| Failure | What recovers it | Time |
|---|---|---|
| Probe worker or httpd dies | `loader.sh` restarts it | ≤ 10 s |
| New code fails its health check | `loader.sh` rolls back and marks the version bad | about 15 s |
| Container main process exits | IOx restarts the container | about 45 s |
| Switch reload or power cycle | IOx starts the app at boot (state is saved) | about 2–3 min after SSH is up |
| Switch hardware failure | Nothing, on a single switch. Would need a stack with IOx HA (see above) | — |

## 6. Gaps

- The `cisco-sa-scp-dos` and September 2026 IOS-XE advisories couldn't be read in full, so their 17.12.4 status is unconfirmed.
- runc and containerd versions inside IOx aren't shown by any `show` command.
- IOx HA on a stack couldn't be tested: there's only one switch. It isn't known whether the share data is synced to the standby.
- `show gnmi-yang state` and `show telemetry ietf subscription all` reply "process ... not responding". That's expected while those features are off.

## Sources

- Cisco, [Event Response: March 2026 Semiannual IOS and IOS XE Bundled Publication (ERP-75297)](https://sec.cloudapps.cisco.com/security/center/viewErp.x?alertId=ERP-75297)
- Cisco, [IOS XE TLS Memory Exhaustion DoS (cisco-sa-iosxe-tls-dos-TVgLDEZL)](https://sec.cloudapps.cisco.com/security/center/content/CiscoSecurityAdvisory/cisco-sa-iosxe-tls-dos-TVgLDEZL); [NVD CVE-2026-20004](https://nvd.nist.gov/vuln/detail/cve-2026-20004); [OpenCVE CVE-2026-20004](https://app.opencve.io/cve/CVE-2026-20004)
- Cisco, [IOS XE SCP Server DoS (cisco-sa-scp-dos-duAdXtCg)](https://sec.cloudapps.cisco.com/security/center/content/CiscoSecurityAdvisory/cisco-sa-scp-dos-duAdXtCg)
- Cisco, [Catalyst 9000 DHCP Snooping DoS (cisco-sa-bootp-WuBhNBxA)](https://sec.cloudapps.cisco.com/security/center/content/CiscoSecurityAdvisory/cisco-sa-bootp-WuBhNBxA); [IKEv2 DoS (cisco-sa-asa-ftd-ios-dos-kPEpQGGK)](https://sec.cloudapps.cisco.com/security/center/content/CiscoSecurityAdvisory/cisco-sa-asa-ftd-ios-dos-kPEpQGGK); [Secure Boot Bypass (cisco-sa-xe-secureboot-bypass-B6uYxYSZ)](https://sec.cloudapps.cisco.com/security/center/content/CiscoSecurityAdvisory/cisco-sa-xe-secureboot-bypass-B6uYxYSZ)
- CVE-2025-20352: [Help Net Security](https://www.helpnetsecurity.com/2025/09/25/cisco-ios-xe-cve-2025-20352/), [Qualys](https://threatprotect.qualys.com/2025/09/25/cisco-ios-and-ios-xe-software-vulnerability-exploited-in-the-wild-cve-2025-20352/)
- Cisco, [Release Notes, Catalyst 9300 IOS XE 17.12.x: Caveats](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-12/release_notes/ol-17-12-9300/caveats.html); [Determine Fix for IOS XE Web UI](https://www.cisco.com/c/en/us/support/docs/ios-nx-os-software/ios-xe-dublin-17121/221128-software-fix-availability-for-cisco-ios.html); [NVD CVE-2023-20198](https://nvd.nist.gov/vuln/detail/CVE-2023-20198)
- Cisco Community, [AMA: 2026 IOS XE Software Security Hardening update](https://community.cisco.com/t5/wireless/ama-2026-ios-xe-software-security-hardening-update/m-p/5570141); [SSH Terrapin threads](https://community.cisco.com/t5/network-security/ssh-terrapin-prefix-truncation-weakness/td-p/4995233)
- Unverified third-party report: [spoto: IOS XE web UI RCE, April 2026](https://cciedump.spoto.net/news/cisco-warns-of-critical-ios-xe-vulnerability-actively-exploited-in-global-networking-infrastructure-attacks-april-2026.html)
- Cisco, [IOx command injection (cisco-sa-iox-8whGn5dL)](https://www.cisco.com/c/en/us/support/docs/csa/cisco-sa-iox-8whGn5dL.html); [NVD CVE-2023-20076](https://nvd.nist.gov/vuln/detail/CVE-2023-20076); [IOx privilege escalation CSAF](https://www.cisco.com/.well-known/csaf/2023/cisco-sa-iox-priv-escalate-xg8zkypk.json)
- Docker, [Security advisory: AuthZ plugin bypass (CVE-2024-41110)](https://www.docker.com/blog/docker-security-advisory-docker-engine-authz-plugin); [Docker 19.03 release notes](https://docs.docker.com/engine/release-notes/19.03); [NVD CVE-2021-41091](https://nvd.nist.gov/vuln/detail/CVE-2021-41091); [NVD CVE-2020-15257](https://nvd.nist.gov/vuln/detail/CVE-2020-15257); [Red Hat RHSB-2024-001 runc (CVE-2024-21626)](https://access.redhat.com/security/vulnerabilities/RHSB-2024-001)
- Cisco, [Software Checker](https://sec.cloudapps.cisco.com/security/center/softwarechecker.x)
- HA: Cisco, [Extended Fast Software Upgrade on Catalyst 9300 (PDF)](https://www.Cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/216837-extended-fast-software-upgrade-on-cataly.pdf); Cisco Community, [app-hosting start changes the container to STOPPED](https://community.cisco.com/t5/switching/app-hosting-start-command-changes-status-of-container-to-stopped/m-p/5298273) (forum answer on standby SSDs and sync state; unverified)
