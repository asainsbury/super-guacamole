# Operating the endpoint-probe container on the Catalyst 9300X

A runbook for the `hello` app on the lab switch. It has **two tracks that move forward separately**:

| Track | What it is | Changes when | Shipped as | Version |
|---|---|---|---|---|
| **Container** | The runtime image: Alpine, BusyBox httpd, and the code loader | Security patches, runtime fixes (rarely) | IOx package `usbflash1:hello-alpine-<ver>.tar` | `VERSION` in `scripts/build-image.sh` (now 2.2) |
| **Code** | The probe scripts and the endpoint list | Whenever the endpoints or the test logic change (often) | Bundle `code-<ver>.tgz` + `.sha256`, copied to the SSD share | `code/VERSION` (now 1.0.1) |

Both tracks use `scp` only. Nothing on the switch pulls from the network.

Every procedure here was run against the lab switch on 2026-12-03, and the timings are measured. For first-time setup (SSD, management port, licence, IOx), see [deploy-guide.md](deploy-guide.md). For capacity, see [performance.md](performance.md). For show commands and CVEs, see [switch-capabilities.md](switch-capabilities.md).

![Operating infographic](operating-infographic.svg)

## 1. How it works

```
 Laptop 192.168.100.10                     Catalyst C9300X-12Y 192.168.100.1 (Gi0/0, Mgmt-vrf)
 ┌────────────────────────────┐   scp      ┌───────────────────────────────────────────────────────┐
 │ container/ ─build-image─▶  │──────────▶ │ usbflash1:hello-alpine-2.2.tar ─▶ IOx app "hello"     │
 │   images/hello-alpine.tar  │            │                                                       │
 │ code/ ─build-code─▶        │   scp      │ usbflash1:iox_host_data_share/   (= /config, noexec)  │
 │   bundles/code-<v>.tgz     │──────────▶ │   bundles/code-<v>.tgz(.sha256)                       │
 │   code.version ───────────────────────▶ │   code.version            "1.0.1"                     │
 └────────────────────────────┘            │   releases/<v>/  current -> releases/1.0.1            │
                                           │   state/  logs/loader.log  logs/probe.log             │
                                           │                                                       │
                                           │ container 192.168.100.20                              │
                                           │   loader.sh: every 10 s read code.version; on change: │
                                           │     verify sha256 → unpack → stage /opt/code/<v>      │
                                           │     → stop old worker → start new → 5 s health check  │
                                           │   worker: /opt/code/<v>/run.sh → probe.sh             │
                                           │   httpd :8000  /status.txt  /loader.txt               │
                                           └───────────────────────────────────────────────────────┘
```

### The loader's contract (`container/loader.sh`)

- **Inputs, written from the laptop with `scp`:**
  - `bundles/code-<ver>.tgz`
  - `bundles/code-<ver>.tgz.sha256`
  - `code.version`, which holds one line naming the version to run
- **Activating a version** happens when `code.version` names a version that isn't the current one. The loader then:
  1. checks the SHA-256 checksum
  2. unpacks to `releases/<ver>`
  3. checks there's a `run.sh` and that `VERSION` matches
  4. copies the release to `/opt/code/<ver>`, because the share is mounted **noexec** on the switch
  5. stops the old worker, points `current` at the new release, and starts the new worker
- **Health check:** if the new worker isn't running after 5 s, the version is marked bad and the previous version is restored. A bad version isn't retried until its bundle checksum or the image version changes.
- **Supervision:**
  - The loader restarts a worker that exits, waiting a little longer after each restart, up to 30 s.
  - It restarts httpd if httpd stops.
  - On a container start or image upgrade, it **resumes** whatever `current` points to.
- **Outputs:**
  - `http://192.168.100.20:8000/loader.txt`: image, code, wanted, previous, worker, restart count, last event, start number (clean or unclean), syslog target
  - `/status.txt`: probe results
  - `logs/loader.log` and `logs/probe.log` on the share (1 MB each, with one rotation)

