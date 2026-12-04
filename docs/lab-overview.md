# Lab overview: container PoC on a Catalyst 9300X

This page is the one-page summary of the whole solution. The detail is in the other docs, listed at the end.

![Lab diagram](lab-diagram.svg)

## What it is

The PoC runs a small Linux container on the switch itself, using Cisco IOx app hosting. The container checks a list of network endpoints (ping, TCP connect, HTTP GET) every few seconds and publishes the results as a web page at `http://192.168.100.20:8000/status.txt`.

The aim is to prove the operating model, not the probe:

- build a container image with no known vulnerabilities, and ship it to the switch's SSD
- change what runs in the container (the code and its endpoint list) without rebuilding or restarting the image
- operate everything from a laptop over SSH and SCP, in an air-gapped lab with no internet or git access from the switch

## The lab

| Item | Detail |
|---|---|
| Switch | Cisco Catalyst C9300X-12Y, IOS-XE 17.12.04, boot licence network-advantage + dna-advantage (required for app hosting) |
| App storage | Cisco SSD-240G in the rear SSD slot, seen as `usbflash1:` (225 GB usable by IOx) |
| Management link | Laptop USB Ethernet adapter (en5, `192.168.100.10/24`) to the switch's rear management port Gi0/0 (`192.168.100.1/24`, in `Mgmt-vrf`) |
| Console link | USB-to-RJ45 serial cable to the switch's CONSOLE port, 9600 8N1 (`/dev/cu.usbserial-1110` on the laptop) |
| Container | App `hello`, `192.168.100.20/24` on the management bridge, gateway `192.168.100.1`, 1 vCPU and a 1.6 GB memory limit |
| Switch services | SSH and SCP server (used by every script). HTTP and HTTPS are left on as a probe target |
| Laptop tooling | Docker with buildx on Colima (builds linux/amd64 on Apple silicon), Trivy, `expect`, `screen` |

The switch has no other connections. GitHub is reached from the laptop only, never from the lab.

## How it works: two tracks

The solution is split into two parts that are versioned and shipped separately, because they change at different rates.

| | Container track | Code track |
|---|---|---|
| What | Runtime image: Alpine 3.24.4 (pinned by digest, `apk upgrade` at build), BusyBox httpd, and the loader | Probe scripts and `endpoints.conf` |
| Current version | 2.2 | 1.0.1 |
| How often it changes | Rarely: base-image patches, runtime changes | Often: new endpoints or probe logic |
| Artifact | `images/hello-alpine.tar` (`docker save`) | `bundles/code-<ver>.tgz` + `.sha256` |
| Lands on | `usbflash1:hello-alpine-<ver>.tar` | `usbflash1:iox_host_data_share/bundles/` |
| Applied by | `app-hosting install` / `upgrade` (app restarts) | The loader inside the running container (no restart) |
| Time to apply | About 40 s | About 15 s |
| Rollback | `app-ctl.sh rollback <ver>` | Automatic if the new code fails its health check, or `code-ctl.sh rollback` |
| Scripts | `build-image.sh`, `ship-image.sh`, `app-ctl.sh` | `build-code.sh`, `ship-code.sh`, `code-ctl.sh` |

**The share.** The SSD folder `iox_host_data_share` is mounted into the container at `/config` (`run-opts -v /vol/usb1/iox_host_data_share:/config`). It holds the code bundles, the `code.version` pointer, the unpacked releases, the loader's state and the logs. The mount is `noexec`, so the loader copies the active release to `/opt/code/<ver>` inside the container before running it.

**The loader.** `loader.sh` runs for the life of the container. Every 10 seconds it reads `code.version`. When the version changes, it:

1. checks the bundle against its `.sha256`
2. unpacks it to `releases/<ver>` and copies it to `/opt/code/<ver>`
3. stops the old worker and starts the new one
4. waits 5 seconds, then checks the worker is still running
5. if it isn't, restores the previous version and marks the new one bad, so it isn't retried

The loader also restarts httpd or the worker if either dies, and reports its state at `http://192.168.100.20:8000/loader.txt`.

**Versions are never reused.** Every change to `code/` needs a new `code/VERSION`, and every image change needs a new image version. `build-code.sh` refuses to overwrite an existing bundle.

## Day-to-day commands

