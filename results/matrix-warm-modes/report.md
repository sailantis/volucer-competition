# 4 endpoints, 8 arms, PHP 8.5

Every arm measured on the same four pages, one host, one harness. The pages are
not comparable with each other — they are four different amounts of work — so
each has its own tables below, and a number from one section says nothing
about the same arm in another.

| competition | route | what it measures |
|---|---|---|
| C1 — Echo | `/echo` | A constant handler through the full HTTP path. |
| C2 — Home | `/` | The landing page, rendered by a template, with no database access. |
| C6 — API Items | `/api/items-fast` | The ORM API request without row hydration: rows fetched as plain data, serialized as JSON. |
| C5 — HTML Items | `/items-fast` | The ORM page without row hydration: rows fetched as plain data, rendered by a template. |

Reading the sections together is the point of the run: a server whose
`/echo` is level with another's but whose `/api/items` is behind is losing
on the *work* rather than on the request, and a server that is behind on
`/echo` is paying for the request itself.
## C1 — Echo

`/echo` — A constant handler through the full HTTP path.

# Worker / opcache / concurrency matrix

Every arm on one host, through one harness, so a difference between two
rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-worker` | volucer worker (warm, pipe) |
| `volucer-unix` | volucer worker (warm, unix socket) |
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-external` | volucer external -> php-fpm (cold, unix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |

Rows: `/home/competition/matrix-warm-modes/matrix.tsv`. Memory: `/home/competition/matrix-warm-modes/memory.tsv`.

Every cell is the **median over the rounds**, with the min–max spread across
rounds in parentheses where there was more than one round. `p50` and `p99` are
each their own median across the rounds of that cell — not the percentile of
whichever round happened to have the median throughput.

`ch=N` marks the `children` axis, which only `volucer-prefork` has: there
`workers` counts listening sockets and `children` counts `php-cgi` processes
behind each, so `w=16 ch=4` is one master, four children, per socket. Every
other arm leaves it empty because it has no such setting.

**A `workers` column is not one quantity across arms, so do not read it
down as if it were.** It is spawned processes for `rr` and the `spawn_cgi`
arms, connections into somebody else's supervisor for `attach`, php-fpm's
`pm.max_children` for `fpm` and `external`, and **threads** — not
processes — for `frankenphp`, which is a single OS process at every
setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 68,670 (67,136–69,444) | 72,498 (70,574–73,767) | 69,553 (68,746–71,324) |
| volucer worker (warm, unix socket) | on | — | 53,611 (51,636–54,778) | 64,859 (63,726–65,540) | 64,884 (63,618–65,351) |
| volucer attach (warm, unix relay) | on | — | 59,949 (59,047–60,187) | 75,239 (74,943–76,367) | 78,451 (78,036–79,762) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 25,401 (25,324–26,235) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 31,686 (30,623–32,483) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30,651 (30,197–30,798) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 25,954 (25,485–26,302) | 30,465 (30,216–30,758) | 27,376 (26,321–27,689) |
| RoadRunner worker (warm, pipe) | on | — | 51,650 (51,459–52,375) | 67,837 (66,344–68,180) | 57,703 (57,528–58,320) |
| FrankenPHP worker (warm, embedded) | on | — | 62,428 (60,451–63,259) | 52,766 (51,846–54,002) | 48,365 (155–49,487) |
| nginx + php-fpm (cold, unix) | on | — | 32,990 (31,801–33,511) | 38,372 (37,663–38,766) | 35,309 (35,161–35,351) |

### rps at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 71,768 (69,185–74,042) | 88,781 (88,005–90,458) | 93,993 (92,151–95,632) |
| volucer worker (warm, unix socket) | on | — | 52,761 (51,227–54,160) | 72,510 (71,275–73,393) | 84,235 (83,135–85,477) |
| volucer attach (warm, unix relay) | on | — | 58,942 (57,521–59,742) | 85,314 (84,198–86,368) | 107,338 (105,208–108,858) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 25,915 (25,472–26,686) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 32,731 (32,516–33,003) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,126 (39,047–39,253) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 25,708 (25,161–26,404) | 32,591 (32,463–33,020) | 37,204 (35,705–37,478) |
| RoadRunner worker (warm, pipe) | on | — | 51,941 (51,367–52,494) | 69,168 (67,727–69,368) | 72,952 (72,357–74,163) |
| FrankenPHP worker (warm, embedded) | on | — | 69,027 (66,484–70,580) | 49,504 (48,942–49,525) | 42,772 (42,306–43,118) |
| nginx + php-fpm (cold, unix) | on | — | 33,714 (32,533–33,811) | 37,657 (37,254–38,027) | 41,486 (40,587–41,800) |

### rps at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 74,377 (70,807–78,285) | 97,369 (91,909–97,839) | 103,594 (102,699–105,108) |
| volucer worker (warm, unix socket) | on | — | 53,641 (51,859–56,412) | 73,125 (72,225–73,353) | 88,744 (87,478–89,077) |
| volucer attach (warm, unix relay) | on | — | 58,798 (58,512–59,774) | 86,237 (84,343–86,844) | 110,814 (109,523–111,270) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 26,345 (25,432–27,152) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 33,899 (32,722–34,454) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 40,061 (39,850–40,203) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 25,832 (25,278–26,035) | 32,590 (31,369–32,970) | 37,596 (36,665–37,653) |
| RoadRunner worker (warm, pipe) | on | — | 52,031 (51,494–52,487) | 69,226 (68,566–69,959) | 73,761 (72,494–74,494) |
| FrankenPHP worker (warm, embedded) | on | — | 73,458 (72,549–74,193) | 50,454 (44,997–51,128) | 44,952 (44,656–45,230) |
| nginx + php-fpm (cold, unix) | on | — | 33,016 (32,577–33,944) | 37,694 (37,497–38,276) | 40,791 (40,276–41,211) |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | 103,594 | 32 | — | on | 96 |
| volucer worker (warm, unix socket) | 88,744 | 32 | — | on | 96 |
| volucer attach (warm, unix relay) | 110,814 | 32 | — | on | 96 |
| volucer spawn_cgi children (cold, unix) | 26,345 | 1 | 8 | on | 96 |
| volucer spawn_cgi children (cold, unix) | 33,899 | 1 | 16 | on | 96 |
| volucer spawn_cgi children (cold, unix) | 40,061 | 1 | 32 | on | 96 |
| volucer external -> php-fpm (cold, unix) | 37,596 | 32 | — | on | 96 |
| RoadRunner worker (warm, pipe) | 73,761 | 32 | — | on | 96 |
| FrankenPHP worker (warm, embedded) | 73,458 | 8 | — | on | 96 |
| nginx + php-fpm (cold, unix) | 41,486 | 32 | — | on | 64 |

### Does another worker help? (concurrency 96, opcache on)

| arm | w=1 | w=8 | w=16 | w=32 | peak | change from w=1 |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | — | 74,377 | 97,369 | 103,594 | w=32 | — |
| volucer worker (warm, unix socket) | — | 53,641 | 73,125 | 88,744 | w=32 | — |
| volucer attach (warm, unix relay) | — | 58,798 | 86,237 | 110,814 | w=32 | — |
| volucer external -> php-fpm (cold, unix) | — | 25,832 | 32,590 | 37,596 | w=32 | — |
| RoadRunner worker (warm, pipe) | — | 52,031 | 69,226 | 73,761 | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 73,458 | 50,454 | 44,952 | w=8 | — |
| nginx + php-fpm (cold, unix) | — | 33,016 | 37,694 | 40,791 | w=32 | — |

## Latency, p50 (ms)

### p50 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 0.316 (0.313–0.327) | 0.294 (0.288–0.303) | 0.308 (0.299–0.312) |
| volucer worker (warm, unix socket) | on | — | 0.422 (0.411–0.438) | 0.339 (0.335–0.347) | 0.341 (0.338–0.347) |
| volucer attach (warm, unix relay) | on | — | 0.374 (0.372–0.382) | 0.291 (0.287–0.292) | 0.280 (0.278–0.283) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 0.910 (0.880–0.920) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 0.717 (0.700–0.741) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 0.736 (0.734–0.745) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 1.030 (1.010–1.040) | 0.747 (0.740–0.752) | 0.815 (0.807–0.847) |
| RoadRunner worker (warm, pipe) | on | — | 0.435 (0.429–0.437) | 0.307 (0.304–0.314) | 0.369 (0.364–0.370) |
| FrankenPHP worker (warm, embedded) | on | — | 0.311 (0.306–0.314) | 0.367 (0.359–0.373) | 0.388 (0.380–0.429) |
| nginx + php-fpm (cold, unix) | on | — | 0.708 (0.694–0.734) | 0.589 (0.583–0.602) | 0.619 (0.619–0.623) |

### p50 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 0.802 (0.776–0.838) | 0.619 (0.603–0.619) | 0.569 (0.556–0.581) |
| volucer worker (warm, unix socket) | on | — | 1.130 (1.100–1.160) | 0.786 (0.774–0.802) | 0.661 (0.654–0.668) |
| volucer attach (warm, unix relay) | on | — | 1.000 (0.990–1.030) | 0.663 (0.659–0.670) | 0.520 (0.516–0.525) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 2.280 (2.210–2.310) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1.800 (1.780–1.810) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.460 (1.460–1.470) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 3.270 (3.190–3.310) | 2.230 (2.200–2.250) | 1.580 (1.560–1.650) |
| RoadRunner worker (warm, pipe) | on | — | 1.100 (1.090–1.120) | 0.801 (0.799–0.821) | 0.703 (0.697–0.716) |
| FrankenPHP worker (warm, embedded) | on | — | 0.749 (0.734–0.758) | 1.110 (1.110–1.120) | 1.235 (1.220–1.250) |
| nginx + php-fpm (cold, unix) | on | — | 1.750 (1.750–1.820) | 1.560 (1.540–1.570) | 1.350 (1.340–1.380) |

### p50 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.260 (1.190–1.340) | 0.920 (0.910–0.970) | 0.837 (0.822–0.850) |
| volucer worker (warm, unix socket) | on | — | 1.790 (1.720–1.860) | 1.280 (1.280–1.290) | 1.030 (1.020–1.040) |
| volucer attach (warm, unix relay) | on | — | 1.630 (1.610–1.640) | 1.080 (1.070–1.090) | 0.817 (0.815–0.825) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 3.600 (3.500–3.730) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 2.810 (2.760–2.910) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.320 (2.320–2.340) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 4.670 (4.560–5.200) | 4.000 (3.940–4.120) | 2.920 (2.900–2.990) |
| RoadRunner worker (warm, pipe) | on | — | 1.760 (1.750–1.780) | 1.300 (1.280–1.310) | 1.160 (1.150–1.180) |
| FrankenPHP worker (warm, embedded) | on | — | 1.160 (1.150–1.170) | 1.770 (1.750–1.780) | 1.920 (1.910–1.930) |
| nginx + php-fpm (cold, unix) | on | — | 2.870 (2.790–2.920) | 2.510 (2.470–2.530) | 2.250 (2.230–2.280) |

## Latency, p99 (ms)

### p99 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.020 (0.990–1.030) | 1.040 (1.020–1.060) | 1.110 (1.070–1.170) |
| volucer worker (warm, unix socket) | on | — | 1.130 (1.130–1.180) | 0.930 (0.910–0.960) | 0.940 (0.920–0.950) |
| volucer attach (warm, unix relay) | on | — | 1.030 (1.020–1.040) | 0.815 (0.792–0.860) | 0.729 (0.713–0.776) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 2.130 (2.080–2.140) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1.540 (1.500–1.590) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.590 (1.560–1.590) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 1.960 (1.920–2.010) | 1.620 (1.610–1.640) | 1.890 (1.860–1.950) |
| RoadRunner worker (warm, pipe) | on | — | 1.040 (1.030–1.050) | 1.210 (1.180–1.230) | 1.220 (1.210–1.230) |
| FrankenPHP worker (warm, embedded) | on | — | 1.510 (1.490–1.520) | 2.380 (2.070–4.040) | 2.750 (2.590–3.250) |
| nginx + php-fpm (cold, unix) | on | — | 1.040 (1.020–1.110) | 1.250 (1.230–1.260) | 1.750 (1.740–1.770) |

### p99 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 3.040 (2.970–3.220) | 2.140 (2.110–2.210) | 2.170 (2.130–2.270) |
| volucer worker (warm, unix socket) | on | — | 3.900 (3.860–4.010) | 2.130 (2.120–2.130) | 1.870 (1.790–1.890) |
| volucer attach (warm, unix relay) | on | — | 3.580 (3.520–3.610) | 1.810 (1.790–1.880) | 1.360 (1.270–1.480) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 6.540 (6.460–6.650) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 4.150 (4.120–4.220) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.000 (2.980–3.050) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 5.090 (4.920–5.200) | 3.820 (3.780–3.850) | 3.590 (3.550–3.790) |
| RoadRunner worker (warm, pipe) | on | — | 1.960 (1.910–1.990) | 1.950 (1.930–1.980) | 3.130 (3.110–3.290) |
| FrankenPHP worker (warm, embedded) | on | — | 2.990 (2.940–420.890) | 3.730 (3.700–3.830) | 5.030 (4.970–5.140) |
| nginx + php-fpm (cold, unix) | on | — | 2.300 (2.240–2.380) | 2.260 (2.240–2.310) | 3.370 (3.360–3.410) |

### p99 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 5.180 (4.900–5.580) | 3.290 (3.250–3.440) | 3.070 (3.050–3.140) |
| volucer worker (warm, unix socket) | on | — | 6.690 (6.520–6.900) | 3.830 (3.820–3.860) | 2.620 (2.580–2.680) |
| volucer attach (warm, unix relay) | on | — | 6.170 (6.160–6.200) | 3.280 (3.230–3.320) | 2.060 (1.970–2.100) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 11.200 (10.770–11.560) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 7.230 (7.150–7.520) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.870 (4.850–4.900) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 8.110 (7.960–8.340) | 6.190 (6.140–6.390) | 5.240 (5.190–5.360) |
| RoadRunner worker (warm, pipe) | on | — | 3.020 (2.970–3.080) | 2.730 (2.720–2.790) | 3.670 (3.620–3.730) |
| FrankenPHP worker (warm, embedded) | on | — | 4.320 (4.240–4.360) | 5.320 (5.200–5.490) | 5.900 (5.860–5.930) |
| nginx + php-fpm (cold, unix) | on | — | 3.660 (3.510–3.700) | 3.320 (3.280–3.340) | 4.200 (4.120–4.220) |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 32

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -21.9% | -10.5% | -6.7% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -12.7% | +3.8% | +12.8% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -26.5% | -18.3% | -10.4% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -17.9% | -3.9% | +14.2% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 96

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -27.9% | -24.9% | -14.3% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -20.9% | -11.4% | +7.0% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**9 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=8) | 68,670 | 71,768 | 74,377 |
| volucer worker (warm, unix socket) (w=8) | 53,611 | 52,761 | 53,641 |
| RoadRunner worker (warm, pipe) (w=8) | 51,650 | 51,941 | 52,031 |

