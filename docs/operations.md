# Operating the endpoint-probe container on the Catalyst 9300X

A runbook for shipping, patching, starting and stopping the `hello` container, and loading a new set of endpoints to test. Every procedure here was run against the lab switch on 2026-12-03, and the timings are measured.

For first-time setup (SSD, management port, licence, IOx), see [deploy-guide.md](deploy-guide.md). For capacity and timings, see [performance.md](performance.md).

## 1. The model

```
 Laptop 192.168.100.10                       Catalyst C9300X-12Y 192.168.100.1 (Gi0/0, Mgmt-vrf)
 ┌──────────────────────────────┐  mgmt     ┌──────────────────────────────────────────────┐
 │ repo: super-guacamole        │  1 GbE    │ IOS-XE 17.12.04 + IOx                        │
 │  scripts/build.sh  → image   │──────────▶│ usbflash1: (SSD-240G)                        │
 │  scripts/ship.sh   → scp+IOx │  SSH/SCP  │  hello-alpine-<ver>.tar   image packages     │
 │  scripts/serve-repo.sh       │◀──────────│  iox_host_data_share/  ──mount──▶ /config    │
 │   git:// (read-only)         │  git://   │                                              │
 │  app-config/endpoints.conf   │           │  app "hello" 192.168.100.20                  │
 └──────────────────────────────┘           │   probe.sh: probes endpoints every 30 s      │
                                            │   httpd :8000  /status.txt                   │
                                            └──────────────────────────────────────────────┘
```

- **Code and config live in git.** The image comes from `container/`, and the endpoint list is `app-config/endpoints.conf`.
- **Ship:** the laptop builds a `linux/amd64` image, scans it, and copies it with `scp` to the SSD as `hello-alpine-<ver>.tar`. IOx then installs it, or upgrades the running app to it.
- **Config is not inside the image.** The container re-reads the endpoint list on every probe cycle, so changing endpoints never needs a rebuild or a restart.
- **The lab is air-gapped, so the laptop is the git server** (`scripts/serve-repo.sh`). The container fetches from `git://192.168.100.10/super-guacamole`.

### Where things live

| Item | Location | Survives |
|---|---|---|
| Image packages | switch `usbflash1:hello-alpine-<ver>.tar` | Until deleted |
| App settings (IP, mounts, env vars) | switch running config, `app-hosting appid hello`; source file [`configs/app-hosting-hello.cfg`](../configs/app-hosting-hello.cfg) | A reboot, after `write memory` |
| Shared storage | switch `usbflash1:iox_host_data_share/`, which is `/config` in the container | Upgrade, uninstall and reinstall |
| Git checkout of this repo | `/config/repo` (on the share) | Same as the share |
| Probe log | `/config/logs/probe.log` (on the share), 1 MB with one rotation | Same as the share |
| Probe results | `http://192.168.100.20:8000/status.txt`, which is `/www/status.txt` in the container | Rewritten every cycle |
| Container filesystem | IOx overlay on the SSD | **Replaced on upgrade.** Treat it as temporary. |

## 2. Setup on the laptop

```sh
cd ~/projects/super-guacamole
export SWITCH_PASS='<admin password>'     # used by every switch script
scripts/serve-repo.sh                      # in a second terminal; keep it running for git mode
```

- The laptop's USB Ethernet must be at 192.168.100.10/24: `networksetup -setmanual "USB 10/100/1000 LAN" 192.168.100.10 255.255.255.0`.
- Building needs Docker with buildx (Colima: `colima start`), Trivy, and `expect`. `expect` comes with macOS.

### Scripts

