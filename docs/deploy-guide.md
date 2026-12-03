# Deploying the hello-world container to the Catalyst 9300X

For day-to-day operation after setup, see [operations.md](operations.md).

> **Since image 2.0** the image is only a runtime. The probe code and endpoints are a separate code bundle. After step 6, ship the code with `scripts/build-code.sh && scripts/ship-code.sh`; until then, `loader.txt` reports `waiting for a code bundle`. Use `scripts/build-image.sh` and `scripts/ship-image.sh` in place of the older `build.sh` and `ship.sh`.

A step-by-step guide to running `images/hello-alpine.tar` on the PoC switch (C9300X-12Y, IOS-XE 17.12.04) from an SSD-120G, over the rear copper management port.

Commands marked **(verify)** were not found in the Cisco documents read for this guide. Check them on the switch with `?` before relying on them.

## 0. Before you start: known risks

| Risk | Why it matters | Check |
|---|---|---|
| **Licence** | **Confirmed enforced on 17.12.04:** install fails with `System license level expected: dna-advantage`. This switch has **dna-essentials**. | `show app-hosting infra` and `show license summary` after `iox`. If app hosting is refused, get a DNA Advantage licence and set `license boot level network-advantage addon dna-advantage` (needs a reload). |
| **SSD required** | Internal `flash:` only hosts Cisco-signed apps. Third-party containers must run from the rear USB 3.0 SSD (`usbflash1:`). | `show inventory`, `dir usbflash1:` |
| **Signature check** | Unsigned apps are refused while signature verification is on. | `show app-hosting infra`: `App signature verification: disabled` |
| **Tar format** | Docker 25+ writes `docker save` tars in OCI layout (with `manifest.json`). **Confirmed working on IOx 2.11.0.2 / 17.12.04.** | If install fails on another release, see Troubleshooting. |
| **Entrypoint quoting** | IOx rewrites the start command and wraps it in single quotes, which breaks commands that already contain quotes. | Start from a script (`ENTRYPOINT ["/start.sh"]`), never an inline `sh -c '...'` string. |
| **Not VRF-aware** | App hosting isn't VRF-aware. The container's IP must be in the **same subnet** as the management interface. | Addressing plan below |

## 1. Install the SSD

Source: Cisco Catalyst 9300 Hardware Installation Guide, "Installing a USB 3.0 SSD".

1. Use only a Cisco SSD (SSD-120G or SSD-240G). Non-Cisco USB drives are not supported.
2. Handle it with ESD precautions: wrist strap grounded to the chassis, and hold the drive by its body, not the connector. (This is general good practice; the Cisco page gives no ESD warning.)
3. Cisco's page gives no power-off requirement. Because this switch has no running config to lose, the most cautious option is to power off, insert the drive, then power on.
4. Remove the blank cover from the **USB 3.0 SSD slot on the rear panel** and keep it.
5. Insert the SSD with the **Cisco label upright** and push it firmly home.
6. Check the **SSD LED turns solid green**.
7. On the console, check the switch sees it:

```
show inventory | include usbflash
dir usbflash1:
show file systems | include usbflash
```

8. The SSD must be **ext4**. If `dir usbflash1:` fails or it isn't ext4, format it. **This erases the drive.**

```
format usbflash1: ?             ! (verify) see the filesystem options
format usbflash1: ext4          ! (verify)
```

**Removing the SSD later:** stop, deactivate and uninstall the apps first, then unmount it, and only then pull it out:

```
hw-module switch 1 usbflash1 ?          ! (verify)
hw-module switch 1 usbflash1 unmount    ! (verify)
```

## 2. Connect the laptop to the management port

The C9300X-12Y's front ports are all fibre (SFP). The only copper RJ45 data port is the rear **management port Gi0/0**, which is in `Mgmt-vrf`.

| Device | Address |
|---|---|
| Switch Gi0/0 | 192.168.100.1/24 |
| Laptop | 192.168.100.10/24 |
| Container `hello` | 192.168.100.20/24 (must be in the Gi0/0 subnet) |

Laptop (macOS):

```sh
networksetup -listallnetworkservices                 # find the wired / USB Ethernet service
networksetup -setmanual "<service>" 192.168.100.10 255.255.255.0
ifconfig | grep -B4 192.168.100.10                   # confirm
```

Undo later with `networksetup -setdhcp "<service>"`. On this laptop the service is `USB 10/100/1000 LAN` (en5). It worked without sudo.

## 3. Apply the switch base config (SSH + SCP)

Paste [`configs/base-config.txt`](../configs/base-config.txt) on the console, after replacing `<ADMIN-PASSWORD>`. It sets:
- the hostname and domain name
- a local `admin` user
- the Gi0/0 address in Mgmt-vrf
- an RSA key, SSH v2, the SCP server, and SSH-only VTY lines