**10 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=8) | 59,949 | 58,942 | 58,798 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=8) | 25,401 | 25,915 | 26,345 |
| volucer external -> php-fpm (cold, unix) (w=8) | 25,954 | 25,708 | 25,832 |

**17 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=16) | 72,498 | 88,781 | 97,369 |
| volucer worker (warm, unix socket) (w=16) | 64,859 | 72,510 | 73,125 |
| RoadRunner worker (warm, pipe) (w=16) | 67,837 | 69,168 | 69,226 |

**18 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=16) | 75,239 | 85,314 | 86,237 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=16) | 31,686 | 32,731 | 33,899 |
| volucer external -> php-fpm (cold, unix) (w=16) | 30,465 | 32,591 | 32,590 |

**33 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=32) | 69,553 | 93,993 | 103,594 |
| volucer worker (warm, unix socket) (w=32) | 64,884 | 84,235 | 88,744 |
| RoadRunner worker (warm, pipe) (w=32) | 57,703 | 72,952 | 73,761 |

**34 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 78,451 | 107,338 | 110,814 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 30,651 | 39,126 | 40,061 |
| volucer external -> php-fpm (cold, unix) (w=32) | 27,376 | 37,204 | 37,596 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 210.0 | 466.7 | 23.3 |
| volucer worker (warm, pipe) | on | 16 | 17 | 375.3 | 907.3 | 22.1 |
| volucer worker (warm, pipe) | on | 32 | 33 | 618.5 | 1,683.4 | 18.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 202.9 | 459.6 | 22.5 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 347.2 | 874.2 | 20.4 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 593.7 | 1,653.5 | 18.0 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 64.1 | 282.6 | 6.4 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 71.4 | 449.0 | 4.0 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 81.2 | 710.7 | 2.4 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 60.4 | 296.9 | 6.0 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 64.5 | 454.0 | 3.6 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 65.9 | 632.7 | 1.9 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 58.6 | 302.2 | 5.9 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 67.9 | 531.2 | 3.8 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 83.4 | 988.9 | 2.5 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 247.2 | 501.2 | 27.5 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 413.3 | 944.4 | 24.3 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 741.9 | 1,831.0 | 22.5 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 125.2 | 125.2 | 125.2 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 141.6 | 141.6 | 141.6 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 159.2 | 159.2 | 159.2 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 51.2 | 311.1 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 60.4 | 540.1 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 77.2 | 1,002.9 | 2.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 210.0 | 32: 618.5 | 408.5 | 24 | 17.0 |
| volucer worker (warm, unix socket) | on | 8: 202.9 | 32: 593.7 | 390.8 | 24 | 16.3 |
| volucer attach (warm, unix relay) | on | 8: 64.1 | 32: 81.2 | 17.1 | 24 | 0.7 |
| volucer external -> php-fpm (cold, unix) | on | 8: 58.6 | 32: 83.4 | 24.8 | 24 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 8: 247.2 | 32: 741.9 | 494.7 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 125.2 | 32: 159.2 | 34.0 | 24 | 1.4 |
| nginx + php-fpm (cold, unix) | on | 8: 51.2 | 32: 77.2 | 26.0 | 24 | 1.1 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 216.5 | 473.1 | 24.1 |
| volucer worker (warm, pipe) | on | 16 | 17 | 387.3 | 920.9 | 22.8 |
| volucer worker (warm, pipe) | on | 32 | 33 | 715.2 | 1,805.3 | 21.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 209.5 | 466.4 | 23.3 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 376.4 | 909.2 | 22.1 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 699.0 | 1,788.9 | 21.2 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 66.2 | 272.7 | 6.6 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 79.8 | 484.2 | 4.4 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 99.1 | 879.5 | 2.9 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 67.6 | 303.7 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 74.1 | 527.1 | 4.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 94.1 | 976.9 | 2.8 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 66.3 | 310.7 | 6.6 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 74.5 | 538.7 | 4.1 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 94.5 | 1,001.0 | 2.8 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 251.3 | 505.3 | 27.9 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 418.2 | 949.7 | 24.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 745.7 | 1,835.4 | 22.6 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.8 | 130.8 | 130.8 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 150.0 | 150.0 | 150.0 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 173.5 | 173.5 | 173.5 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 52.2 | 312.7 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 61.6 | 541.9 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 79.4 | 1,005.3 | 2.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 216.5 | 32: 715.2 | 498.7 | 24 | 20.8 |
| volucer worker (warm, unix socket) | on | 8: 209.5 | 32: 699.0 | 489.5 | 24 | 20.4 |
| volucer attach (warm, unix relay) | on | 8: 66.2 | 32: 99.1 | 32.9 | 24 | 1.4 |
| volucer external -> php-fpm (cold, unix) | on | 8: 66.3 | 32: 94.5 | 28.2 | 24 | 1.2 |
| RoadRunner worker (warm, pipe) | on | 8: 251.3 | 32: 745.7 | 494.4 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 130.8 | 32: 173.5 | 42.7 | 24 | 1.8 |
| nginx + php-fpm (cold, unix) | on | 8: 52.2 | 32: 79.4 | 27.2 | 24 | 1.1 |

