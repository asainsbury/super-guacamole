# Console access log: Catalyst 9300 over USB serial

A record of how console access to the PoC switch was set up and tested from a macOS laptop.

## Setup

| Item | Value |
|---|---|
| Laptop | macOS, USB-to-RJ45 (RS232) console cable |
| Serial device | `/dev/cu.usbserial-1110` |
| Switch port | RJ45 **CONSOLE** port (rear panel) |
| Line settings | 9600 baud, 8 data bits, no parity, 1 stop bit, no flow control |
| Switch model | C9300X-12Y |
| Serial number | FVH2851LB2H |
| Base MAC | 74:e2:e7:78:4c:80 |
| Memory | 16 GB RAM, ~11 GB flash |

## Connecting by hand

```sh
screen /dev/cu.usbserial-1110 9600
```

- Press Enter to get a prompt.
- To quit: **Ctrl-A**, then **K**, then **Y**.
- If the port is busy: `screen -ls`, then `screen -X -S <id> quit`.
- Only one program can use the port at a time.

To check without interacting, use the probe script:

```sh
scripts/console-probe.sh            # 9600, sends CR, prints reply
scripts/console-probe.sh 115200     # another speed
```

The probe script only holds the port for a few seconds. It fails with `Resource busy` while a `screen` session has the port open.

## Driving a screen session from another terminal

`screen -X` runs a screen command against a named session, whether it's attached or detached. Use this to send commands to the console, or read its output, without taking the port away from the session that has it open. Whatever you type this way also appears in that session's window.

```sh
screen -ls                                     # find the session id, e.g. 4477.ttys005...

# type into the session
screen -S 4477 -X stuff $'terminal length 0\r' # turn off --More-- paging first
screen -S 4477 -X stuff $'show version\r'      # "stuff" types text; \r = Enter

# read what is on screen
screen -S 4477 -X hardcopy -h /tmp/screen.txt  # visible screen plus scrollback (-h)

# or log everything from now on
screen -S 4477 -X logfile /tmp/session.log
screen -S 4477 -X logfile flush 1              # write to the file every second
screen -S 4477 -X log on
#   ... send commands with stuff ...
screen -S 4477 -X log off
```

## Reattaching, and freeing a busy port

Only one program can hold `/dev/cu.usbserial-1110` at a time. Closing the terminal window, or pressing Ctrl-A D, **detaches** a `screen` session. It doesn't close it, so the port stays open.

So if a new `screen /dev/cu.usbserial-1110 9600` fails with `Resource busy` or `Cannot open line`, an old session usually still has the port.

```sh
screen -ls                     # sessions: Attached / Detached / Dead
screen -r 4477                 # reattach to a detached session
screen -d -r 4477              # take over a session attached in another terminal

screen -X -S 4477 quit         # close the session; this releases the port
screen -wipe                   # clear sessions marked "Dead"

lsof /dev/cu.usbserial-1110    # anything else holding the port?
kill <PID>                     # close it (kill -9 <PID> if it won't go)
```

Inside a session: **Ctrl-A D** detaches and leaves it running; **Ctrl-A K** then **Y** closes it.

## What happened (2026-12-03)

### 1. First cable: noise, no switch

- Device: `/dev/cu.usbserial-A5069RR4` (FTDI-style adapter).
- Tried 9600, 19200, 38400, 57600 and 115200 baud.
- Every speed returned a constant stream of `0xFF` bytes plus our own CRs echoed.
- Getting the same junk at every speed means the problem was physical (pinout or port), not the speed setting.
- The cable was replaced.

### 2. Second cable: input echoed back, no CLI

- Device: `/dev/cu.usbserial-1110`.
- Everything sent (CR, `?`) came back word for word, with no Cisco output.
- With the RJ45 end unplugged there was no echo. So the cable was fine and the loop was at the switch end.
- Cause: the cable was in an **Ethernet port** (likely management Gi0/0), not CONSOLE.
  - A console cable's transmit and receive wires land on pins 3 and 6.
  - In an Ethernet port, pins 3 and 6 are joined through the port's transformer, so whatever is sent is reflected straight back.