```sh
export SWITCH_PASS='<admin password>'

# Code track: change endpoints.conf or probe.sh, then
echo 1.0.2 > code/VERSION
scripts/build-code.sh            # syntax check + one probe cycle in Alpine, then package
scripts/ship-code.sh             # scp bundle + sha256, set code.version, wait for the loader
scripts/code-ctl.sh status       # loader state + latest probe results
scripts/code-ctl.sh rollback     # go back to the previous code

# Container track: rebuild and upgrade the image
VERSION=2.2 scripts/build-image.sh   # build, smoke test, Trivy scan (fails on fixable CVEs)
scripts/ship-image.sh                # scp, MD5 check, upgrade, start
scripts/app-ctl.sh status | stop | start | logs | rollback 2.1

# The switch itself
scripts/switch-cmd.sh 'show app-hosting list'
screen /dev/cu.usbserial-1110 9600   # console, if the network path is down
```

## Measured performance

| What | Result |
|---|---|
| Switch control-plane CPU with the container running | 1–2% |
| Container CPU | About 4 cores' worth (scaling stops at 4 parallel jobs) |
| Container disk on the SSD | 212 MB/s write, 436 MB/s read |
| Container network over the management port | About 330 Mbit/s each way |
| SCP upload, laptop to SSD | 33–36 MB/s |
| Container memory at idle | 296 KB |
| Reload to SSH reachable | About 150 s |

Full figures and method: [performance.md](performance.md).

## Security posture

- **Image:** a pinned Alpine base with all packages upgraded at build time. The build fails if Trivy finds any vulnerability that has a fix.
- **Isolation:** IOx remaps user namespaces, so root in the container is uid 1000000 on the host. Files created from IOS-XE are read-only to the container.
- **Network:** the lab is air-gapped, and the container is reachable only on the management subnet.
- **Known risks, accepted for the PoC:**
  - HTTPS is left on, and IOS-XE 17.12.04 is affected by CVE-2026-20004, a TLS denial of service.
  - IOx ships Docker 19.03.13-ce, which upstream ended support for in 2021.
  - Whether the bundled runc is exposed to CVE-2024-21626 can't be checked from the CLI.
  - Image signature checking is off by default.

  The full list is in [switch-capabilities.md](switch-capabilities.md).

## Logging and stability

Switch syslog and the container's events (numbered starts flagged clean or **unclean**, code changes, restarts, probe OK↔FAIL) all go to a collector on the laptop (`scripts/syslog-collector.sh`, udp/5514). The switch also keeps its log in `flash:/syslog`, and an EEM watchdog logs every 30 s while the app isn't RUNNING. After a power cut, the container is probing again in about 3–3½ min with no action, on the same code, and reports an `unclean start`. Details: [stability-and-logging.md](stability-and-logging.md).

## Open items

- Next design, not built yet: tests out of three segments (management, trusted, untrust), with results only out of management. See [test-setup-segments.md](test-setup-segments.md). Hardware decision [D-001](decisions.md) (Pi with two NICs) is decided but not yet tested, and the kit is to be bought.

- The switch clock resets to about 4 min fast after a power cut, with no NTP source in the lab: run `scripts/clock-sync.sh` after every power-on.
- The Advantage licence's usage has to be reported offline (acknowledgement due within 89 days of 2026-12-03), or the switch moved back to Essentials (which ends app hosting).
- Before production, upgrade IOS-XE past the affected 17.12.x releases and confirm the Docker and runc fix status with Cisco.

## Where to find the detail

| Doc | Covers |
|---|---|
| [deploy-guide.md](deploy-guide.md) | First-time setup: installing the SSD, the laptop connection, the licence, turning on IOx |
| [operations.md](operations.md) | Runbook for both tracks: ship, patch, start, stop, roll back, logs |
| [lab-addressing.md](lab-addressing.md) | Every lab IP, VLAN and port |
| [performance.md](performance.md) | Datasheet specs and measured results |
| [stability-and-logging.md](stability-and-logging.md) | Error logging, failure modes, power-cut tests |
| [switch-capabilities.md](switch-capabilities.md) | IOx and IOSP show commands, available features, Docker version, CVEs |
| [console-access.md](console-access.md) | Log of the lab bring-up, and how to drive `screen` on the console |