Check it from the laptop:

```sh
ping -c3 192.168.100.1
ssh admin@192.168.100.1
```

## 4. Copy the image to the SSD

From the laptop (needs `ip scp server enable`):

```sh
scp -O images/hello-alpine.tar admin@192.168.100.1:usbflash1:hello-alpine.tar
```

`-O` uses the legacy SCP protocol, which IOS-XE expects. Newer OpenSSH uses SFTP by default.

Check the file on the switch:

```
dir usbflash1:
verify /md5 usbflash1:hello-alpine.tar
```

Compare the result with `images/hello-alpine.tar.md5`.

Alternatively, pull it from the switch end. This needs Remote Login (SSH) turned on in the Mac's settings:

```
copy scp://<mac-user>@192.168.100.10/<path>/images/hello-alpine.tar usbflash1:hello-alpine.tar vrf Mgmt-vrf
```

## 5. Enable IOx and configure the app

```
configure terminal
 iox
end
show iox-service                      ! wait until CAF / IOxman / Dockerd are Running (1-2 min)
show app-hosting infra                ! licence, signature verification, storage
```

Allow unsigned third-party apps:

```
configure terminal
 no app-hosting signed-verification    ! confirmed on 17.12.04; already the default there
end
show app-hosting infra | include signature
```

Configure the app, with networking via the management port:

```
configure terminal
 app-hosting appid hello
  app-vnic management guest-interface 0
   guest-ipaddress 192.168.100.20 netmask 255.255.255.0
  app-default-gateway 192.168.100.1 guest-interface 0
  app-resource docker
   run-opts 1 "--restart=unless-stopped"
 end
```

## 6. Install, activate, start

```
app-hosting install appid hello package usbflash1:hello-alpine.tar
show app-hosting list                 ! DEPLOYED
app-hosting activate appid hello
show app-hosting list                 ! ACTIVATED
app-hosting start appid hello
show app-hosting list                 ! RUNNING
show app-hosting detail appid hello
```

## 7. Test

From the laptop:

```sh
curl http://192.168.100.20:8000/
```

The page should say "Hello, World".

On the switch:

```
app-hosting connect appid hello session      ! shell inside the container; type exit to leave
show app-hosting detail appid hello
```

## 8. Change or remove

To change the app's config, stop and deactivate it, change the config, then activate and start it again.

To replace the image: `deactivate`, `uninstall`, `delete /force usbflash1:hello-alpine.tar`, copy the new tar, `verify /md5`, then `install`, `activate` and `start`.

```
app-hosting stop appid hello
app-hosting deactivate appid hello
app-hosting uninstall appid hello
```

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `start` fails: `Failed to place hello in running state`, state STOPPED | The container exited straight away. Check `Entry-point` in `show app-hosting detail appid hello` for broken quoting; use a start script. |
| `System license level expected: dna-advantage` | Set `license boot level network-advantage addon dna-advantage`, `write memory`, `reload`. |
| Boot shows `ERR:SMART OFFLINE test failed` | A disk health check on the SSD. Read `more crashinfo:tracelogs/smart_errors.log`. If overall health is `PASSED` with no errors logged, the check just ran before the drive's first self-test finished. See console-access.md §11. |
| `App signature validation is required` | Signature verification is still on, or the app isn't on the SSD. See step 5. |
| Install fails with an invalid package or format error | IOx doesn't accept the OCI-layout tar. Repackage with Cisco `ioxclient docker package hello-alpine:1.0 .` and install the resulting `package.tar`. |
| Activate fails on resources | Check `show app-hosting resource`, or add an `app-resource profile custom` with lower CPU/memory. |
| Can't reach 192.168.100.20 | The container IP must be in the Gi0/0 subnet. Check `show app-hosting detail` for the network status. |
| `scp` fails with `subsystem request failed` | Use `scp -O`, and check `ip scp server enable`. |

## Sources

- Cisco, [Installing a USB 3.0 SSD (C9300 HIG)](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/hardware/install/b_c9300_hig/Installing-USB-SSD.html)
- Cisco, [Programmability Configuration Guide 17.9.x: Application Hosting](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/prog/configuration/179/b_179_programmability_cg/m_179_prog_app_hosting.html)
- Cisco DevNet, [App Hosting: Getting Started](https://developer.cisco.com/docs/app-hosting/getting-started/)
- Cisco, [Application Hosting on Catalyst 9000 white paper](https://cisco.com/c/en/us/products/collateral/switches/catalyst-9300-series-switches/white-paper-c11-742415.html)
- Cisco Community, [Catalyst 9300 Docker application hosting](https://community.cisco.com/t5/edge-computing-infrastructure/catalyst-9300-docker-application-hosting/td-p/4784721)