### The code bundle's contract (`code/`)

| File | Required | Purpose |
|---|---|---|
| `VERSION` | yes | Must match the bundle name |
| `run.sh` | yes | Entrypoint. It must keep running; if it exits within 5 s, the version is rejected |
| `probe.sh`, `endpoints.conf`, … | any | The code and its config |

`run.sh` is started with these environment variables:
- `CODE_DIR`: the staged copy, `/opt/code/<ver>`
- `CODE_VERSION`
- `STATUS_FILE`: `/www/status.txt`
- `LOG_FILE`: `/config/logs/probe.log`

The process gets `SIGTERM` when it's replaced.

### Where things live

| Item | Location | Survives |
|---|---|---|
| Image packages | `usbflash1:hello-alpine-<ver>.tar` | Until deleted |
| App settings (IP, mount) | Running config `app-hosting appid hello`; source file [`configs/app-hosting-hello.cfg`](../configs/app-hosting-hello.cfg) | A reboot, after `write memory` |
| Code bundles, `code.version` | `usbflash1:iox_host_data_share/` (written from IOS-XE, **read-only to the container**) | Until deleted |
| Unpacked releases, `current`, `state/`, `logs/` | The share (written by the container) | Image upgrades, uninstall |
| Staged code `/opt/code/<ver>`, `/www` | The container filesystem | **Replaced on image upgrade**, then staged again automatically |

## 2. Setup on the laptop

```sh
cd ~/projects/super-guacamole
export SWITCH_PASS='<admin password>'      # used by every switch script
scripts/syslog-collector.sh start          # switch + container syslog -> lab-logs/syslog.log
scripts/clock-sync.sh                      # switch clock := laptop UTC (after every power-on)
```

Logging, failure modes and the power-cut results are in [stability-and-logging.md](stability-and-logging.md).

- The laptop's USB Ethernet must be at 192.168.100.10/24: `networksetup -setmanual "USB 10/100/1000 LAN" 192.168.100.10 255.255.255.0`.
- Building needs Docker with buildx (`colima start`; if builds fail on DNS after you change Wi-Fi network, run `colima restart`), plus Trivy and `expect`.

| Track | Script | Purpose |
|---|---|---|
| Container | `scripts/build-image.sh` | Build the image, smoke-test it with the loader and the current code on a noexec share, scan it with Trivy, export the tar |
| Container | `scripts/ship-image.sh` | Copy the tar to the SSD, check its MD5, then install (new app) or upgrade |
| Container | `scripts/app-ctl.sh` | `status`, `start`, `stop`, `restart`, `reapply`, `configure`, `set-runopts`, `no-runopts`, `logs`, `probe`, `exec`, `packages`, `rollback`, `uninstall`, `destroy` |
| Code | `scripts/build-code.sh` | Check the scripts under BusyBox, run one probe cycle, package `bundles/code-<ver>.tgz` + `.sha256` |
| Code | `scripts/ship-code.sh` | Copy the bundle to the share, then activate it (`ACTIVATE=no` to upload only) |
| Code | `scripts/code-ctl.sh` | `status`, `list`, `activate <ver>`, `rollback`, `logs` |
| Both | `scripts/switch-cmd.sh`, `app-exec.sh`, `switch-scp.sh`, `switch-get.sh` | Run switch commands, run container commands, copy files to and from the switch |
| Both | `scripts/syslog-collector.sh`, `clock-sync.sh`, `switch-apply.sh` | Collect syslog on the laptop; set the switch clock; apply a config snippet such as `configs/switch-logging.cfg` and save |

## 3. Code track

### Change the endpoints or the probe code

```sh
vi code/endpoints.conf               # and/or code/probe.sh
echo 1.0.2 > code/VERSION            # every change gets a new version; never reuse one
scripts/build-code.sh                # BusyBox syntax check + one probe cycle, then package
scripts/ship-code.sh                 # upload, then activate: ~16 s
scripts/code-ctl.sh status
git add -A && git commit -m "code 1.0.2: <what changed>" && git push
```