## Integrity checks

**1 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 32 | on | 64 | 4 | FAIL | 0 |


## C2 — Home

`/` — The landing page, rendered by a template, with no database access.

# Worker / opcache / concurrency matrix

Every arm on one host, through one harness, so a difference between two
rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-worker` | volucer worker (warm, pipe) |
| `volucer-unix` | volucer worker (warm, unix socket) |
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-external` | volucer external -> php-fpm (cold, unix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |

Rows: `/home/competition/matrix-warm-modes/matrix.tsv`. Memory: `/home/competition/matrix-warm-modes/memory.tsv`.

Every cell is the **median over the rounds**, with the min–max spread across
rounds in parentheses where there was more than one round. `p50` and `p99` are
each their own median across the rounds of that cell — not the percentile of
whichever round happened to have the median throughput.

`ch=N` marks the `children` axis, which only `volucer-prefork` has: there
`workers` counts listening sockets and `children` counts `php-cgi` processes
behind each, so `w=16 ch=4` is one master, four children, per socket. Every
other arm leaves it empty because it has no such setting.

**A `workers` column is not one quantity across arms, so do not read it
down as if it were.** It is spawned processes for `rr` and the `spawn_cgi`
arms, connections into somebody else's supervisor for `attach`, php-fpm's
`pm.max_children` for `fpm` and `external`, and **threads** — not
processes — for `frankenphp`, which is a single OS process at every
setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 60,926 (59,477–61,557) | 63,214 (62,389–64,207) | 61,127 (59,815–62,966) |
| volucer worker (warm, unix socket) | on | — | 46,890 (42,163–50,240) | 55,208 (54,885–55,572) | 54,417 (53,831–55,064) |
| volucer attach (warm, unix relay) | on | — | 50,078 (49,271–51,632) | 65,678 (64,222–65,934) | 68,949 (68,102–69,350) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 20,195 (19,588–20,681) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 24,617 (24,582–24,848) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 23,653 (23,565–23,671) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 20,827 (20,517–21,095) | 24,375 (23,920–24,962) | 21,702 (21,205–21,757) |
| RoadRunner worker (warm, pipe) | on | — | 43,104 (42,781–43,419) | 54,532 (53,684–55,121) | 46,197 (45,639–46,814) |
| FrankenPHP worker (warm, embedded) | on | — | 29,462 (28,623–29,637) | 24,340 (24,228–24,500) | 21,120 (17,765–21,483) |
| nginx + php-fpm (cold, unix) | on | — | 23,011 (22,413–23,555) | 27,422 (27,299–27,590) | 26,233 (26,048–26,305) |

### rps at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 62,723 (58,407–63,011) | 76,748 (75,676–77,964) | 79,534 (76,013–79,661) |
| volucer worker (warm, unix socket) | on | — | 46,780 (45,299–49,344) | 61,449 (60,253–62,373) | 72,078 (70,519–72,500) |
| volucer attach (warm, unix relay) | on | — | 50,801 (50,075–53,297) | 72,808 (72,031–73,582) | 91,931 (91,430–94,145) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 20,920 (20,097–21,375) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 26,638 (26,137–26,963) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30,142 (29,997–30,447) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 20,856 (20,388–21,223) | 25,512 (24,563–25,872) | 28,892 (28,277–29,023) |
| RoadRunner worker (warm, pipe) | on | — | 43,769 (43,365–44,136) | 54,857 (53,923–55,268) | 57,222 (56,928–57,488) |
| FrankenPHP worker (warm, embedded) | on | — | 30,047 (29,276–30,564) | 25,370 (8,495–25,649) | 24,224 (23,695–24,518) |
| nginx + php-fpm (cold, unix) | on | — | 23,089 (22,210–23,755) | 26,921 (26,802–27,073) | 30,219 (29,701–30,524) |

### rps at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 65,077 (61,256–66,540) | 84,900 (82,889–86,757) | 86,094 (85,072–88,156) |
| volucer worker (warm, unix socket) | on | — | 47,332 (46,066–49,066) | 62,277 (61,030–62,877) | 75,526 (74,721–75,928) |
| volucer attach (warm, unix relay) | on | — | 51,834 (50,589–53,447) | 74,002 (72,870–75,052) | 96,858 (95,460–97,644) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 20,837 (20,551–21,249) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 26,989 (26,724–27,308) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30,807 (30,567–30,969) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 20,811 (20,054–21,038) | 25,666 (24,699–25,772) | 28,893 (28,420–29,203) |
| RoadRunner worker (warm, pipe) | on | — | 43,601 (43,440–44,194) | 54,365 (53,075–54,480) | 56,905 (56,204–57,184) |
| FrankenPHP worker (warm, embedded) | on | — | 30,671 (29,968–31,050) | 25,694 (25,176–26,103) | 24,347 (8,886–24,738) |
| nginx + php-fpm (cold, unix) | on | — | 22,972 (22,129–23,586) | 26,765 (26,482–26,900) | 30,180 (30,117–30,697) |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | 86,094 | 32 | — | on | 96 |
| volucer worker (warm, unix socket) | 75,526 | 32 | — | on | 96 |
| volucer attach (warm, unix relay) | 96,858 | 32 | — | on | 96 |
| volucer spawn_cgi children (cold, unix) | 20,920 | 1 | 8 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 26,989 | 1 | 16 | on | 96 |
| volucer spawn_cgi children (cold, unix) | 30,807 | 1 | 32 | on | 96 |
| volucer external -> php-fpm (cold, unix) | 28,893 | 32 | — | on | 96 |
| RoadRunner worker (warm, pipe) | 57,222 | 32 | — | on | 64 |
| FrankenPHP worker (warm, embedded) | 30,671 | 8 | — | on | 96 |
| nginx + php-fpm (cold, unix) | 30,219 | 32 | — | on | 64 |

### Does another worker help? (concurrency 96, opcache on)

| arm | w=1 | w=8 | w=16 | w=32 | peak | change from w=1 |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | — | 65,077 | 84,900 | 86,094 | w=32 | — |
| volucer worker (warm, unix socket) | — | 47,332 | 62,277 | 75,526 | w=32 | — |
| volucer attach (warm, unix relay) | — | 51,834 | 74,002 | 96,858 | w=32 | — |
| volucer external -> php-fpm (cold, unix) | — | 20,811 | 25,666 | 28,893 | w=32 | — |
| RoadRunner worker (warm, pipe) | — | 43,601 | 54,365 | 56,905 | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 30,671 | 25,694 | 24,347 | w=8 | — |
| nginx + php-fpm (cold, unix) | — | 22,972 | 26,765 | 30,180 | w=32 | — |

## Latency, p50 (ms)

### p50 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 0.360 (0.356–0.369) | 0.339 (0.334–0.344) | 0.353 (0.340–0.360) |
| volucer worker (warm, unix socket) | on | — | 0.480 (0.439–0.543) | 0.400 (0.398–0.404) | 0.409 (0.402–0.415) |
| volucer attach (warm, unix relay) | on | — | 0.452 (0.437–0.462) | 0.338 (0.336–0.341) | 0.326 (0.323–0.327) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1.130 (1.110–1.180) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 0.930 (0.920–0.930) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 0.950 (0.950–0.960) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 1.280 (1.260–1.300) | 0.940 (0.920–0.960) | 1.030 (1.020–1.050) |
| RoadRunner worker (warm, pipe) | on | — | 0.509 (0.507–0.515) | 0.377 (0.372–0.384) | 0.456 (0.450–0.461) |
| FrankenPHP worker (warm, embedded) | on | — | 0.697 (0.693–0.721) | 0.828 (0.820–0.832) | 1.040 (1.030–1.050) |
| nginx + php-fpm (cold, unix) | on | — | 1.010 (0.990–1.050) | 0.829 (0.824–0.833) | 0.836 (0.830–0.841) |

### p50 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 0.920 (0.910–1.000) | 0.721 (0.709–0.733) | 0.676 (0.676–0.713) |
| volucer worker (warm, unix socket) | on | — | 1.270 (1.200–1.310) | 0.930 (0.920–0.950) | 0.778 (0.773–0.793) |
| volucer attach (warm, unix relay) | on | — | 1.170 (1.110–1.180) | 0.777 (0.767–0.783) | 0.606 (0.596–0.612) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 2.810 (2.770–2.910) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 2.200 (2.180–2.250) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.910 (1.910–1.920) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 3.920 (3.650–3.960) | 2.930 (2.920–3.030) | 2.050 (2.040–2.110) |
| RoadRunner worker (warm, pipe) | on | — | 1.290 (1.280–1.300) | 1.010 (1.000–1.020) | 0.910 (0.900–0.910) |
| FrankenPHP worker (warm, embedded) | on | — | 1.840 (1.800–1.880) | 2.140 (2.100–2.160) | 2.220 (2.190–2.270) |
| nginx + php-fpm (cold, unix) | on | — | 2.560 (2.490–2.660) | 2.190 (2.170–2.200) | 1.870 (1.860–1.900) |

### p50 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.460 (1.410–1.560) | 1.060 (1.030–1.080) | 1.010 (0.990–1.030) |
| volucer worker (warm, unix socket) | on | — | 2.040 (1.960–2.100) | 1.500 (1.490–1.540) | 1.210 (1.190–1.220) |
| volucer attach (warm, unix relay) | on | — | 1.860 (1.800–1.900) | 1.250 (1.240–1.260) | 0.940 (0.930–0.950) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 4.560 (4.470–4.600) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 3.520 (3.480–3.560) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.050 (3.020–3.050) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 5.160 (5.030–5.370) | 5.210 (5.190–5.350) | 3.910 (3.840–3.980) |
| RoadRunner worker (warm, pipe) | on | — | 2.080 (2.050–2.090) | 1.640 (1.630–1.680) | 1.520 (1.500–1.530) |
| FrankenPHP worker (warm, embedded) | on | — | 2.930 (2.900–3.010) | 3.470 (3.430–3.560) | 3.560 (3.530–3.620) |
| nginx + php-fpm (cold, unix) | on | — | 4.120 (4.030–4.310) | 3.540 (3.520–3.580) | 3.070 (3.020–3.080) |

## Latency, p99 (ms)

### p99 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.090 (1.090–1.110) | 1.150 (1.120–1.160) | 1.150 (1.130–1.210) |
| volucer worker (warm, unix socket) | on | — | 1.370 (1.300–1.770) | 1.050 (1.050–1.130) | 1.050 (1.030–1.090) |
| volucer attach (warm, unix relay) | on | — | 1.220 (1.200–1.220) | 0.880 (0.848–0.940) | 0.769 (0.745–0.806) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 2.740 (2.680–2.810) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1.930 (1.920–1.940) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.030 (2.020–2.050) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 2.480 (2.440–2.510) | 1.970 (1.910–2.060) | 2.330 (2.320–2.380) |
| RoadRunner worker (warm, pipe) | on | — | 1.260 (1.250–1.270) | 1.510 (1.500–1.520) | 1.550 (1.540–1.580) |
| FrankenPHP worker (warm, embedded) | on | — | 2.280 (2.260–2.310) | 4.045 (4.000–4.120) | 4.610 (4.560–4.650) |
| nginx + php-fpm (cold, unix) | on | — | 1.430 (1.400–1.480) | 1.630 (1.620–1.650) | 2.230 (2.210–2.300) |

### p99 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 3.560 (3.500–3.940) | 2.440 (2.390–2.500) | 2.490 (2.390–2.550) |
| volucer worker (warm, unix socket) | on | — | 4.470 (4.290–4.560) | 2.500 (2.470–2.530) | 2.090 (1.990–2.130) |
| volucer attach (warm, unix relay) | on | — | 4.140 (4.000–4.200) | 2.130 (2.120–2.190) | 1.560 (1.490–1.650) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 8.150 (8.080–8.520) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 5.160 (5.140–5.270) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.740 (3.740–3.760) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 6.420 (6.260–6.540) | 4.640 (4.520–4.850) | 4.260 (4.230–4.380) |
| RoadRunner worker (warm, pipe) | on | — | 2.290 (2.280–2.310) | 2.360 (2.330–2.400) | 3.600 (3.590–3.670) |
| FrankenPHP worker (warm, embedded) | on | — | 3.910 (3.860–3.990) | 5.410 (5.360–5.540) | 8.905 (8.750–8.940) |
| nginx + php-fpm (cold, unix) | on | — | 3.270 (3.180–3.400) | 3.110 (3.080–3.110) | 3.950 (3.880–4.010) |

### p99 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 6.020 (5.770–6.490) | 3.680 (3.630–3.780) | 3.520 (3.440–3.560) |
| volucer worker (warm, unix socket) | on | — | 7.610 (7.450–7.840) | 4.390 (4.380–4.500) | 3.030 (2.990–3.070) |
| volucer attach (warm, unix relay) | on | — | 7.060 (6.960–7.210) | 3.750 (3.720–3.790) | 2.310 (2.260–2.400) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 13.970 (13.530–14.020) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 9.180 (9.060–9.300) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.210 (6.200–6.260) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 10.250 (10.040–10.720) | 7.410 (7.390–7.750) | 6.510 (6.460–6.610) |
| RoadRunner worker (warm, pipe) | on | — | 3.470 (3.470–3.540) | 3.400 (3.380–3.480) | 4.430 (4.430–4.530) |
| FrankenPHP worker (warm, embedded) | on | — | 5.280 (5.250–5.490) | 6.930 (6.810–7.020) | 10.160 (10.030–10.240) |
| nginx + php-fpm (cold, unix) | on | — | 5.320 (5.030–5.440) | 4.620 (4.550–4.650) | 5.110 (5.060–5.160) |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 32

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -23.0% | -12.7% | -11.0% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -17.8% | +3.9% | +12.8% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -25.4% | -19.9% | -9.4% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -19.0% | -5.1% | +15.6% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 96

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -27.3% | -26.6% | -12.3% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -20.3% | -12.8% | +12.5% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**9 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=8) | 60,926 | 62,723 | 65,077 |
| volucer worker (warm, unix socket) (w=8) | 46,890 | 46,780 | 47,332 |
| RoadRunner worker (warm, pipe) (w=8) | 43,104 | 43,769 | 43,601 |

