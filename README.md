# super-guacamole

Container PoC on a Cisco Catalyst 9300X (C9300X-12Y, IOS-XE 17.12.04) using IOx app hosting. The container probes a list of endpoints (ping/tcp/http) and serves the results at `http://192.168.100.20:8000/status.txt`. Its endpoint list comes from git or the SSD and is reloaded without restarting.

**Start here:** [docs/operations.md](docs/operations.md) (runbook) · [docs/performance.md](docs/performance.md) (switch and container performance)

## Layout

| Path | What |
|---|---|
| `container/` | Image: Alpine 3.24.4 + busybox-extras + git; `start.sh`, `probe.sh` (endpoint prober), built-in default endpoints, `www/` |
| `app-config/endpoints.conf` | Endpoint list the container probes (git mode) |
| `scripts/build.sh` | Builds the image for linux/amd64, smoke-tests it, scans it with Trivy (fails on fixable vulnerabilities), exports `images/hello-alpine.tar` |
| `images/` | Built `docker save` tar (latest version) plus SHA-256 and MD5 checksums |
| `configs/base-config.txt` | Switch base config: management IP, SSH, SCP |
| `configs/app-hosting-hello.cfg` | App-hosting config for `hello` (IP, mount, env), applied by `app-ctl.sh configure` |
| `configs/c9300x-poc-running.txt` | Sanitised running config of the PoC switch with the container deployed |
| `scripts/ship.sh` | Upload the image to the SSD, check its MD5, install or upgrade the app |
| `scripts/app-ctl.sh` | Start, stop, status, reapply, configure, logs, probe, rollback, destroy |
| `scripts/push-config.sh` | scp the endpoint list to the SSD share |
| `scripts/serve-repo.sh` | Serve this repo over `git://` to the air-gapped lab |
| `scripts/switch-cmd.sh`, `app-exec.sh`, `switch-scp.sh`, `switch-get.sh` | Run switch commands, run container commands, copy files to and from the switch |
| `scripts/console-probe.sh` | Sends a line to the serial console and prints the reply |
| `docs/console-access.md` | Log of console setup and tests |
| `docs/deploy-guide.md` | First-time setup: SSD install, laptop connection, image upload, IOx deploy |
| `docs/operations.md` | Runbook: ship, patch, start/stop, load new endpoints, change settings, logs, rollback, destroy |
| `docs/performance.md` | Datasheet specs plus measured container, management and lifecycle performance |

## Build

```sh
scripts/build.sh
```

Needs Docker with the buildx plugin (Colima works on Apple silicon), Trivy and curl.
