# super-guacamole

Container PoC on a Cisco Catalyst 9300X (C9300X-12Y, IOS-XE 17.12.04) using IOx app hosting. The container probes a list of endpoints (ping, tcp, http) and serves the results at `http://192.168.100.20:8000/status.txt`.

It ships on **two tracks that move forward separately**:

- **Container track:** the runtime image (Alpine, httpd, and a code loader). Shipped as an IOx package and upgraded rarely.
- **Code track:** the probe scripts and the endpoint list. Shipped as a versioned bundle with `scp` to the SSD share. The loader in the running container checks it, swaps it in with no restart, and rolls it back if it fails.

**Start here:** [docs/lab-overview.md](docs/lab-overview.md) (overview + lab diagram) · [docs/operations.md](docs/operations.md) (runbook) · [docs/stability-and-logging.md](docs/stability-and-logging.md) (logging, power-cut tests) · [docs/performance.md](docs/performance.md) (performance) · [docs/switch-capabilities.md](docs/switch-capabilities.md) (show commands, features, CVEs)

## Lab diagram

![Lab diagram: laptop connected to the C9300X by management Ethernet and a USB console cable, with the IOx container and SSD share inside the switch](docs/lab-diagram.svg)

The lab is air-gapped: one laptop and one switch, joined by two cables.

- **Management Ethernet:** the laptop's USB Ethernet adapter (`192.168.100.10`) plugs into the switch's rear management port Gi0/0 (`192.168.100.1`, in `Mgmt-vrf`). Everything runs over this link: SSH for the CLI, SCP for shipping the image and code bundles, and HTTP for reading the container's status pages. The container's `eth0` is bridged onto the same subnet at `192.168.100.20`.
- **Console:** a USB-to-RJ45 serial cable goes to the CONSOLE port (9600 8N1). It is for bring-up and recovery when the network path is down.

Inside the switch, IOx runs the `hello` container. The container has three processes:

- **BusyBox httpd** on port 8000 serves the status pages.
- **The loader** watches the SSD share for a new code version, verifies and swaps it in, and rolls back if it fails.
- **The worker** runs the probes and writes the results.

The SSD (`usbflash1:`) holds two kinds of files:

- the image tar, for the **container track** (blue)
- the `iox_host_data_share` folder, mounted into the container at `/config`, which holds the code bundles, the `code.version` pointer and the logs for the **code track** (green)

GitHub is only reached from the laptop, never from the lab. The full walkthrough is in [docs/lab-overview.md](docs/lab-overview.md).

## How to operate it

![Operating infographic: every-session steps, the code track (edit, version, build, ship, loader swaps it in) and the container track (edit, build and scan, ship, IOx upgrade, code resumes), with outcomes and troubleshooting](docs/operating-infographic.svg)

Start every session by setting the password, starting the log collector, fixing the switch clock and checking status. After that:

- **Code track** (green), for endpoint and probe changes: bump `code/VERSION`, then run `build-code.sh` and `ship-code.sh`. The loader on the switch swaps the code in within about 15 s without restarting the container, and rolls it back by itself if the new code fails.
- **Container track** (blue), for Alpine fixes or loader changes: build with a new `VERSION` (the build smoke-tests and scans the image), then run `ship-image.sh`. IOx upgrades the app in about 40 s, and the same code resumes.
- **App settings** such as IP, mount or environment are in neither track. Edit `configs/app-hosting-hello.cfg`, then run `app-ctl.sh configure` and `reapply`.

The bottom-right panel says what each warning in `lab-logs/syslog.log` means and what to do. The full runbook is [docs/operations.md](docs/operations.md).

## Quick reference

```sh
export SWITCH_PASS='<admin password>'

# code track: endpoints or probe logic changed
echo 1.0.2 > code/VERSION && scripts/build-code.sh && scripts/ship-code.sh
scripts/code-ctl.sh status | rollback

# container track: runtime patch
VERSION=2.2 scripts/build-image.sh && scripts/ship-image.sh
scripts/app-ctl.sh status | stop | start | rollback 2.1

# every session: logs and clock
scripts/syslog-collector.sh start && scripts/clock-sync.sh
```

## Layout

| Path | Track | What |
|---|---|---|
| `container/` | container | Image: Alpine 3.24.4 + busybox-extras; `start.sh`, `loader.sh` (code loader and supervisor), `www/` |
| `scripts/build-image.sh`, `ship-image.sh`, `app-ctl.sh` | container | Build, smoke-test (noexec share) and scan; upload and install/upgrade; lifecycle control |
| `images/` | container | Built `docker save` tar (latest version) plus SHA-256 and MD5 checksums |
| `configs/app-hosting-hello.cfg` | container | App-hosting config (IP, share mount), applied by `app-ctl.sh configure` |
| `code/` | code | Bundle source: `VERSION`, `run.sh`, `probe.sh`, `endpoints.conf` |
| `scripts/build-code.sh`, `ship-code.sh`, `code-ctl.sh` | code | Check and package; upload and activate; status, activate, rollback, logs |
| `bundles/` | code | Built code bundles `code-<ver>.tgz` + `.sha256` |
| `scripts/switch-cmd.sh`, `app-exec.sh`, `switch-scp.sh`, `switch-get.sh` | both | Run switch commands, run container commands, copy files to and from the switch |
| `configs/base-config.txt`, `configs/c9300x-poc-running.txt` | switch | Base config (management IP, SSH, SCP); sanitised running config |
| `scripts/console-probe.sh` | switch | Send a line to the serial console and print the reply |
| `configs/switch-logging.cfg`, `scripts/switch-apply.sh` | switch | Persistent and remote syslog, EEM app watchdog; applied and saved by `switch-apply.sh` |
| `scripts/syslog-collector.sh`, `scripts/clock-sync.sh` | both | Laptop syslog collector (udp/5514 → `lab-logs/`); set the switch clock from the laptop |
| `docs/lab-overview.md`, `lab-diagram.svg` | | One-page overview of the solution, with the lab diagram |
| `docs/operating-infographic.svg` | | How to update the code and the image, at a glance |
| `docs/deploy-guide.md` | | First-time setup: SSD, laptop connection, licence, IOx |
| `docs/operations.md` | | Runbook for both tracks |
| `docs/performance.md` | | Datasheet specs plus measured performance |
| `docs/stability-and-logging.md` | | Error logging, failure modes and recovery times, power-cut tests |
| `docs/lab-addressing.md` | | **Every lab IP, VLAN and port in one place** (lab-only ranges; check for clashes before joining a real network) |
| `docs/pi-reflector-build.md` | | Pi 4 reflector build record: OS (Trixie Lite), headless first boot with a static setup IP, two-stage setup |
| `scripts/pi-prepare-card.sh`, `configs/segments/pi-user-data.yaml` | Pi | Put the first-boot config (isolated `labadmin` user, lab-only key, setup IP) onto a freshly written SD card |
| `docs/decisions.md` | | Decision log, with test status (D-001: Pi reflector with two NICs, not yet tested) |
| `docs/test-setup-segments.md`, `test-topology.svg`, `configs/segments/` | | Design (not built yet): tests out of management, trusted and untrust segments; Pi reflector, laptop OTel receiver, trunk to a stack |
| `docs/switch-capabilities.md` | | IOx/IOSP show commands, available features, Docker version, CVEs |
| `docs/console-access.md` | | Log of the lab bring-up |

Building needs Docker with buildx (Colima works on Apple silicon), Trivy, curl and `expect`.