**10 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=8) | 50,078 | 50,801 | 51,834 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=8) | 20,195 | 20,920 | 20,837 |
| volucer external -> php-fpm (cold, unix) (w=8) | 20,827 | 20,856 | 20,811 |

**17 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=16) | 63,214 | 76,748 | 84,900 |
| volucer worker (warm, unix socket) (w=16) | 55,208 | 61,449 | 62,277 |
| RoadRunner worker (warm, pipe) (w=16) | 54,532 | 54,857 | 54,365 |

**18 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=16) | 65,678 | 72,808 | 74,002 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=16) | 24,617 | 26,638 | 26,989 |
| volucer external -> php-fpm (cold, unix) (w=16) | 24,375 | 25,512 | 25,666 |

**33 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=32) | 61,127 | 79,534 | 86,094 |
| volucer worker (warm, unix socket) (w=32) | 54,417 | 72,078 | 75,526 |
| RoadRunner worker (warm, pipe) (w=32) | 46,197 | 57,222 | 56,905 |

**34 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 68,949 | 91,931 | 96,858 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 23,653 | 30,142 | 30,807 |
| volucer external -> php-fpm (cold, unix) (w=32) | 21,702 | 28,892 | 28,893 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 210.0 | 466.7 | 23.3 |
| volucer worker (warm, pipe) | on | 16 | 17 | 375.3 | 907.3 | 22.1 |
| volucer worker (warm, pipe) | on | 32 | 33 | 618.5 | 1,683.4 | 18.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 202.9 | 459.6 | 22.5 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 347.2 | 874.2 | 20.4 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 593.7 | 1,653.5 | 18.0 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 64.1 | 282.6 | 6.4 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 71.4 | 449.0 | 4.0 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 81.2 | 710.7 | 2.4 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 60.4 | 296.9 | 6.0 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 64.5 | 454.0 | 3.6 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 65.9 | 632.7 | 1.9 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 58.6 | 302.2 | 5.9 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 67.9 | 531.2 | 3.8 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 83.4 | 988.9 | 2.5 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 247.2 | 501.2 | 27.5 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 413.3 | 944.4 | 24.3 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 741.9 | 1,831.0 | 22.5 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 125.2 | 125.2 | 125.2 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 141.6 | 141.6 | 141.6 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 159.2 | 159.2 | 159.2 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 51.2 | 311.1 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 60.4 | 540.1 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 77.2 | 1,002.9 | 2.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 210.0 | 32: 618.5 | 408.5 | 24 | 17.0 |
| volucer worker (warm, unix socket) | on | 8: 202.9 | 32: 593.7 | 390.8 | 24 | 16.3 |
| volucer attach (warm, unix relay) | on | 8: 64.1 | 32: 81.2 | 17.1 | 24 | 0.7 |
| volucer external -> php-fpm (cold, unix) | on | 8: 58.6 | 32: 83.4 | 24.8 | 24 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 8: 247.2 | 32: 741.9 | 494.7 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 125.2 | 32: 159.2 | 34.0 | 24 | 1.4 |
| nginx + php-fpm (cold, unix) | on | 8: 51.2 | 32: 77.2 | 26.0 | 24 | 1.1 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 216.5 | 473.1 | 24.1 |
| volucer worker (warm, pipe) | on | 16 | 17 | 387.3 | 920.9 | 22.8 |
| volucer worker (warm, pipe) | on | 32 | 33 | 715.2 | 1,805.3 | 21.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 209.5 | 466.4 | 23.3 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 376.4 | 909.2 | 22.1 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 699.0 | 1,788.9 | 21.2 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 66.2 | 272.7 | 6.6 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 79.8 | 484.2 | 4.4 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 99.1 | 879.5 | 2.9 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 67.6 | 303.7 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 74.1 | 527.1 | 4.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 94.1 | 976.9 | 2.8 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 66.3 | 310.7 | 6.6 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 74.5 | 538.7 | 4.1 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 94.5 | 1,001.0 | 2.8 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 251.3 | 505.3 | 27.9 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 418.2 | 949.7 | 24.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 745.7 | 1,835.4 | 22.6 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.8 | 130.8 | 130.8 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 150.0 | 150.0 | 150.0 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 173.5 | 173.5 | 173.5 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 52.2 | 312.7 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 61.6 | 541.9 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 79.4 | 1,005.3 | 2.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 216.5 | 32: 715.2 | 498.7 | 24 | 20.8 |
| volucer worker (warm, unix socket) | on | 8: 209.5 | 32: 699.0 | 489.5 | 24 | 20.4 |
| volucer attach (warm, unix relay) | on | 8: 66.2 | 32: 99.1 | 32.9 | 24 | 1.4 |
| volucer external -> php-fpm (cold, unix) | on | 8: 66.3 | 32: 94.5 | 28.2 | 24 | 1.2 |
| RoadRunner worker (warm, pipe) | on | 8: 251.3 | 32: 745.7 | 494.4 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 130.8 | 32: 173.5 | 42.7 | 24 | 1.8 |
| nginx + php-fpm (cold, unix) | on | 8: 52.2 | 32: 79.4 | 27.2 | 24 | 1.1 |

## Integrity checks

**4 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 16 | on | 32 | 5 | FAIL | 0 |
| frankenphp | 16 | on | 64 | 5 | 8494.97 | 1 |
| frankenphp | 32 | on | 64 | 1 | FAIL | 0 |
| frankenphp | 32 | on | 96 | 1 | 8886.04 | 1 |


## C6 — API Items

`/api/items-fast` — The ORM API request without row hydration: rows fetched as plain data, serialized as JSON.

# Worker / opcache / concurrency matrix