**Measured:** `ship-code.sh` took 16 s end to end, and the new code was running 14 s after `code.version` changed.

### Endpoint file format: `code/endpoints.conf`

```
# name                type  target
switch-gw             ping  192.168.100.1
switch-https          tcp   192.168.100.1:443
self-http             http  http://127.0.0.1:8000/
```

- `ping <host>`: one ICMP echo.
- `tcp <host>:<port>`: TCP connect.
- `http <url>`: HTTP GET; any 2xx or 3xx response counts as OK.
- Each probe times out after 3 s (`PROBE_TIMEOUT`).
- The status header shows which code version produced the results (`code=1.0.1`).

### Upload now, activate later (staged rollout)

```sh
ACTIVATE=no scripts/ship-code.sh     # bundle is on the switch but not running
scripts/code-ctl.sh activate 1.0.2   # when ready
```

### Roll back

```sh
scripts/code-ctl.sh rollback         # back to the loader's 'previous': ~16 s
scripts/code-ctl.sh activate 1.0.0   # or any version whose bundle is on the switch
```

Releases that were already unpacked switch back without re-verifying.

### What happens with a bad bundle

These cases were tested locally against the same image:

| Problem | Result |
|---|---|
| Wrong checksum | `last_event=code X rejected: checksum mismatch …`. The current code keeps running |
| `run.sh` exits within 5 s | `code X failed to start; rolled back to <previous>`. The version is marked bad |
| Missing bundle or `run.sh` | Rejected with a reason. The current code keeps running |

To retry a rejected version, ship a fixed bundle under a **new** version.

### Clean up old bundles

```sh
scripts/code-ctl.sh list
scripts/switch-cmd.sh 'delete /force usbflash1:iox_host_data_share/bundles/code-1.0.0.tgz' \
                      'delete /force usbflash1:iox_host_data_share/bundles/code-1.0.0.tgz.sha256'
```

Keep the current version and the previous one. Unpacked copies in `releases/` belong to the container and can only be removed from inside it:
`scripts/app-ctl.sh exec 'rm -rf /config/releases/1.0.0'`.

## 4. Container track

### Patch or upgrade the runtime

```sh
VERSION=2.2 scripts/build-image.sh   # fails on a failed smoke test or any fixable vulnerability
scripts/ship-image.sh                # ~40 s: scp, MD5, stop, deactivate, upgrade, activate, start
scripts/code-ctl.sh status           # loader resumes the same code: last_event=resumed code <v>
git add -A && git commit -m "image 2.2: <why>" && git push
```

- The image pins Alpine by digest and runs `apk upgrade` at build time. A rebuild therefore picks up every Alpine fix published so far. To check for new vulnerabilities, run `trivy image --scanners vuln --ignore-unfixed hello-alpine:<current>` weekly, or when a CVE is announced.
- When the Alpine release goes out of support, change the `FROM` line to the new release's digest.
- **The image doesn't contain the code.** Image upgrades don't change which code runs, and code releases don't need an image upgrade.
- If a runtime change alters the loader's contract (the inputs or the `run.sh` environment), say so in the commit and ship the matching code first.

### Roll back the image

```sh
scripts/app-ctl.sh packages
scripts/app-ctl.sh rollback 2.1      # ~36 s
```

Keep the current image and the previous one on the SSD. Delete older ones with `delete /force usbflash1:hello-alpine-<ver>.tar`.

### Start, stop and status

```sh
scripts/app-ctl.sh status            # IOx state, version, run options, utilisation
scripts/app-ctl.sh stop              # ~16 s
scripts/app-ctl.sh start             # ~5 s; loader resumes the current code
scripts/app-ctl.sh restart
scripts/app-ctl.sh probe             # one probe cycle of the current code, now
scripts/app-ctl.sh logs 50           # loader.log + probe.log
```

The app comes back up by itself after a switch reload, provided you ran `write memory`.

### Change app settings (network, mount, env)