- **Fix:** move the cable to the port labelled CONSOLE.

### 3. Console port: switch booting

- Right after the move there was silence: the switch was still booting.
- A speed scan picked up junk at 38400 and 57600, which is what 9600-baud text looks like when read at a higher speed.
- Listening at 9600 showed the end of the boot output:

```
Model Number                       : C9300X-12Y
System Serial Number               : FVH2851LB2H
No startup-config, starting autoinstall/pnp/ztp...
Autoinstall will terminate if any input is detected on console
         --- System Configuration Dialog ---
Would you like to enter the initial configuration dialog? [yes/no]:
%IOX-3-IOX_RESTARTABITLITY: R0/0: run_ioxn_caf: Stack is in N+1 mode, disabling sync for IOx restartability
```

- Result: **console access confirmed working.**
- The switch has no startup config (factory fresh).
- IOx is present.

### 4. Setup dialog skipped

- Answered `no` to the initial configuration dialog. This stops autoinstall, PnP and ZTP (automatic provisioning).
- IOS-XE then required an **enable secret** before giving a prompt:
  - 10–32 characters
  - at least one uppercase letter, one lowercase letter and one digit
  - must not contain "cisco"
- Entered the enable secret, then confirmed it. The secret is not recorded in this repo.
- At the save menu, chose **[2] Save this configuration to nvram and exit**, so it survives a reboot.
- The switch then showed `Switch>`. IOx was stopped once the setup dialog ended:
  `IOX DOWN COMPLETE`, `Guestshell destroyed`.

### 5. Port shared with an operator `screen` session

- The operator opened `screen /dev/cu.usbserial-1110 9600` while the probe script was running.
- With two programs reading one port, each got only some of the characters. That's why the save output came out jumbled.
- A second open of the port then failed with `Resource busy`.
- Instead of closing the operator's session, commands were sent through it from the laptop:

```sh
screen -ls                                         # find the session, e.g. 4477.ttys005...
screen -S 4477 -X stuff $'show clock\r'            # type into the session
screen -S 4477 -X hardcopy -h /path/screen.txt     # save what is on screen
screen -S 4477 -X logfile /path/session.log        # or log everything to a file
screen -S 4477 -X log on                           #   ... run commands ...
screen -S 4477 -X log off
```

- `enable` with the new secret worked (prompt `Switch#`).
- Turned off paging with `terminal length 0`.

### 6. Switch facts (`show version`, `show inventory`, `show file systems`)

| Item | Value |
|---|---|
| IOS-XE | **17.12.04** (Dublin), INSTALL mode, `flash:packages.conf` |
| ROMMON | 17.12.1r |
| Licence | network-essentials + dna-essentials |
| Ports | 8× 10G, 20× 25G, 2× 100G |
| PSU | PWR-C1-715WAC-P (A only) |
| Flash | `flash:` 11.3 GB, 9.4 GB free |
| SSD | **None**: `usbflash1:` doesn't exist, and `show inventory` lists no SSD |

`show platform software iox`: IOx (CAF), IOxman and Dockerd are **not running**. Libvirtd is running.

### 7. Management port connectivity

- The laptop's USB Ethernet adapter (`USB 10/100/1000 LAN`, en5) is cabled to the rear **management port Gi0/0**.
- The C9300X-12Y's front ports are all fibre (SFP), so Gi0/0 is the only copper data port.
- At first the laptop showed no link: Gi0/0 is `administratively down` on a fresh switch.
- Applied [`configs/base-config.txt`](../configs/base-config.txt) through the console session:
  - hostname `c9300x-poc`
  - Gi0/0 `192.168.100.1/24` in Mgmt-vrf, `no shutdown`
  - local user `admin` (same password as the enable secret, for the PoC)
  - 2048-bit RSA key, SSH v2, SCP server, SSH-only VTY lines with `login local`
  - `write memory`