Every arm on one host, through one harness, so a difference between two
rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-worker` | volucer worker (warm, pipe) |
| `volucer-unix` | volucer worker (warm, unix socket) |
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-external` | volucer external -> php-fpm (cold, unix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |

Rows: `/home/competition/matrix-warm-modes/matrix.tsv`. Memory: `/home/competition/matrix-warm-modes/memory.tsv`.

Every cell is the **median over the rounds**, with the min–max spread across
rounds in parentheses where there was more than one round. `p50` and `p99` are
each their own median across the rounds of that cell — not the percentile of
whichever round happened to have the median throughput.

`ch=N` marks the `children` axis, which only `volucer-prefork` has: there
`workers` counts listening sockets and `children` counts `php-cgi` processes
behind each, so `w=16 ch=4` is one master, four children, per socket. Every
other arm leaves it empty because it has no such setting.

**A `workers` column is not one quantity across arms, so do not read it
down as if it were.** It is spawned processes for `rr` and the `spawn_cgi`
arms, connections into somebody else's supervisor for `attach`, php-fpm's
`pm.max_children` for `fpm` and `external`, and **threads** — not
processes — for `frankenphp`, which is a single OS process at every
setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 47,453 (46,856–50,090) | 50,585 (49,479–51,159) | 46,828 (45,904–47,654) |
| volucer worker (warm, unix socket) | on | — | 36,930 (36,051–39,060) | 43,522 (43,002–43,927) | 41,435 (40,979–42,544) |
| volucer attach (warm, unix relay) | on | — | 39,806 (38,813–43,119) | 50,505 (49,997–51,348) | 53,338 (52,063–53,503) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 9,389 (9,218–9,454) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 12,495 (12,295–12,627) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12,529 (12,395–12,697) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 9,350 (9,059–9,441) | 12,412 (12,129–12,598) | 11,834 (11,581–11,944) |
| RoadRunner worker (warm, pipe) | on | — | 37,413 (36,808–37,943) | 44,956 (44,613–45,905) | 38,073 (37,730–38,534) |
| FrankenPHP worker (warm, embedded) | on | — | 52,083 (50,895–52,306) | 40,347 (39,882–40,569) | 38,775 (26,672–39,421) |
| nginx + php-fpm (cold, unix) | on | — | 9,499 (9,385–9,723) | 12,864 (12,718–12,905) | 13,332 (13,225–13,455) |

### rps at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 48,590 (47,650–50,796) | 59,236 (58,476–60,281) | 58,836 (58,056–59,313) |
| volucer worker (warm, unix socket) | on | — | 38,189 (37,617–40,996) | 46,477 (45,123–48,742) | 52,507 (51,181–52,765) |
| volucer attach (warm, unix relay) | on | — | 42,526 (40,660–44,843) | 55,119 (54,220–56,058) | 68,346 (66,651–69,394) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 9,371 (9,142–9,445) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 12,683 (12,488–12,809) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 15,413 (15,057–15,520) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 9,387 (9,147–9,434) | 12,527 (12,224–12,746) | 14,522 (14,251–14,748) |
| RoadRunner worker (warm, pipe) | on | — | 37,761 (37,295–38,190) | 45,405 (44,997–45,990) | 45,431 (45,004–45,696) |
| FrankenPHP worker (warm, embedded) | on | — | 58,613 (57,484–59,497) | 39,443 (38,987–39,944) | 31,944 (31,848–32,257) |
| nginx + php-fpm (cold, unix) | on | — | 9,465 (9,436–9,738) | 12,865 (12,726–13,053) | 14,767 (14,589–14,827) |

### rps at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 47,395 (46,729–47,899) | 62,434 (61,170–64,260) | 63,378 (61,528–65,056) |
| volucer worker (warm, unix socket) | on | — | 39,974 (38,071–42,180) | 47,224 (46,438–48,266) | 54,729 (53,351–55,112) |
| volucer attach (warm, unix relay) | on | — | 42,712 (41,262–43,861) | 55,078 (54,773–56,398) | 72,280 (71,033–72,942) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 9,346 (9,263–9,445) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 12,691 (12,467–12,723) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 15,360 (15,263–15,469) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 9,366 (9,258–9,435) | 12,472 (11,938–12,642) | 14,447 (14,309–14,786) |
| RoadRunner worker (warm, pipe) | on | — | 37,898 (37,560–38,310) | 45,852 (44,683–46,052) | 45,267 (44,973–45,626) |
| FrankenPHP worker (warm, embedded) | on | — | 61,900 (60,511–62,708) | 41,100 (40,560–41,261) | 22,606 (1,999–34,323) |
| nginx + php-fpm (cold, unix) | on | — | 9,564 (9,435–9,626) | 12,906 (12,754–12,944) | 14,697 (14,655–14,801) |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | 63,378 | 32 | — | on | 96 |
| volucer worker (warm, unix socket) | 54,729 | 32 | — | on | 96 |
| volucer attach (warm, unix relay) | 72,280 | 32 | — | on | 96 |
| volucer spawn_cgi children (cold, unix) | 9,389 | 1 | 8 | on | 32 |
| volucer spawn_cgi children (cold, unix) | 12,691 | 1 | 16 | on | 96 |
| volucer spawn_cgi children (cold, unix) | 15,413 | 1 | 32 | on | 64 |
| volucer external -> php-fpm (cold, unix) | 14,522 | 32 | — | on | 64 |
| RoadRunner worker (warm, pipe) | 45,852 | 16 | — | on | 96 |
| FrankenPHP worker (warm, embedded) | 61,900 | 8 | — | on | 96 |
| nginx + php-fpm (cold, unix) | 14,767 | 32 | — | on | 64 |

### Does another worker help? (concurrency 96, opcache on)

| arm | w=1 | w=8 | w=16 | w=32 | peak | change from w=1 |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | — | 47,395 | 62,434 | 63,378 | w=32 | — |
| volucer worker (warm, unix socket) | — | 39,974 | 47,224 | 54,729 | w=32 | — |
| volucer attach (warm, unix relay) | — | 42,712 | 55,078 | 72,280 | w=32 | — |
| volucer external -> php-fpm (cold, unix) | — | 9,366 | 12,472 | 14,447 | w=32 | — |
| RoadRunner worker (warm, pipe) | — | 37,898 | 45,852 | 45,267 | w=16 | — |
| FrankenPHP worker (warm, embedded) | — | 61,900 | 41,100 | 22,606 | w=8 | — |
| nginx + php-fpm (cold, unix) | — | 9,564 | 12,906 | 14,697 | w=32 | — |

## Latency, p50 (ms)

### p50 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 0.472 (0.445–0.479) | 0.436 (0.430–0.447) | 0.474 (0.467–0.484) |
| volucer worker (warm, unix socket) | on | — | 0.617 (0.580–0.635) | 0.513 (0.510–0.524) | 0.542 (0.527–0.548) |
| volucer attach (warm, unix relay) | on | — | 0.578 (0.529–0.595) | 0.443 (0.435–0.447) | 0.421 (0.420–0.432) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 2.460 (2.440–2.520) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1.840 (1.810–1.870) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.800 (1.770–1.810) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 1.090 (1.070–1.120) | 1.900 (1.870–1.940) | 1.880 (1.870–1.920) |
| RoadRunner worker (warm, pipe) | on | — | 0.600 (0.592–0.612) | 0.471 (0.460–0.474) | 0.560 (0.553–0.566) |
| FrankenPHP worker (warm, embedded) | on | — | 0.372 (0.368–0.381) | 0.510 (0.505–0.515) | 0.519 (0.513–0.523) |
| nginx + php-fpm (cold, unix) | on | — | 2.430 (2.380–2.450) | 1.780 (1.760–1.810) | 1.650 (1.630–1.670) |

### p50 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.210 (1.150–1.240) | 0.940 (0.920–0.950) | 0.940 (0.940–0.960) |
| volucer worker (warm, unix socket) | on | — | 1.560 (1.440–1.590) | 1.250 (1.180–1.290) | 1.070 (1.070–1.100) |
| volucer attach (warm, unix relay) | on | — | 1.400 (1.320–1.470) | 1.040 (1.020–1.060) | 0.818 (0.806–0.840) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 6.300 (6.300–6.520) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 4.630 (4.600–4.710) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.800 (3.780–3.870) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 7.140 (7.060–7.270) | 6.230 (6.150–6.420) | 4.320 (4.250–4.410) |
| RoadRunner worker (warm, pipe) | on | — | 1.520 (1.510–1.540) | 1.240 (1.230–1.250) | 1.200 (1.190–1.220) |
| FrankenPHP worker (warm, embedded) | on | — | 0.860 (0.850–0.880) | 1.410 (1.400–1.430) | 1.675 (1.660–1.680) |
| nginx + php-fpm (cold, unix) | on | — | 6.230 (6.090–6.270) | 4.570 (4.510–4.620) | 3.910 (3.900–3.970) |

### p50 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 2.040 (2.020–2.090) | 1.460 (1.400–1.490) | 1.410 (1.370–1.460) |
| volucer worker (warm, unix socket) | on | — | 2.410 (2.270–2.570) | 2.010 (1.960–2.040) | 1.680 (1.660–1.720) |
| volucer attach (warm, unix relay) | on | — | 2.260 (2.200–2.350) | 1.700 (1.660–1.710) | 1.250 (1.250–1.270) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 10.220 (10.130–10.310) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 7.490 (7.480–7.640) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.150 (6.110–6.180) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 11.560 (11.440–11.610) | 10.990 (10.860–11.440) | 8.180 (8.040–8.270) |
| RoadRunner worker (warm, pipe) | on | — | 2.440 (2.410–2.460) | 1.980 (1.970–2.040) | 1.980 (1.960–1.990) |
| FrankenPHP worker (warm, embedded) | on | — | 1.370 (1.350–1.390) | 2.220 (2.190–2.240) | 2.500 (2.460–2.560) |
| nginx + php-fpm (cold, unix) | on | — | 9.960 (9.890–10.100) | 7.360 (7.320–7.450) | 6.380 (6.340–6.400) |

## Latency, p99 (ms)

### p99 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.330 (1.270–1.370) | 1.140 (1.140–1.160) | 1.260 (1.230–1.290) |
| volucer worker (warm, unix socket) | on | — | 1.640 (1.560–1.680) | 1.230 (1.210–1.320) | 1.330 (1.300–1.350) |
| volucer attach (warm, unix relay) | on | — | 1.480 (1.410–1.500) | 1.040 (1.030–1.060) | 0.970 (0.950–1.000) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 5.700 (5.640–6.140) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 3.950 (3.880–4.010) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.050 (4.010–4.060) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 6.470 (6.350–6.680) | 3.900 (3.850–4.010) | 4.480 (4.470–4.890) |
| RoadRunner worker (warm, pipe) | on | — | 1.300 (1.290–1.340) | 1.630 (1.600–1.660) | 1.730 (1.720–1.740) |
| FrankenPHP worker (warm, embedded) | on | — | 1.730 (1.720–1.780) | 2.100 (2.070–2.130) | 2.290 (2.240–2.320) |
| nginx + php-fpm (cold, unix) | on | — | 3.830 (3.770–3.980) | 3.440 (3.410–3.540) | 4.380 (4.320–4.420) |

### p99 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 4.770 (4.510–4.850) | 2.950 (2.930–3.010) | 2.760 (2.730–2.830) |
| volucer worker (warm, unix socket) | on | — | 5.160 (4.960–5.210) | 3.110 (3.060–3.200) | 2.610 (2.590–2.860) |
| volucer attach (warm, unix relay) | on | — | 4.720 (4.550–4.860) | 2.660 (2.610–2.690) | 2.090 (2.040–2.190) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 17.190 (17.020–17.660) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 11.290 (10.860–11.550) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 7.100 (7.030–7.390) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 16.430 (16.250–17.180) | 9.140 (8.880–9.400) | 7.470 (7.370–7.720) |
| RoadRunner worker (warm, pipe) | on | — | 2.560 (2.530–2.600) | 2.600 (2.550–2.630) | 3.770 (3.720–3.810) |
| FrankenPHP worker (warm, embedded) | on | — | 3.400 (3.340–3.460) | 4.500 (4.470–4.580) | 6.030 (5.910–6.040) |
| nginx + php-fpm (cold, unix) | on | — | 7.780 (7.560–7.890) | 6.390 (6.250–6.510) | 6.510 (6.430–6.530) |

### p99 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 8.620 (8.520–8.740) | 5.070 (4.880–5.180) | 4.070 (4.020–4.140) |
| volucer worker (warm, unix socket) | on | — | 8.780 (8.280–8.840) | 5.600 (5.580–5.670) | 3.930 (3.920–4.060) |
| volucer attach (warm, unix relay) | on | — | 8.170 (7.950–8.360) | 4.820 (4.720–4.860) | 3.110 (3.070–3.140) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 29.180 (28.680–29.330) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 19.520 (19.350–20.040) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.810 (12.190–13.090) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 25.860 (25.340–26.300) | 14.530 (14.350–15.170) | 11.820 (11.510–11.990) |
| RoadRunner worker (warm, pipe) | on | — | 3.890 (3.800–3.930) | 3.750 (3.710–3.840) | 4.670 (4.630–4.810) |
| FrankenPHP worker (warm, embedded) | on | — | 4.820 (4.750–4.960) | 6.510 (6.420–6.550) | 7.330 (7.250–7.390) |
| nginx + php-fpm (cold, unix) | on | — | 11.880 (11.600–11.990) | 9.330 (9.270–9.610) | 9.150 (8.980–9.280) |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 32

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -22.2% | -14.0% | -11.5% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -16.1% | -0.2% | +13.9% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -21.4% | -21.5% | -10.8% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -12.5% | -7.0% | +16.2% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 96

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -15.7% | -24.4% | -13.6% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -9.9% | -11.8% | +14.0% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**9 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=8) | 47,453 | 48,590 | 47,395 |
| volucer worker (warm, unix socket) (w=8) | 36,930 | 38,189 | 39,974 |
| RoadRunner worker (warm, pipe) (w=8) | 37,413 | 37,761 | 37,898 |

