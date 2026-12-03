# super-guacamole

Container PoC on a Cisco Catalyst 9300X (C9300X-12Y, IOS-XE 17.12.04) using IOx app hosting.

## Layout

| Path | What |
|---|---|
| `container/` | Dockerfile and web content for the hello-world image (Alpine 3.24.4, BusyBox httpd on TCP 8000) |
| `scripts/build.sh` | Builds the image for linux/amd64, smoke-tests it, scans it with Trivy (fails on fixable vulnerabilities), exports `images/hello-alpine.tar` |
| `images/` | Built `docker save` tar plus SHA-256 and MD5 checksums |
| `configs/base-config.txt` | Switch base config: management IP, SSH, SCP |
| `configs/c9300x-poc-running.txt` | Sanitised running config of the PoC switch with the container deployed |
| `scripts/console-probe.sh` | Sends a line to the serial console and prints the reply |
| `docs/console-access.md` | Log of console setup and tests |
| `docs/deploy-guide.md` | SSD install, laptop connection, image upload, IOx deploy |

## Build

```sh
scripts/build.sh
```

Needs Docker with the buildx plugin (Colima works on Apple silicon), Trivy and curl.