```sh
vi configs/app-hosting-hello.cfg
scripts/app-ctl.sh configure         # apply to the running config
scripts/app-ctl.sh reapply           # stop → deactivate → activate → start
scripts/switch-cmd.sh 'write memory'
```

The current settings mount the share at `/config` and set no environment variables. You can tune these with `set-runopts 2 "-e NAME=value …"` followed by `reapply`:

| Env var | Default | Meaning |
|---|---|---|
| `CHECK_INTERVAL` | 10 | Seconds between loader checks of `code.version` |
| `STARTUP_GRACE` | 5 | Seconds a new worker must survive |
| `INTERVAL` | 30 | Seconds between probe cycles (read by the code) |
| `PROBE_TIMEOUT` | 3 | Seconds per probe (read by the code) |

### Remove or rebuild from scratch

```sh
scripts/app-ctl.sh destroy           # stop, deactivate, uninstall, remove app config (~37 s)
scripts/app-ctl.sh configure && scripts/ship-image.sh && scripts/switch-cmd.sh 'write memory'
```

The share, including the bundles, `code.version`, the releases and the logs, survives `destroy`. A rebuilt container resumes the same code.

## 5. Raw IOS-XE equivalents

| Task | CLI |
|---|---|
| Copy an image | `scp -O hello-alpine.tar admin@192.168.100.1:usbflash1:hello-alpine-2.1.tar`, then `verify /md5 usbflash1:hello-alpine-2.1.tar` |
| Copy a code bundle | `scp -O bundles/code-1.0.1.tgz* admin@192.168.100.1:usbflash1:iox_host_data_share/bundles/` |
| Activate code | `echo 1.0.1 > code.version`, then `scp -O code.version admin@192.168.100.1:usbflash1:iox_host_data_share/code.version` |
| Install / activate / start | `app-hosting install appid hello package usbflash1:hello-alpine-2.1.tar`, `app-hosting activate appid hello`, `app-hosting start appid hello` |
| Stop / deactivate / uninstall | `app-hosting stop appid hello`, `app-hosting deactivate appid hello`, `app-hosting uninstall appid hello` |
| Upgrade or roll back an image (from DEPLOYED) | `app-hosting upgrade appid hello package usbflash1:hello-alpine-<ver>.tar` |
| Shell in the container | `app-hosting connect appid hello session` (`exit` to leave) |
| Status | `show app-hosting list`, `show app-hosting detail appid hello`, `show app-hosting utilization appid hello` |
| Make or remove a folder on the share | `mkdir usbflash1:iox_host_data_share/<d>` (one prompt); `rmdir …` asks **two** questions: a name, then `[confirm]` |

## 6. Constraints and gotchas

- **The share is noexec** on the switch, so code can't run from `/config`. The loader runs a copy in `/opt/code`. The image smoke test mounts a noexec share so this is caught locally.
- **Permissions on the share:**
  - The container's root user is remapped to host uid 1000000.
  - Folders and files created from IOS-XE (`bundles/`, `code.version`) are read-only to the container.
  - Files the container creates (`releases/`, `logs/`, `state/`) can only be deleted from inside the container.
- **Entrypoint quoting:** IOx wraps the image's start command in single quotes, so an inline `sh -c '…'` with its own quotes breaks. Always start from a script.
- **Networking:** the container's IP must be in the Gi0/0 subnet. From the container, the switch's management IP answers ping and TCP 443, but not TCP 22.
- **Licence:** app hosting needs `network-advantage addon dna-advantage`. The usage must be reported to Cisco offline.
- **`code.version` can't be swapped atomically:** IOS-XE `rename` won't overwrite a file. The loader (2.2+) ignores a pointer without a trailing newline, as left by a power cut during scp.
- **The switch clock resets after a power cut** (to about 4 min fast). Run `scripts/clock-sync.sh` after every power-on; the collector's receive time is the reliable timestamp.
- **Versions are never reused**, in either track. `build-code.sh` refuses to build a version that already has a bundle.