- IOS-XE warned that `crypto key generate rsa modulus ... label ...` is a hidden command. The config file now uses the supported form, `crypto key generate rsa general-keys modulus 2048 label SSH-KEY`.
- Laptop: `networksetup -setmanual "USB 10/100/1000 LAN" 192.168.100.10 255.255.255.0`. This worked without sudo.
- Results:
  - `ping 192.168.100.1` works. The first packet is lost while the laptop learns the switch's address (ARP).
  - TCP 22 is open.
  - `ssh admin@192.168.100.1` with password login works (ran `show clock`).
- The switch clock isn't synced (`*` before the time, UTC). Set NTP or the clock later if log timestamps matter.

### 8. SSD installed and image uploaded

- Powered off the switch, fitted the SSD in the rear USB 3.0 slot, and powered back on. SSH was reachable about 2–3 minutes after power-on.
- `show inventory`: `NAME: "usbflash1", DESCR: "usbflash1-1"`, `PID: SSD-240G`, `SN: STP263110RJ`.
- `show file systems`: `usbflash1:` is 236 GB, with 224 GB free.
- `dir usbflash1:` lists only `lost+found`, which is what an ext filesystem creates. So the drive came pre-formatted, and **no format was needed**.
- Copied the image from the laptop:

```sh
scp -O images/hello-alpine.tar admin@192.168.100.1:usbflash1:hello-alpine.tar
```

  The 7 MB file took under a second.
- `verify /md5 usbflash1:hello-alpine.tar` returned `9471d8ed5ae19639b1c0ff5c662796ea`, which matches `images/hello-alpine.tar.md5`.
- `show iox-service`: CAF, IOxman and Dockerd are not running, because `iox` is not configured yet.
- `show inventory` also lists a GLC-TE (copper 1000BASE-T SFP) in `Twe1/0/12`.

### 9. IOx enabled, install blocked by licence

- Commands were run over SSH with [`scripts/switch-cmd.sh`](../scripts/switch-cmd.sh) (password in `SWITCH_PASS`).
- `show license summary`: `network-essentials` and `dna-essentials`, both IN USE.
- `configure terminal` / `iox` / `end`.
  - CAF, Dockerd and secure storage were Running within about 1 minute.
  - IOxman took a few more minutes. Until then, `show app-hosting ...` returns "process ... not responding".
- Log: `%IOX-3-IOX_DISK_MIGRATION: Migrating IOX from Bootflash to Harddisk`, then `IOX is ready`.
- `show app-hosting infra`:
  - IOX version 2.11.0.2
  - `App signature verification: disabled` (this is the default, so no change was needed)
  - CAF Health: Stable
  - working directory `/vol/usb1/iox` (the SSD)
  - AppGigabitEthernet1/0/1 and 1/0/2, both 10G internal
  - CPU quota 25% / 7400 units
- `app-hosting ?` in config mode lists `appid` and `signed-verification`. So the command to require signatures again is `app-hosting signed-verification`, and the `no` form turns it off.
- App config, now in the running config (not saved):

```
app-hosting appid hello
 app-vnic management guest-interface 0
  guest-ipaddress 192.168.100.20 netmask 255.255.255.0
 app-default-gateway 192.168.100.1 guest-interface 0
```

- `app-hosting install appid hello package usbflash1:hello-alpine.tar` **failed**:

```
%IOXCAF-6-INSTALL_MSG: ioxman: app-hosting: Failed to install hello:
  System license level expected: dna-advantage
  Cannot install app under current system license level
```

- Also logged: `%IOXN_APP-6-LICENCE_CHECK_INFO: Available license does not support NAT functionality`.
- **Blocker:** third-party app hosting needs a **DNA Advantage** licence, and so needs Network Advantage as the base. This switch has DNA Essentials. Changing the licence level is a licensing and compliance decision and needs a reload.

### 10. Licence level raised for lab testing