**10 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=8) | 39,806 | 42,526 | 42,712 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=8) | 9,389 | 9,371 | 9,346 |
| volucer external -> php-fpm (cold, unix) (w=8) | 9,350 | 9,387 | 9,366 |

**17 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=16) | 50,585 | 59,236 | 62,434 |
| volucer worker (warm, unix socket) (w=16) | 43,522 | 46,477 | 47,224 |
| RoadRunner worker (warm, pipe) (w=16) | 44,956 | 45,405 | 45,852 |

**18 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=16) | 50,505 | 55,119 | 55,078 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=16) | 12,495 | 12,683 | 12,691 |
| volucer external -> php-fpm (cold, unix) (w=16) | 12,412 | 12,527 | 12,472 |

**33 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=32) | 46,828 | 58,836 | 63,378 |
| volucer worker (warm, unix socket) (w=32) | 41,435 | 52,507 | 54,729 |
| RoadRunner worker (warm, pipe) (w=32) | 38,073 | 45,431 | 45,267 |

**34 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 53,338 | 68,346 | 72,280 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 12,529 | 15,413 | 15,360 |
| volucer external -> php-fpm (cold, unix) (w=32) | 11,834 | 14,522 | 14,447 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 210.0 | 466.7 | 23.3 |
| volucer worker (warm, pipe) | on | 16 | 17 | 375.3 | 907.3 | 22.1 |
| volucer worker (warm, pipe) | on | 32 | 33 | 618.5 | 1,683.4 | 18.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 202.9 | 459.6 | 22.5 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 347.2 | 874.2 | 20.4 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 593.7 | 1,653.5 | 18.0 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 64.1 | 282.6 | 6.4 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 71.4 | 449.0 | 4.0 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 81.2 | 710.7 | 2.4 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 60.4 | 296.9 | 6.0 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 64.5 | 454.0 | 3.6 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 65.9 | 632.7 | 1.9 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 58.6 | 302.2 | 5.9 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 67.9 | 531.2 | 3.8 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 83.4 | 988.9 | 2.5 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 247.2 | 501.2 | 27.5 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 413.3 | 944.4 | 24.3 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 741.9 | 1,831.0 | 22.5 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 125.2 | 125.2 | 125.2 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 141.6 | 141.6 | 141.6 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 159.2 | 159.2 | 159.2 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 51.2 | 311.1 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 60.4 | 540.1 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 77.2 | 1,002.9 | 2.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 210.0 | 32: 618.5 | 408.5 | 24 | 17.0 |
| volucer worker (warm, unix socket) | on | 8: 202.9 | 32: 593.7 | 390.8 | 24 | 16.3 |
| volucer attach (warm, unix relay) | on | 8: 64.1 | 32: 81.2 | 17.1 | 24 | 0.7 |
| volucer external -> php-fpm (cold, unix) | on | 8: 58.6 | 32: 83.4 | 24.8 | 24 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 8: 247.2 | 32: 741.9 | 494.7 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 125.2 | 32: 159.2 | 34.0 | 24 | 1.4 |
| nginx + php-fpm (cold, unix) | on | 8: 51.2 | 32: 77.2 | 26.0 | 24 | 1.1 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 216.5 | 473.1 | 24.1 |
| volucer worker (warm, pipe) | on | 16 | 17 | 387.3 | 920.9 | 22.8 |
| volucer worker (warm, pipe) | on | 32 | 33 | 715.2 | 1,805.3 | 21.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 209.5 | 466.4 | 23.3 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 376.4 | 909.2 | 22.1 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 699.0 | 1,788.9 | 21.2 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 66.2 | 272.7 | 6.6 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 79.8 | 484.2 | 4.4 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 99.1 | 879.5 | 2.9 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 67.6 | 303.7 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 74.1 | 527.1 | 4.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 94.1 | 976.9 | 2.8 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 66.3 | 310.7 | 6.6 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 74.5 | 538.7 | 4.1 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 94.5 | 1,001.0 | 2.8 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 251.3 | 505.3 | 27.9 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 418.2 | 949.7 | 24.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 745.7 | 1,835.4 | 22.6 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.8 | 130.8 | 130.8 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 150.0 | 150.0 | 150.0 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 173.5 | 173.5 | 173.5 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 52.2 | 312.7 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 61.6 | 541.9 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 79.4 | 1,005.3 | 2.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 216.5 | 32: 715.2 | 498.7 | 24 | 20.8 |
| volucer worker (warm, unix socket) | on | 8: 209.5 | 32: 699.0 | 489.5 | 24 | 20.4 |
| volucer attach (warm, unix relay) | on | 8: 66.2 | 32: 99.1 | 32.9 | 24 | 1.4 |
| volucer external -> php-fpm (cold, unix) | on | 8: 66.3 | 32: 94.5 | 28.2 | 24 | 1.2 |
| RoadRunner worker (warm, pipe) | on | 8: 251.3 | 32: 745.7 | 494.4 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 130.8 | 32: 173.5 | 42.7 | 24 | 1.8 |
| nginx + php-fpm (cold, unix) | on | 8: 52.2 | 32: 79.4 | 27.2 | 24 | 1.1 |

## Integrity checks

**2 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 32 | on | 64 | 5 | FAIL | 0 |
| frankenphp | 32 | on | 96 | 5 | 17962.37 | 1 |


## C5 — HTML Items

`/items-fast` — The ORM page without row hydration: rows fetched as plain data, rendered by a template.

# Worker / opcache / concurrency matrix