| Script | Purpose |
|---|---|
| `scripts/build.sh` | Build, smoke-test, scan with Trivy, export `images/hello-alpine.tar` |
| `scripts/ship.sh` | Copy the tar to the SSD, check its MD5, then install (new app) or upgrade (existing app) |
| `scripts/app-ctl.sh` | Day-to-day control: `status`, `start`, `stop`, `restart`, `reapply`, `configure`, `set-runopts`, `logs`, `fetch-log`, `probe`, `exec`, `packages`, `rollback`, `uninstall`, `destroy` |
| `scripts/push-config.sh` | Copy the endpoint list to the SSD share with `scp` (for scp mode) |
| `scripts/serve-repo.sh` | Serve this repo read-only over `git://` for git mode |
| `scripts/switch-cmd.sh` | Run IOS-XE commands over SSH. Never answers `[confirm]` prompts itself |
| `scripts/app-exec.sh` | Run shell commands inside the container through `app-hosting connect` |
| `scripts/switch-scp.sh`, `scripts/switch-get.sh` | Copy files to and from the switch (`scp -O`) |

## 3. Ship a new version

```sh
VERSION=1.5 scripts/build.sh     # fails on any fixable vulnerability or a failed smoke test
scripts/ship.sh                  # about 40 s: scp, MD5 check, stop, deactivate, upgrade, activate, start
scripts/app-ctl.sh status
curl http://192.168.100.20:8000/status.txt
git add -A && git commit -m "Image v1.5: ..." && git push
```

- `ship.sh` reads the version from the image tar and uploads it as `usbflash1:hello-alpine-<ver>.tar`. The previous package stays on the SSD for rollback.
- **Never reuse a version number.** `upgrade` to the same package name is ambiguous, and the old file is your rollback.
- Bump `VERSION` in `scripts/build.sh` so the default matches what you shipped.

## 4. Patch (security updates)

The image pins Alpine by digest but runs `apk upgrade` at build time. A rebuild therefore picks up every Alpine security fix published so far, and the Trivy step fails the build if anything fixable is still open.

1. Check for new vulnerabilities: `trivy image --scanners vuln --ignore-unfixed hello-alpine:<current>`. Do this weekly, or when a CVE is announced.
2. Rebuild with the next version: `VERSION=<next> scripts/build.sh`.
3. If the Alpine release itself goes out of support, change the `FROM` line to the new release's digest:
   `docker pull --platform linux/amd64 alpine:<x.y.z>` then `docker image inspect alpine:<x.y.z> --format '{{index .RepoDigests 0}}'`.
4. `scripts/ship.sh`, check `status.txt`, then commit.
5. If something breaks: `scripts/app-ctl.sh rollback <previous>`. This took about 36 s.

To clean up the SSD, keep the current version and one previous one:

```sh
scripts/app-ctl.sh packages
scripts/switch-cmd.sh 'delete /force usbflash1:hello-alpine-<old>.tar'
```

## 5. Start, stop and status

```sh
scripts/app-ctl.sh status     # state, version, run options, IP, CPU/memory/disk use
scripts/app-ctl.sh stop       # about 16 s
scripts/app-ctl.sh start      # about 5 s until status.txt is served again
scripts/app-ctl.sh restart
```

- The app comes back up by itself after a switch reload: its state and config are kept, provided you ran `write memory`.
- App states: `DEPLOYED` (installed) → `ACTIVATED` (resources reserved) → `RUNNING`, and `STOPPED` when stopped.

## 6. Load a new set of endpoints

### Endpoint file format: `app-config/endpoints.conf`

```
# name                type  target
switch-gw             ping  192.168.100.1
laptop-git            tcp   192.168.100.10:9418
self-http             http  http://127.0.0.1:8000/
```

- `ping <host>`: one ICMP echo.
- `tcp <host>:<port>`: TCP connect (`nc -z`).
- `http <url>`: HTTP GET; any 2xx or 3xx response counts as OK. HTTPS works too.
- Each probe times out after 3 s (`PROBE_TIMEOUT`).
- Lines starting with `#`, and blank lines, are ignored.
- Results look like this:

```
# 2026-12-03T01:45:46Z config=/config/repo/app-config/endpoints.conf md5=ddbb… git 3e961f3
NAME                 TYPE  TARGET                                   STATE MS
switch-gw            ping  192.168.100.1                            OK    0
unreachable-demo     tcp   192.168.100.99:80                        FAIL  3000
```