- The switch is air-gapped in a lab.
- Under Smart Licensing Using Policy, Network Advantage and DNA Advantage are not export-controlled. So they can be turned on without contacting Cisco, but the usage must be reported to Cisco later.

```
configure terminal
 license boot level network-advantage addon dna-advantage
end
write memory
reload
```

- After the reload, `show license summary` lists `network-advantage` and `dna-advantage`, both IN USE.
- The switch logs `%SMART_LIC-6-REPORTING_REQUIRED` (usage report acknowledgement due in about 89 days), and `%SMART_LIC-3-COMM_FAILED`, because it can't reach CSLU. Both are expected when air-gapped.
- Usage still counts against the organisation's Smart Account. For an offline report, run `license smart save usage all file flash:rum.txt`, upload it to the Smart Account, and import the acknowledgement back.
- To revert after testing:
  `license boot level network-essentials addon dna-essentials`, `write memory`, `reload`.

### 11. Boot message `ERR:SMART OFFLINE test failed`

Seen on the console on the first boot with the SSD fitted:

```
%IOSXEBOOT-4-SMART_LOG: (rp/0): INFO: Starting SMART daemon
%IOSXEBOOT-4-SMART_LOG: (rp/0): ERR:SMART OFFLINE test failed.:please do 'more crashinfo/tracelogs:smart_errors.log'.
```

- This is the **disk health check (S.M.A.R.T.) on the SSD**, not Smart Licensing.
- `more crashinfo:tracelogs/smart_errors.log` shows `smartctl 7.1` output for `/dev/usb11`:
  - model R9M2SH6Q240GQF72C, an M.2 SATA drive inside the SSD-240G enclosure
  - firmware FW1367
  - 14 power cycles, about 5 GB written
- The drive is healthy:
  - `SMART overall-health self-assessment test result: PASSED`
  - `No Errors Logged`
  - Reallocated sectors 0, uncorrectable 0, CRC errors 0
  - 28 °C
- Why it says "failed":
  - The boot check runs about 0.3 seconds after the SMART service starts.
  - At that point the drive reports `Offline data collection activity is in progress`, and `No self-tests have been logged`.
  - The drive's offline test takes about 96 seconds. A new drive has no completed test on record, so the check reports a failure.
  - **Conclusion: a false alarm caused by timing.**
- **Turning it off:**
  - There's no IOS-XE command for it.
  - The check runs in the early boot stage (`IOSXEBOOT`), before the running config is loaded, so config can't stop it, and no documented option was found.
  - It's best left on: it's the only health monitoring for the SSD.
  - If it persists on later boots with no completed self-test logged, raise it with Cisco TAC.

### 12. Container deployed and serving

- With the Advantage licence, `app-hosting install` worked:
  `hello installed successfully. Current state is DEPLOYED`.
  IOx accepted the OCI-layout `docker save` tar, so `ioxclient` wasn't needed.
- `activate` worked. It used the default profile: 1638 MB memory, 1480 CPU units (20%), 1 vCPU.
- **`start` failed**: `% Error: Failed to place hello in running state. Current state is: STOPPED`.
- Cause, seen in `show app-hosting detail appid hello`: IOx rewrites the image's start command and wraps it in single quotes, which broke the quotes already inside it.

```
Entry-point : /bin/sh -c 'echo 'Hello, World from Alpine on a Catalyst 9300X'; exec httpd ...'
```

  The shell ran only `echo Hello,` and exited.
- **Fix:** moved the startup into [`container/start.sh`](../container/start.sh) with `ENTRYPOINT ["/start.sh"]`. Then rebuilt the image (still 0 fixable vulnerabilities) and ran `deactivate`, `uninstall`, `delete /force usbflash1:hello-alpine.tar`, `scp`, `verify /md5`, `install`, `activate`, `start`.
- Result:
  - `hello started successfully. Current state is: RUNNING`
  - Entry-point `/start.sh`, IPv4 192.168.100.20 on `mgmt-bridge100`