Every arm on one host, through one harness, so a difference between two
rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-worker` | volucer worker (warm, pipe) |
| `volucer-unix` | volucer worker (warm, unix socket) |
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-external` | volucer external -> php-fpm (cold, unix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |

Rows: `/home/competition/matrix-warm-modes/matrix.tsv`. Memory: `/home/competition/matrix-warm-modes/memory.tsv`.

Every cell is the **median over the rounds**, with the min–max spread across
rounds in parentheses where there was more than one round. `p50` and `p99` are
each their own median across the rounds of that cell — not the percentile of
whichever round happened to have the median throughput.

`ch=N` marks the `children` axis, which only `volucer-prefork` has: there
`workers` counts listening sockets and `children` counts `php-cgi` processes
behind each, so `w=16 ch=4` is one master, four children, per socket. Every
other arm leaves it empty because it has no such setting.

**A `workers` column is not one quantity across arms, so do not read it
down as if it were.** It is spawned processes for `rr` and the `spawn_cgi`
arms, connections into somebody else's supervisor for `attach`, php-fpm's
`pm.max_children` for `fpm` and `external`, and **threads** — not
processes — for `frankenphp`, which is a single OS process at every
setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 34,371 (33,690–35,377) | 38,714 (37,309–38,829) | 34,852 (34,511–35,688) |
| volucer worker (warm, unix socket) | on | — | 28,371 (27,980–29,428) | 32,942 (32,499–33,480) | 31,873 (31,321–32,468) |
| volucer attach (warm, unix relay) | on | — | 30,390 (29,708–32,351) | 37,776 (36,730–38,580) | 38,596 (38,236–38,955) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 8,313 (8,240–8,437) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 10,523 (10,411–10,571) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10,553 (10,404–10,632) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 8,113 (8,013–8,215) | 10,413 (10,216–10,611) | 10,008 (9,793–10,027) |
| RoadRunner worker (warm, pipe) | on | — | 26,475 (26,035–26,687) | 31,233 (30,397–31,335) | 27,373 (27,055–27,495) |
| FrankenPHP worker (warm, embedded) | on | — | 22,904 (22,081–23,100) | 18,345 (17,969–18,534) | 16,432 (16,043–16,552) |
| nginx + php-fpm (cold, unix) | on | — | 8,323 (8,288–8,328) | 10,709 (10,632–10,791) | 11,109 (10,896–11,299) |

### rps at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 34,041 (33,082–34,970) | 43,928 (42,786–44,224) | 41,296 (39,240–42,062) |
| volucer worker (warm, unix socket) | on | — | 29,844 (29,669–31,188) | 35,344 (33,782–36,087) | 39,141 (37,811–39,440) |
| volucer attach (warm, unix relay) | on | — | 32,000 (31,203–32,562) | 41,229 (39,852–41,820) | 48,530 (48,204–49,134) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 8,342 (8,208–8,407) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 10,658 (10,572–10,710) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12,582 (12,430–12,776) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 8,089 (8,068–8,216) | 10,465 (10,322–10,655) | 12,039 (11,971–12,239) |
| RoadRunner worker (warm, pipe) | on | — | 26,703 (26,339–27,186) | 31,123 (30,564–31,434) | 31,791 (31,424–32,198) |
| FrankenPHP worker (warm, embedded) | on | — | 23,341 (22,844–23,527) | 19,143 (18,842–19,227) | 17,498 (10,082–18,285) |
| nginx + php-fpm (cold, unix) | on | — | 8,275 (8,257–8,314) | 10,729 (10,608–10,761) | 12,115 (12,034–12,173) |

### rps at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 33,810 (32,614–34,274) | 44,945 (43,217–45,365) | 43,995 (42,672–44,298) |
| volucer worker (warm, unix socket) | on | — | 30,703 (29,994–31,716) | 35,862 (35,320–36,732) | 39,976 (38,762–40,596) |
| volucer attach (warm, unix relay) | on | — | 32,741 (30,457–33,062) | 41,215 (40,221–41,669) | 50,870 (50,565–51,334) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 8,345 (8,211–8,397) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 10,615 (10,564–10,674) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12,577 (12,233–12,782) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 8,153 (8,109–8,214) | 10,538 (10,396–10,606) | 12,003 (11,987–12,193) |
| RoadRunner worker (warm, pipe) | on | — | 26,927 (26,156–26,994) | 30,713 (30,693–31,293) | 31,559 (30,844–31,698) |
| FrankenPHP worker (warm, embedded) | on | — | 23,374 (23,082–23,601) | 19,011 (16,218–19,140) | 18,039 (17,507–18,258) |
| nginx + php-fpm (cold, unix) | on | — | 8,298 (8,271–8,318) | 10,738 (10,517–10,778) | 12,105 (11,973–12,166) |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | 44,945 | 16 | — | on | 96 |
| volucer worker (warm, unix socket) | 39,976 | 32 | — | on | 96 |
| volucer attach (warm, unix relay) | 50,870 | 32 | — | on | 96 |
| volucer spawn_cgi children (cold, unix) | 8,345 | 1 | 8 | on | 96 |
| volucer spawn_cgi children (cold, unix) | 10,658 | 1 | 16 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 12,582 | 1 | 32 | on | 64 |
| volucer external -> php-fpm (cold, unix) | 12,039 | 32 | — | on | 64 |
| RoadRunner worker (warm, pipe) | 31,791 | 32 | — | on | 64 |
| FrankenPHP worker (warm, embedded) | 23,374 | 8 | — | on | 96 |
| nginx + php-fpm (cold, unix) | 12,115 | 32 | — | on | 64 |

### Does another worker help? (concurrency 96, opcache on)

| arm | w=1 | w=8 | w=16 | w=32 | peak | change from w=1 |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | — | 33,810 | 44,945 | 43,995 | w=16 | — |
| volucer worker (warm, unix socket) | — | 30,703 | 35,862 | 39,976 | w=32 | — |
| volucer attach (warm, unix relay) | — | 32,741 | 41,215 | 50,870 | w=32 | — |
| volucer external -> php-fpm (cold, unix) | — | 8,153 | 10,538 | 12,003 | w=32 | — |
| RoadRunner worker (warm, pipe) | — | 26,927 | 30,713 | 31,559 | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 23,374 | 19,011 | 18,039 | w=8 | — |
| nginx + php-fpm (cold, unix) | — | 8,298 | 10,738 | 12,105 | w=32 | — |

## Latency, p50 (ms)

### p50 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 0.666 (0.646–0.679) | 0.582 (0.579–0.605) | 0.646 (0.630–0.654) |
| volucer worker (warm, unix socket) | on | — | 0.809 (0.776–0.820) | 0.688 (0.676–0.697) | 0.708 (0.695–0.716) |
| volucer attach (warm, unix relay) | on | — | 0.757 (0.708–0.777) | 0.598 (0.583–0.616) | 0.585 (0.579–0.590) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 2.800 (2.760–2.810) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 2.170 (2.170–2.210) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.120 (2.110–2.170) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 1.170 (1.140–1.180) | 2.270 (2.230–2.310) | 2.230 (2.230–2.290) |
| RoadRunner worker (warm, pipe) | on | — | 0.850 (0.842–0.870) | 0.683 (0.680–0.700) | 0.779 (0.772–0.787) |
| FrankenPHP worker (warm, embedded) | on | — | 0.960 (0.950–1.000) | 1.130 (1.130–1.160) | 1.340 (1.330–1.370) |
| nginx + php-fpm (cold, unix) | on | — | 2.800 (2.800–2.820) | 2.160 (2.140–2.180) | 1.990 (1.950–2.030) |

### p50 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.750 (1.700–1.800) | 1.290 (1.290–1.330) | 1.370 (1.340–1.440) |
| volucer worker (warm, unix socket) | on | — | 1.990 (1.900–2.000) | 1.660 (1.610–1.730) | 1.450 (1.440–1.510) |
| volucer attach (warm, unix relay) | on | — | 1.850 (1.830–1.910) | 1.400 (1.380–1.460) | 1.160 (1.150–1.170) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 7.140 (7.090–7.250) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 5.530 (5.510–5.570) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.660 (4.610–4.740) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 8.400 (8.290–8.440) | 7.480 (7.360–7.600) | 5.240 (5.190–5.290) |
| RoadRunner worker (warm, pipe) | on | — | 2.170 (2.130–2.200) | 1.830 (1.810–1.860) | 1.740 (1.710–1.750) |
| FrankenPHP worker (warm, embedded) | on | — | 2.440 (2.410–2.490) | 2.910 (2.900–2.940) | 3.010 (2.880–3.130) |
| nginx + php-fpm (cold, unix) | on | — | 7.170 (7.150–7.220) | 5.510 (5.490–5.570) | 4.780 (4.740–4.820) |

### p50 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 2.880 (2.830–2.980) | 2.070 (2.060–2.170) | 2.060 (2.050–2.130) |
| volucer worker (warm, unix socket) | on | — | 3.140 (3.030–3.210) | 2.650 (2.590–2.700) | 2.310 (2.270–2.380) |
| volucer attach (warm, unix relay) | on | — | 2.940 (2.900–3.160) | 2.290 (2.270–2.360) | 1.800 (1.780–1.800) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 11.490 (11.400–11.650) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 8.960 (8.920–9.020) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 7.530 (7.410–7.710) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 13.870 (13.790–14.030) | 13.000 (12.870–13.270) | 9.840 (9.730–9.880) |
| RoadRunner worker (warm, pipe) | on | — | 3.470 (3.460–3.580) | 2.980 (2.940–3.000) | 2.870 (2.840–2.920) |
| FrankenPHP worker (warm, embedded) | on | — | 3.940 (3.890–3.990) | 4.810 (4.770–4.830) | 4.890 (4.830–5.040) |
| nginx + php-fpm (cold, unix) | on | — | 11.530 (11.430–11.570) | 8.860 (8.820–9.020) | 7.770 (7.730–7.820) |

## Latency, p99 (ms)

### p99 at concurrency 32

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 1.840 (1.770–1.870) | 1.350 (1.340–1.390) | 1.480 (1.460–1.490) |
| volucer worker (warm, unix socket) | on | — | 2.090 (2.050–2.120) | 1.520 (1.510–1.560) | 1.580 (1.540–1.740) |
| volucer attach (warm, unix relay) | on | — | 1.940 (1.870–1.960) | 1.340 (1.320–1.360) | 1.270 (1.260–1.280) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 6.360 (6.330–6.580) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 4.740 (4.550–4.800) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.780 (4.680–5.030) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 7.910 (7.820–9.320) | 4.620 (4.430–4.630) | 5.280 (5.220–5.360) |
| RoadRunner worker (warm, pipe) | on | — | 1.770 (1.750–1.800) | 2.190 (2.180–2.230) | 2.350 (2.340–2.400) |
| FrankenPHP worker (warm, embedded) | on | — | 2.310 (2.300–2.350) | 4.510 (4.490–4.620) | 5.460 (5.450–5.640) |
| nginx + php-fpm (cold, unix) | on | — | 4.130 (4.080–4.150) | 3.940 (3.860–3.970) | 5.060 (4.930–5.130) |

### p99 at concurrency 64

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 6.480 (6.330–6.620) | 3.830 (3.780–3.870) | 3.260 (3.230–3.430) |
| volucer worker (warm, unix socket) | on | — | 6.450 (6.330–6.510) | 3.990 (3.970–4.160) | 3.220 (3.200–3.310) |
| volucer attach (warm, unix relay) | on | — | 6.140 (6.040–6.290) | 3.480 (3.450–3.590) | 2.700 (2.690–2.780) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 19.250 (18.420–19.310) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 13.170 (13.070–13.630) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.710 (8.510–8.940) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 20.170 (20.110–21.050) | 10.930 (10.690–11.230) | 8.920 (8.800–9.300) |
| RoadRunner worker (warm, pipe) | on | — | 3.490 (3.400–3.500) | 3.550 (3.500–3.590) | 4.840 (4.770–4.950) |
| FrankenPHP worker (warm, embedded) | on | — | 4.470 (4.430–4.520) | 6.540 (6.540–6.810) | 11.500 (11.070–12.050) |
| nginx + php-fpm (cold, unix) | on | — | 8.740 (8.670–9.160) | 7.360 (7.310–7.520) | 7.730 (7.630–7.860) |

### p99 at concurrency 96

| arm | opcache | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | — | 11.270 (11.150–11.760) | 7.080 (6.980–7.330) | 5.230 (5.180–5.390) |
| volucer worker (warm, unix socket) | on | — | 10.850 (10.640–11.170) | 7.100 (6.980–7.220) | 5.100 (5.020–5.290) |
| volucer attach (warm, unix relay) | on | — | 10.420 (10.250–10.910) | 6.280 (6.210–6.400) | 4.180 (4.130–4.220) |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 32.380 (30.960–32.730) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 23.520 (23.200–23.890) | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14.950 (14.630–16.190) | — | — | — |
| volucer external -> php-fpm (cold, unix) | on | — | 31.670 (31.300–31.990) | 17.200 (17.010–17.230) | 14.020 (13.740–14.100) |
| RoadRunner worker (warm, pipe) | on | — | 5.120 (5.080–5.250) | 5.150 (5.090–5.170) | 6.530 (6.450–6.660) |
| FrankenPHP worker (warm, embedded) | on | — | 6.310 (6.240–6.380) | 8.630 (8.610–8.740) | 13.500 (13.050–13.750) |
| nginx + php-fpm (cold, unix) | on | — | 13.470 (13.320–14.030) | 10.870 (10.790–11.300) | 10.810 (10.670–10.950) |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 32

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -17.5% | -14.9% | -8.5% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -11.6% | -2.4% | +10.7% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -12.3% | -19.5% | -5.2% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -6.0% | -6.1% | +17.5% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

### Shape comparisons at concurrency 96

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=8 | w=16 | w=32 |
|---|---|---|---|---|---|
| transport: unix vs pipe | rps | — | -9.2% | -20.2% | -9.1% |
|  | PSS | — | -3.2% | -2.8% | -2.3% |
| memory model: attach vs pipe | rps | — | -3.2% | -8.3% | +15.6% |
|  | PSS | — | -69.4% | -79.4% | -86.1% |
| prefork: children=8 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=16 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — |
|  | PSS | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**9 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=8) | 34,371 | 34,041 | 33,810 |
| volucer worker (warm, unix socket) (w=8) | 28,371 | 29,844 | 30,703 |
| RoadRunner worker (warm, pipe) (w=8) | 26,475 | 26,703 | 26,927 |

