# Lab observability stack (native, on the laptop)

This stack takes the switch container's probe results off the test lab and shows them in Grafana. It runs **natively on macOS**, with no Docker and no VM, because the laptop has only 8 GB of memory.

```
switch container (eth0, Mgmt-vrf)
   │ OTLP/HTTP JSON → 192.168.100.10:4318
   ▼
otelcol-contrib ──► lab-logs/obs/otel/metrics.jsonl   (complete record)
   │ Prometheus exporter, 127.0.0.1:9464
   ▼  scraped every 15 s (laptop clock stamps each sample)
Prometheus 127.0.0.1:9090 (7 days or 500 MB)
   ▼
Grafana 127.0.0.1:3000  → "Lab probes" dashboard (from this folder)
```

| Part | Version tested | From | Config |
|---|---|---|---|
| OTel Collector (contrib) | 0.166.0 | GitHub release, kept offline in `~/lab-images/otel/` | [otelcol.yaml](otelcol.yaml) |
| Prometheus | 3.16.0 | `brew install prometheus` | [prometheus.yml](prometheus.yml) |
| Grafana | 13.3.2 | `brew install grafana` | [grafana/](grafana/) |

## Use

```sh
scripts/obs-stack.sh start        # OTLP on 192.168.100.10 (lab cable in)
OTLP_LISTEN=127.0.0.1 scripts/obs-stack.sh start   # without the lab cable
scripts/obs-stack.sh test         # send one fake cycle, check it went all the way to Grafana
scripts/obs-stack.sh demo 5       # 5 min of fake probes; "trusted" fails for a minute midway
scripts/obs-stack.sh open         # Grafana in the browser (no login needed to view)
scripts/obs-stack.sh mem          # memory use of the three processes
scripts/obs-stack.sh stop
```

- **Only the OTLP port** listens on the lab address. Prometheus, Grafana and the collector's own ports are loopback only.
- **Grafana** opens the dashboard without a login, as a read-only viewer. The admin password is generated on the first start and saved in `lab-logs/obs/grafana/admin-password`.
- **Data and logs** go in `lab-logs/obs/`, which is git-ignored. Delete that folder to start fresh.

## Memory

Measured on the laptop on 2026-12-04 (`obs-stack.sh mem`), after a 4-minute demo with all six probes sending. **206 MB in total.** The first run, without `GOMEMLIMIT`, used 468 MB.

| Process | Memory (RSS) | What keeps it small |
|---|---|---|
| otelcol | 23 MB | `memory_limiter` (100 MiB), `GOMEMLIMIT=80MiB`, only the components used |
| prometheus | 22 MB | one target, a few dozen series, retention capped |
| grafana | 161 MB | `GOMEMLIMIT=120MiB`, no alerting, no plugins, no update checks |

## What the switch must send

The probe (code 1.1.0) posts OTLP/HTTP JSON to `http://192.168.100.10:4318/v1/metrics`. The fake data from `obs-stack.sh test` and `demo` has exactly that shape; see `send_probes` in [obs-stack.sh](../scripts/obs-stack.sh).

| OTLP metric | Unit | Prometheus name |
|---|---|---|
| `probe.up` (gauge, 0 or 1) | **none** | `probe_up` |
| `probe.duration` (gauge) | `ms` | `probe_duration_milliseconds` |

**Send `probe.up` with no unit.** A unit of `"1"` makes the exporter rename it to `probe_up_ratio`, and the dashboard won't find it.

Data-point attributes become labels: `segment`, `probe.name` → `probe_name`, `probe.type`, `probe.target`, `code.version`, `image.version`. The resource attribute `service.name` (`hello`) becomes `exported_job`.

A probe that stops reporting drops out after 3 minutes (`metric_expiration`). It then shows as a gap in the status timeline, and as "no data" on the segment tiles.

## Offline (air-gapped lab)

Fetch everything while the laptop has internet. Once it's installed, nothing needs the network.
- **Prometheus and Grafana:** `brew install prometheus grafana`.
- **Collector:** in `~/lab-images/otel/`:
  ```sh
  gh release download v0.166.0 -R open-telemetry/opentelemetry-collector-releases \
      -p 'otelcol-contrib_0.166.0_darwin_arm64.tar.gz' -p 'otelcol-contrib_0.166.0_darwin_arm64.tar.gz.sha256'
  shasum -a 256 otelcol-contrib_0.166.0_darwin_arm64.tar.gz   # compare with the .sha256 file (it holds the bare hash)
  mkdir -p bin && tar -xzf otelcol-contrib_0.166.0_darwin_arm64.tar.gz -C bin otelcol-contrib
  ```
  SHA-256 `b7d9e47c0a09572eebc314ddebcea8773608bd3910d06164c57eb46bbc09adad`.

## Tested (2026-12-04, on loopback, without the lab cable)

| Check | Result |
|---|---|
| OTLP POST to the collector | HTTP 200; batch written to `metrics.jsonl` |
| Prometheus targets `probes` and `otelcol` | both `up` |
| `sum by (segment) (probe_up)` | mgmt 2, trusted 2, untrust 2 |
| Demo with trusted failing for a minute | `min_over_time(probe_up{segment="trusted"}[10m])` = 0, then back to 1 |
| Every dashboard query (tiles, collector, points/min, timeline, duration, versions) | returns data |
| Not yet tested | the switch posting over `en5` to `192.168.100.10:4318` (needs the lab cable and code 1.1.0) |