- Test from the laptop:
  - `ping 192.168.100.20`: 0% loss, about 0.9 ms
  - `curl http://192.168.100.20:8000/` returned `HTTP/1.1 200 OK` with the "Hello, World" page

### 13. Performance, mounts, git config and the operational model

- Measured CPU, memory, disk and network inside the container. Results are in [performance.md](performance.md).
- `scripts/app-exec.sh` runs commands in the container through `app-hosting connect appid hello session`. It has to answer BusyBox ash's terminal query (`ESC[6n`), and it detects when each command ends with an end marker rather than the prompt.
- **Mounts:**
  - `run-opts 1 "-v /vol/usb1/iox_host_data_share:/config"` works. `usbflash1:iox_host_data_share/` on IOS-XE is `/config` in the container.
  - Files copied in with `scp` are visible straight away, and a changed page was served without a restart.
  - The container's root user is remapped to host uid 1000000, so folders created from IOS-XE show up as owned by `nobody` and are read-only to the container.
- **git:** the image now includes git. The laptop serves the repo with `git daemon`, and the container's clone onto the SSD share took 1.5 s.
- **v1.2–1.4: endpoint prober.**
  - The container probes `app-config/endpoints.conf` (ping, tcp, http) and serves the results at `:8000/status.txt`.
  - The config is re-read every cycle. A change by git commit was live in 14 s; a change by scp push was live in 23 s.
  - The probe log is written to the share so it can be copied off with `scp`.
- **Lifecycle tested:**
  - upgrade 1.1 → 1.2 → 1.3 → 1.4 (about 40 s each)
  - rollback to 1.3 and back (36 s)
  - stop 16 s, start 5 s
  - destroy 37 s, then a rebuild from scratch in 22 s
- `app-hosting move appid hello log to usbflash1:` exports IOx's own trace bundle (`ioxapplogs/*.bin.gz`), not the app's files.
- The container can't reach the switch's own SSH port (TCP 22), although ping and TCP 443 work.
- Old packages (1.0–1.2) were deleted from the SSD. 1.3 and 1.4 are kept. `write memory` was run.

### 14. git daemon removed; separate container and code tracks

- **Rolled back:** git mode, meaning the container pulling from `git daemon` on the laptop.
  - Stopped the daemon and removed git from the image.
  - Removed `run-opts 2` (the git environment variables).
  - Deleted the container's git checkout and the old scp-mode `endpoints.conf` from the share.
  - Removed the `www` test folder with `rmdir`. It asks two questions (a name, then `[confirm]`), and `switch-cmd.sh` needs an answer for each.
- **New model:**
  - The image (container track, 2.0+) is a runtime with a **code loader**.
  - Code and endpoints (code track, 1.0.0+) are a versioned bundle copied with `scp` to `iox_host_data_share/bundles/`, plus a `code.version` file naming the version to run.
  - The loader checks the bundle's SHA-256, unpacks it, swaps it in, health-checks it, and rolls back if it fails.
  - See [operations.md](operations.md).
- **Image 2.0 failed on the switch:** `last_event=code 1.0.0 rejected: worker exited within 5s`.
  - Running it by hand gave `/bin/sh: /config/releases/1.0.0/run.sh: Permission denied`.
  - `mount` showed `/dev/sdb1 on /config type ext4 (rw,…,nosuid,nodev,noexec,…)`: **the share is noexec**.
  - It passed locally because the local test share wasn't noexec.
- **Image 2.1 fixes it:**
  - The loader copies each release to `/opt/code/<ver>`, in the container's own filesystem, and runs it from there.
  - The smoke test now uses a noexec `/config`.
  - A bad mark now includes the image version, so 1.0.0 was retried automatically after the upgrade.
- **Results on the switch:**
  - image 2.0 → 2.1 upgrade resumed code 1.0.0
  - `ship-code.sh` 1.0.1: 16 s end to end, live 14 s after `code.version` changed
  - `code-ctl.sh rollback` to 1.0.0: 16 s; forward to 1.0.1: 14 s
