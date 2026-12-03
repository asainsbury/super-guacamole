# Stability and logging

How the PoC behaves when things fail, how errors are logged, and what was measured. Tested on 2026-12-03 on the C9300X-12Y (IOS-XE 17.12.04), image 2.1 and then 2.2, code 1.0.1.

## 1. Where errors are logged

All logging lands in one place: the **laptop collector**.

```
 switch (IOS-XE syslog) ──┐  udp/5514, via Mgmt-vrf
                          ├──► laptop: scripts/syslog-collector.sh ──► lab-logs/syslog.log
 container (loader events)┘  udp/5514, SYSLOG_TARGET
```

| Source | What it logs | Where |
|---|---|---|
| IOS-XE syslog | IOx state changes (`%IM-6-START_MSG`, `STOP_MSG`, `ACTIVATE_MSG`), boot, config changes, logins | Laptop collector (live), `flash:/syslog/` (persistent), RAM buffer (`show logging`, 1 MB) |
| EEM applet `IOX-HELLO-WATCH` | `%HA_EM-3-LOG: … IOx app hello is not RUNNING` every 30 s while the app is down | Same as IOS-XE syslog |
| Container loader events (image 2.2+) | Starts (numbered: first, clean or **unclean**), clean stops, code activated, rejected or rolled back, worker or httpd restarts, probe OK↔FAIL changes, incomplete `code.version` | Laptop collector (live), `/config/logs/events.log` on the SSD (fsync'd per event), `loader.log` |
| Probe worker | Every probe cycle and every FAIL line | `/config/logs/probe.log` on the SSD; current results in `status.txt` |

The collector's first column is the **laptop's receive time**. That's the reliable timestamp for lining events up, because the switch clock isn't (see section 4).

### Event examples (collector)

```
2026-12-03T04:24:26Z 192.168.100.1  <187> %IOX-3-IOX_RESTARTABITLITY: … Stack is in N+1 mode, disabling sync for IOx restartability
2026-12-03T04:24:45Z 192.168.100.20 <12>  hello hello-loader: warning: unclean start #3: the previous run ended without a clean stop (power loss, switch crash or kill); image 2.2
2026-12-03T04:24:57Z 192.168.100.20 <12>  hello hello-loader: warning: probe switch-gw is FAIL
2026-12-03T04:25:31Z 192.168.100.20 <14>  hello hello-loader: info: probe switch-gw recovered (FAIL -> OK)
2026-12-03T04:19:09Z 192.168.100.1  <187> %HA_EM-3-LOG: IOX-HELLO-WATCH: IOx app hello is not RUNNING: hello  STOPPED
```

Severity in `<PRI>`: `<11>`/`<187>` error, `<12>`/`<188>` warning, `<14>`/`<190>` info. To see only problems:

```sh
grep -aE 'hello-loader: (warning|error)|HA_EM|%[A-Z_]+-[0-3]-' lab-logs/syslog.log
```

## 2. Setup

Once per lab session, from the laptop:

```sh
export SWITCH_PASS='<admin password>'
scripts/syslog-collector.sh start        # udp/5514 -> lab-logs/syslog.log
scripts/clock-sync.sh                    # switch clock := laptop UTC (needed after every power-on)
scripts/syslog-collector.sh follow       # watch live (Ctrl-C to stop watching)
```

One-time switch config, already applied and saved: [configs/switch-logging.cfg](../configs/switch-logging.cfg), applied with `scripts/switch-apply.sh configs/switch-logging.cfg`. It sets:

- `logging buffered 1048576`
- `logging persistent url flash:/syslog size 104857600 filesize 1048576`
- `logging host 192.168.100.10 vrf Mgmt-vrf transport udp port 5514`, sourced from Gi0/0
- the EEM watchdog `IOX-HELLO-WATCH`

The container's syslog target is `run-opts 2 "-e SYSLOG_TARGET=192.168.100.10:5514"` in [configs/app-hosting-hello.cfg](../configs/app-hosting-hello.cfg). If you change it, run `app-ctl.sh configure`, then `reapply`.

Other ways to read the logs:

```sh
scripts/code-ctl.sh logs 50                                   # loader.log + probe.log from the SSD
scripts/switch-get.sh usbflash1:iox_host_data_share/logs/events.log /tmp/events.log
scripts/switch-cmd.sh 'dir flash:/syslog'                     # persistent switch log files
curl http://192.168.100.20:8000/loader.txt                    # start=#N clean|unclean, syslog=…
```

## 3. Failure modes and recovery

| Failure | What recovers it | Measured time | How you see it |
|---|---|---|---|
| Probe worker or httpd dies | Loader restarts it | ≤ 10 s | `warning: worker … exited; restart #N` |
| New code fails to start | Loader rolls back and marks the version bad | about 15 s | `error: code X failed to start; rolled back to Y` |
| `code.version` cut short or empty (power cut during scp) | Loader ignores it and keeps the current code | — | `warning: code.version is incomplete` |
| Container main process exits | IOx restarts the container **with no syslog message** | about 45 s | EEM `not RUNNING` while down; loader `clean`/`unclean start #N` |
| App stopped from the CLI | Nothing: it was intended | — | `%IM-6-STOP_MSG`, EEM every 30 s |
| **Power cut** | IOx starts the app at boot (config is saved) | **about 3–3½ min** from power-on to probing | `unclean start #N`, `Last reload reason: PowerOn` |
| Switch hardware failure | Nothing on a single switch | — | Collector goes quiet |

## 4. Power-cut tests

The power cord was pulled for about 10 s and plugged back in. A laptop watcher polled ping, a TCP port on the switch and the container's `loader.txt` every 2 s.

| | Test 1 (image 2.1, before the changes) | Test 2 (image 2.2, with the changes) |
|---|---|---|
| Power off | 04:06:37 | 04:20:53 |
| Switch reachable (from power off, including ~10 s unplugged) | +3:15 (SSH) | +3:35 (ping), +3:40 (HTTPS) |
| Container probing | **10 s after SSH** | **15 s after HTTPS** |
| App config and state | Survived (startup config) | Survived |
| SSD share (bundles, pointer, releases, state) | Intact | Intact |
| Code resumed | 1.0.1, automatically | 1.0.1, automatically |
| Switch syslog from before the cut | **Lost** (RAM buffer only) | **Kept** in the laptop collector, up to the second of the cut. `flash:/syslog` kept all but the last ~2½ min (see below) |
| Container knows it was a power cut | No | **Yes**: `unclean start #3` warning, sent to the collector and in `events.log` |
| Container log loss | `probe.log` lost ~40 s, with a torn line | `events.log` lost nothing (fsync per event); `probe.log` lost nothing this time |
| Switch clock after boot | 249 s fast | **Back to 249 s fast**: `clock set` doesn't survive a power cut |

### Findings

- **Recovery needs no action.** The app is probing again about 3–3½ min after power returns, and the loader resumes the same code. The IOx `RUNNING` state comes 10–20 s after the switch is reachable.
- **The laptop collector is the complete record.** Persistent logging writes to flash in batches of at least 4096 bytes (`logging persistent batch` accepts 4096 and up), so the last ~4 KB of messages are always at risk. In test 2 that was about 2½ min of mostly SSH-login messages.
- **The switch clock can't hold the time we set.** After a power cut it comes back from the hardware clock, about 4 min fast. There's no `clock update-calendar` or `show calendar` on this platform, and no NTP source in the air-gapped lab. So run `scripts/clock-sync.sh` after every power-on, and trust the collector's receive time.
- **Expected noise at boot** (not errors):
  - `%IOX-3-IOX_RESTARTABITLITY … Stack is in N+1 mode`: IOx HA sync turning itself off on a single switch
  - an EEM `not RUNNING` line before IOx is up
  - `probe switch-gw is FAIL` → `recovered` within about 30 s, while the switch finishes coming up
  - `ERR:SMART OFFLINE test failed` (the SSD health-check message)
- **`code.version` can't be replaced atomically from IOS-XE.** `rename` refuses to overwrite (`%Error renaming … (File exists)`), so the loader only accepts a newline-terminated pointer instead. `code-ctl.sh activate` always writes the newline.

## 5. Operating rules that follow

1. Start the collector before any change or test, and keep it running during lab work.
2. Run `scripts/clock-sync.sh` after every switch boot.
3. After an unexpected outage, check `grep -a 'unclean start' lab-logs/syslog.log` and `show version | include Last reload`, then `scripts/code-ctl.sh status`.
4. Don't pull power during `ship-code.sh` or `ship-image.sh`. If it happens anyway, the sha256 check and the newline check keep the old code running. Re-run the ship afterwards.
5. A `not RUNNING` line from EEM that repeats for more than about a minute means the app didn't come back by itself. Run `scripts/app-ctl.sh start`.

## 6. Gaps

- No NTP source in the lab. A laptop NTP server would need root for UDP 123.
- The collector is a single plain file on the laptop, with no alerting. Fine for the PoC. For production, point `logging host` and `SYSLOG_TARGET` at the real syslog or SIEM.
- A non-zero container exit and an out-of-memory kill weren't tested.
- The EEM check runs every 30 s, so a restart that IOx completes in under 30 s could be missed by EEM. The loader's numbered start events still show it.