**10 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=8) | 30,390 | 32,000 | 32,741 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=8) | 8,313 | 8,342 | 8,345 |
| volucer external -> php-fpm (cold, unix) (w=8) | 8,113 | 8,089 | 8,153 |

**17 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=16) | 38,714 | 43,928 | 44,945 |
| volucer worker (warm, unix socket) (w=16) | 32,942 | 35,344 | 35,862 |
| RoadRunner worker (warm, pipe) (w=16) | 31,233 | 31,123 | 30,713 |

**18 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=16) | 37,776 | 41,229 | 41,215 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=16) | 10,523 | 10,658 | 10,615 |
| volucer external -> php-fpm (cold, unix) (w=16) | 10,413 | 10,465 | 10,538 |

**33 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer worker (warm, pipe) (w=32) | 34,852 | 41,296 | 43,995 |
| volucer worker (warm, unix socket) (w=32) | 31,873 | 39,141 | 39,976 |
| RoadRunner worker (warm, pipe) (w=32) | 27,373 | 31,791 | 31,559 |

**34 PHP processes**

| arm (config) | c=32 | c=64 | c=96 |
|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 38,596 | 48,530 | 50,870 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 10,553 | 12,582 | 12,577 |
| volucer external -> php-fpm (cold, unix) (w=32) | 10,008 | 12,039 | 12,003 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 210.0 | 466.7 | 23.3 |
| volucer worker (warm, pipe) | on | 16 | 17 | 375.3 | 907.3 | 22.1 |
| volucer worker (warm, pipe) | on | 32 | 33 | 618.5 | 1,683.4 | 18.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 202.9 | 459.6 | 22.5 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 347.2 | 874.2 | 20.4 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 593.7 | 1,653.5 | 18.0 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 64.1 | 282.6 | 6.4 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 71.4 | 449.0 | 4.0 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 81.2 | 710.7 | 2.4 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 60.4 | 296.9 | 6.0 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 64.5 | 454.0 | 3.6 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 65.9 | 632.7 | 1.9 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 58.6 | 302.2 | 5.9 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 67.9 | 531.2 | 3.8 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 83.4 | 988.9 | 2.5 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 247.2 | 501.2 | 27.5 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 413.3 | 944.4 | 24.3 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 741.9 | 1,831.0 | 22.5 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 125.2 | 125.2 | 125.2 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 141.6 | 141.6 | 141.6 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 159.2 | 159.2 | 159.2 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 51.2 | 311.1 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 60.4 | 540.1 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 77.2 | 1,002.9 | 2.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 210.0 | 32: 618.5 | 408.5 | 24 | 17.0 |
| volucer worker (warm, unix socket) | on | 8: 202.9 | 32: 593.7 | 390.8 | 24 | 16.3 |
| volucer attach (warm, unix relay) | on | 8: 64.1 | 32: 81.2 | 17.1 | 24 | 0.7 |
| volucer external -> php-fpm (cold, unix) | on | 8: 58.6 | 32: 83.4 | 24.8 | 24 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 8: 247.2 | 32: 741.9 | 494.7 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 125.2 | 32: 159.2 | 34.0 | 24 | 1.4 |
| nginx + php-fpm (cold, unix) | on | 8: 51.2 | 32: 77.2 | 26.0 | 24 | 1.1 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8 | 9 | 216.5 | 473.1 | 24.1 |
| volucer worker (warm, pipe) | on | 16 | 17 | 387.3 | 920.9 | 22.8 |
| volucer worker (warm, pipe) | on | 32 | 33 | 715.2 | 1,805.3 | 21.7 |
| volucer worker (warm, unix socket) | on | 8 | 9 | 209.5 | 466.4 | 23.3 |
| volucer worker (warm, unix socket) | on | 16 | 17 | 376.4 | 909.2 | 22.1 |
| volucer worker (warm, unix socket) | on | 32 | 33 | 699.0 | 1,788.9 | 21.2 |
| volucer attach (warm, unix relay) | on | 8 | 10 | 66.2 | 272.7 | 6.6 |
| volucer attach (warm, unix relay) | on | 16 | 18 | 79.8 | 484.2 | 4.4 |
| volucer attach (warm, unix relay) | on | 32 | 34 | 99.1 | 879.5 | 2.9 |
| volucer spawn_cgi children (cold, unix), ch=8 | on | 1 | 10 | 67.6 | 303.7 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=16 | on | 1 | 18 | 74.1 | 527.1 | 4.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 94.1 | 976.9 | 2.8 |
| volucer external -> php-fpm (cold, unix) | on | 8 | 10 | 66.3 | 310.7 | 6.6 |
| volucer external -> php-fpm (cold, unix) | on | 16 | 18 | 74.5 | 538.7 | 4.1 |
| volucer external -> php-fpm (cold, unix) | on | 32 | 34 | 94.5 | 1,001.0 | 2.8 |
| RoadRunner worker (warm, pipe) | on | 8 | 9 | 251.3 | 505.3 | 27.9 |
| RoadRunner worker (warm, pipe) | on | 16 | 17 | 418.2 | 949.7 | 24.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 745.7 | 1,835.4 | 22.6 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.8 | 130.8 | 130.8 |
| FrankenPHP worker (warm, embedded) | on | 16 | 1 | 150.0 | 150.0 | 150.0 |
| FrankenPHP worker (warm, embedded) | on | 32 | 1 | 173.5 | 173.5 | 173.5 |
| nginx + php-fpm (cold, unix) | on | 8 | 14 | 52.2 | 312.7 | 3.7 |
| nginx + php-fpm (cold, unix) | on | 16 | 22 | 61.6 | 541.9 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 79.4 | 1,005.3 | 2.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer worker (warm, pipe) | on | 8: 216.5 | 32: 715.2 | 498.7 | 24 | 20.8 |
| volucer worker (warm, unix socket) | on | 8: 209.5 | 32: 699.0 | 489.5 | 24 | 20.4 |
| volucer attach (warm, unix relay) | on | 8: 66.2 | 32: 99.1 | 32.9 | 24 | 1.4 |
| volucer external -> php-fpm (cold, unix) | on | 8: 66.3 | 32: 94.5 | 28.2 | 24 | 1.2 |
| RoadRunner worker (warm, pipe) | on | 8: 251.3 | 32: 745.7 | 494.4 | 24 | 20.6 |
| FrankenPHP worker (warm, embedded) | on | 8: 130.8 | 32: 173.5 | 42.7 | 24 | 1.8 |
| nginx + php-fpm (cold, unix) | on | 8: 52.2 | 32: 79.4 | 27.2 | 24 | 1.1 |

## Integrity checks

**3 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 32 | on | 32 | 1 | FAIL | 0 |
| frankenphp | 32 | on | 32 | 2 | FAIL | 0 |
| frankenphp | 32 | on | 64 | 1 | 10081.64 | 1 |