- **Tested locally on the same image:**
  - a bundle with a bad checksum is rejected and the current code keeps running
  - a bundle whose `run.sh` exits is rolled back to the previous version
  - a killed worker is restarted
  - a container restart resumes the code
- Image builds failed with `DNS: transient error` after the laptop moved to another Wi-Fi network. `colima restart` fixed it.
- The SSD now holds only image 2.1. Code bundles 1.0.0 and 1.0.1 are in `bundles/`. `write memory` was run.
- Switch show commands, available features, the Docker version (19.03.13-ce) and CVEs are documented separately in [switch-capabilities.md](switch-capabilities.md).

### 15. Power-cut tests, error logging and image 2.2

- **Power-cut test 1 (image 2.1):**
  - The container came back on its own in about 3¼ min, on the same code.
  - The switch's syslog from before the cut was lost: it was in the RAM buffer only.
  - `probe.log` lost its last ~40 s and ended in a torn line.
  - The switch clock came back 249 s fast.
- **Changes:**
  - `configs/switch-logging.cfg`, applied with `scripts/switch-apply.sh` and saved:
    - persistent logging to `flash:/syslog`, and a 1 MB RAM buffer
    - remote syslog to the laptop on udp/5514 over Mgmt-vrf
    - the EEM watchdog `IOX-HELLO-WATCH`
  - `scripts/syslog-collector.sh` on the laptop writes to `lab-logs/syslog.log`.
  - `scripts/clock-sync.sh` sets the switch clock from the laptop.
  - Image 2.2:
    - loader events go to `events.log` (fsync'd) and to syslog, via `run-opts 2 "-e SYSLOG_TARGET=192.168.100.10:5514"`
    - numbered starts, flagged first, clean or unclean
    - probe OK↔FAIL events
    - a `code.version` without a trailing newline is ignored
- **Found along the way:**
  - IOS-XE `rename` won't overwrite an existing file (`File exists`).
  - There's no `clock update-calendar` command on this platform.
  - `logging persistent batch` can't go below 4096 bytes.
  - The EEM check logs `%HA_EM-3-LOG … not RUNNING` every 30 s while the app is stopped. Tested.
- **Power-cut test 2 (image 2.2):**
  - The container was probing again 15 s after the switch was reachable.
  - The container logged `unclean start #3` and sent it to the collector.
  - The collector kept the switch log right up to the cut.
  - `flash:/syslog` lost its last ~2½ min, because it writes in batches.
  - The clock was 249 s fast again, so it has to be set after every power-on.
- Full results: [stability-and-logging.md](stability-and-logging.md).

## Lessons

- Silence on the console doesn't mean the cable is broken: the switch may still be booting.
- Wait for the SYST LED to turn solid green.
- Your own input echoed back with no CLI output means you're in an Ethernet port, not CONSOLE.
- Junk at every speed points to a cable or pinout problem. Junk at only some speeds means the speed is wrong.
- If the USB mini-B console port on the front panel is connected, the RJ45 console is turned off.

## Next steps

- [x] Set the enable secret (saved to nvram).
- [x] `show version`: 17.12.04, new enough for app hosting.
- [x] `show inventory`: no SSD fitted.
- [x] Management port up, and SSH from the laptop to 192.168.100.1 working.
- [x] Install the SSD: SSD-240G, ext pre-formatted.
- [x] Upload `hello-alpine.tar` to `usbflash1:` (MD5 verified).
- [x] IOx enabled; app-hosting infra healthy on the SSD; signature verification already off.
- [x] Licence raised to Network/DNA Advantage for lab testing (usage to be reported offline).
- [x] Container `hello` RUNNING; `curl http://192.168.100.20:8000/` returns Hello, World.
- [ ] Report licence usage offline, or revert to Essentials after testing.
- [x] Container networking via the management port (192.168.100.20).
- [x] Build the PoC image for amd64, install and start it.
- [ ] Don't keep a single program holding the console port; use `screen -X` to share one session.