The `config=`, `md5=` and `git` fields in the header show exactly which config is live.

### Which config is used (first match wins)

1. `$ENDPOINTS_FILE`, if it's set.
2. `/config/repo/app-config/endpoints.conf`, when `GIT_URL` is set. This is git mode, the current setup.
3. `/config/endpoints.conf`, copied in with `scp`. This is scp mode.
4. `/etc/hello/endpoints.conf`, the default built into the image.

### Option A: git mode (recommended)

```sh
vi app-config/endpoints.conf
git commit -am "endpoints: add <x>"
# the container fetches within GIT_PULL_INTERVAL (30 s) and probes within INTERVAL (30 s)
curl http://192.168.100.20:8000/status.txt     # check the 'git <rev>' field matches
git push                                         # to GitHub, for the record
```

- **Measured:** the change was live **14 s** after the commit. The worst case is about 60 s.
- The container does a shallow fetch of `GIT_BRANCH` (`--depth 1`) and then a hard reset to it. So the checkout always matches the branch, and local edits on the switch are thrown away.
- If the git server can't be reached, the container logs `WARN git fetch failed` and **keeps probing with the last config it had**.
- `scripts/serve-repo.sh` serves the laptop's working repo, so only **committed** changes are visible.

### Option B: scp mode

Use this when git isn't available. It only applies if `GIT_URL` is not set, or the git checkout has no `app-config/endpoints.conf`.

```sh
scripts/push-config.sh                       # app-config/endpoints.conf → usbflash1:iox_host_data_share/endpoints.conf
scripts/push-config.sh /path/to/other.conf
```

- **Measured:** live **23 s** after the push. The worst case is one `INTERVAL` (30 s).
- To switch from git mode to scp mode: `scripts/app-ctl.sh no-runopts 2`, then `scripts/app-ctl.sh reapply`. Also update [`configs/app-hosting-hello.cfg`](../configs/app-hosting-hello.cfg) to match.

### Run a probe cycle now

```sh
scripts/app-ctl.sh probe        # one cycle now, prints the table
```

## 7. Change app settings (env vars, mounts, network)

App settings are IOS-XE config under `app-hosting appid hello`, and they only take effect after the app is **deactivated and activated again**.

```sh
vi configs/app-hosting-hello.cfg                 # the source of truth
scripts/app-ctl.sh configure                     # apply it to the running config
scripts/app-ctl.sh reapply                       # stop → deactivate → activate → start
scripts/switch-cmd.sh 'write memory'
```

Or change a single line: `scripts/app-ctl.sh set-runopts 2 "-e INTERVAL=10 ..."`, then `reapply`.

| Env var | Default | Meaning |
|---|---|---|
| `GIT_URL` | (unset, so scp mode) | Repo to clone or fetch, e.g. `git://192.168.100.10/super-guacamole` |
| `GIT_BRANCH` | remote HEAD | Branch to follow |
| `GIT_PULL_INTERVAL` | 60 | Seconds between git fetches |
| `INTERVAL` | 30 | Seconds between probe cycles |
| `PROBE_TIMEOUT` | 3 | Seconds per probe |
| `ENDPOINTS_FILE` | (unset) | Use this endpoint file instead of the normal order |
| `CONFIG_DIR` / `GIT_DEST` | `/config` / `/config/repo` | Where the mount and the checkout live |
| `LOG_FILE` | `$CAF_APP_LOG_DIR/probe.log` | Set to `/config/logs/probe.log` so the log can be copied off the switch |
| `LOG_MAX_BYTES` | 1048576 | Log size before rotating to `.1` |

Current run-opts:

```
run-opts 1 "-v /vol/usb1/iox_host_data_share:/config"
run-opts 2 "-e GIT_URL=git://192.168.100.10/super-guacamole -e GIT_BRANCH=container-poc -e GIT_PULL_INTERVAL=30 -e LOG_FILE=/config/logs/probe.log"
```

## 8. Logs and troubleshooting

```sh
scripts/app-ctl.sh logs 50                   # tail of probe.log, read inside the container
scripts/app-ctl.sh fetch-log probe.log       # copy it to the laptop
scripts/app-ctl.sh exec 'ls -la /config' 'df -h /'
scripts/app-ctl.sh export-tracelog           # IOx's own trace bundle for TAC (a .bin.gz, not probe.log)
scripts/switch-cmd.sh 'show logging | include hello|IOX'
```

The log records:
- start-up (version, interval, git URL)
- each `config loaded: <file> (md5 …)` when the config changes
- each probe cycle's OK and FAIL counts
- one line for each endpoint that failed

## 9. Remove or rebuild from scratch

```sh
scripts/app-ctl.sh uninstall      # stop → deactivate → uninstall; app config kept
scripts/app-ctl.sh destroy        # also removes the app-hosting config block (about 37 s)

scripts/app-ctl.sh configure      # rebuild from scratch (about 22 s to serving)
scripts/ship.sh
scripts/switch-cmd.sh 'write memory'
```

- `destroy` doesn't touch the SSD share. `/config/repo`, `/config/logs` and any scp'd config survive. After the rebuild, the container fetched instead of re-cloning.
- To wipe the share: `scripts/app-ctl.sh exec 'rm -rf /config/repo /config/logs /config/endpoints.conf'` before destroying. Files the container created can only be deleted from inside the container.

## 10. Raw IOS-XE equivalents

| Task | CLI |
|---|---|
| Copy an image | `scp -O hello-alpine.tar admin@192.168.100.1:usbflash1:hello-alpine-1.4.tar`, then `verify /md5 usbflash1:hello-alpine-1.4.tar` |
| Install | `app-hosting install appid hello package usbflash1:hello-alpine-1.4.tar` |
| Activate / start | `app-hosting activate appid hello`, `app-hosting start appid hello` |
| Stop / deactivate | `app-hosting stop appid hello`, `app-hosting deactivate appid hello` |
| Upgrade or roll back (from DEPLOYED) | `app-hosting upgrade appid hello package usbflash1:hello-alpine-<ver>.tar` |
| Uninstall | `app-hosting uninstall appid hello` (from DEPLOYED) |
| Shell in the container | `app-hosting connect appid hello session` (`exit` to leave) |
| Copy into the app's private data | `app-hosting data appid hello copy usbflash1:<file> <dst>` (goes to `/iox_data/appdata`) |
| Status | `show app-hosting list`, `show app-hosting detail appid hello`, `show app-hosting utilization appid hello`, `show app-hosting resource` |

## 11. Constraints and gotchas

- **Entrypoint quoting:** IOx wraps the image's start command in single quotes, so an inline `sh -c '…'` with its own quotes breaks. Always start from a script.
- **Permissions on the share:**
  - The container's root user is remapped to host uid 1000000.
  - Folders created from IOS-XE (`mkdir usbflash1:iox_host_data_share/x`) show up as owned by `nobody` and are **read-only** to the container.
  - Anything the container must write to, it has to create itself. `probe.sh` does this for its log folder.
- **Networking:**
  - The container's IP must be in the Gi0/0 subnet, because app hosting isn't VRF-aware.
  - From the container, the switch's own management IP answers ping and TCP 443, but **not TCP 22** (SSH).
  - The very first probe after a start may time out while the container resolves the switch's address (ARP).
- **Licence:** installing an app needs `network-advantage addon dna-advantage`. The usage must be reported to Cisco offline: `license smart save usage all file flash:rum.txt`, then upload it to the Smart Account.
- **Git mode depends on the laptop:** if `serve-repo.sh` isn't running, probing carries on with the last config, but endpoint changes stop arriving.
- **Container filesystem:** it's replaced on every upgrade. Anything worth keeping goes in `/config`.
