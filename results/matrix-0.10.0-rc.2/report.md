# 4 endpoints, 12 arms, PHP 8.5

Every arm measured on the same four pages, one server host (wrk on a separate client
host when `CLIENT_SSH` is set), one harness. The pages are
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

Every arm on one server host (the load generator runs on a separate client host
when `CLIENT_SSH` is set, client -> network -> server), through one harness, so
a difference between two rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-attach-cache` | volucer attach + HTTP cache (disk, hit/origin mix) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-prefork-cache` | volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) |
| `swoole-upstream` | volucer upstream -> Swoole BASE (warm origin) |
| `swoole-upstream-cache` | volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |
| `fpm-cache` | nginx fastcgi_cache + php-fpm (hit/origin mix) |
| `nginx-swoole` | nginx -> Swoole BASE (warm origin, HTTP proxy) |
| `nginx-swoole-cache` | nginx proxy_cache -> Swoole BASE (hit/origin mix) |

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
`pm.max_children` for `fpm`, Swoole's worker count for `nginx-swoole`
(nginx's own front workers are the separate `NGINX_WORKERS`), and
**threads** — not processes — for `frankenphp`, which is a single OS
process at every setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 94,924 (94,700–98,343) | 94,513 (93,181–96,215) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 176,348 (167,335–177,718) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,590 (27,237–28,117) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,036 (38,796–39,754) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 39,544 (39,403–39,835) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 123,948 (123,460–125,205) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 128,364 (127,397–129,525) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 128,058 (126,416–129,307) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 113,424 (108,696–119,946) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 169,529 (167,078–175,626) | 175,584 (172,573–179,748) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 41,595 (41,522–41,876) | 52,871 (52,290–53,357) | — |
| FrankenPHP worker (warm, embedded) | on | — | 65,514 (65,323–66,131) | 56,539 (56,021–57,128) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 39,345 (38,723–39,495) | 37,988 (37,694–38,181) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 128,141 (126,965–129,676) | 123,159 (121,570–123,507) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 133,885 (127,860–135,121) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 165,814 (161,300–166,382) | 162,249 (155,957–166,967) | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 97,778 (94,627–98,977) | 103,412 (101,400–104,288) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 217,610 (202,773–222,536) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,574 (27,154–28,085) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,140 (38,274–39,416) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,582 (42,182–42,771) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 123,101 (119,684–124,064) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 148,824 (147,491–149,597) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 146,664 (143,479–147,540) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 138,959 (132,462–142,156) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 212,294 (207,278–222,954) | 220,716 (205,782–229,994) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 41,952 (41,722–42,296) | 52,792 (52,606–53,435) | — |
| FrankenPHP worker (warm, embedded) | on | — | 68,162 (67,696–68,769) | 61,050 (60,723–61,293) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 38,718 (38,286–38,943) | 40,172 (39,792–40,361) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 138,499 (137,654–140,944) | 128,554 (126,535–131,369) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 146,030 (135,044–148,239) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 175,853 (169,211–179,097) | 173,302 (160,232–175,596) | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 94,181 (93,458–95,084) | 98,051 (95,549–98,924) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 221,478 (203,635–223,600) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,308 (26,657–27,507) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 38,623 (38,059–39,012) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,015 (41,432–42,153) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 121,729 (120,679–122,736) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 152,660 (151,224–153,336) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 147,805 (146,998–149,573) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 134,733 (131,833–144,355) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 216,023 (212,848–234,006) | 220,184 (212,208–238,589) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 42,206 (41,991–42,309) | 53,440 (53,134–54,003) | — |
| FrankenPHP worker (warm, embedded) | on | — | 70,947 (35,400–71,189) | 64,258 (64,036–65,003) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 38,063 (37,182–38,513) | 38,975 (38,920–39,247) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 144,656 (144,500–146,407) | 129,549 (126,941–130,550) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 139,944 (134,315–149,653) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 172,595 (166,176–175,880) | 173,858 (160,998–175,334) | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 93,304 (91,069–94,106) | 95,118 (94,924–96,285) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 209,912 (198,870–218,945) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,127 (26,866–27,395) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 38,634 (38,235–38,715) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 41,548 (41,042–41,737) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 120,141 (119,499–122,461) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 151,456 (149,565–152,882) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 147,584 (145,556–149,676) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 137,849 (134,350–143,486) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 212,520 (208,100–227,974) | 215,439 (212,102–236,539) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 42,153 (41,176–42,517) | 53,739 (53,147–53,801) | — |
| FrankenPHP worker (warm, embedded) | on | — | 71,636 (70,875–72,050) | 65,013 (64,454–65,848) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 37,595 (37,209–38,399) | 38,468 (38,134–38,918) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 143,638 (141,461–144,299) | 132,570 (129,858–136,112) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 135,855 (133,541–144,577) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 165,197 (162,127–169,445) | 159,958 (158,085–178,201) | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 103,412 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 221,478 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 27,590 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 39,140 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 42,582 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 123,948 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 152,660 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 147,805 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 138,959 | 12 | — | on | 128 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 220,716 | 32 | — | on | 128 |
| RoadRunner worker (warm, pipe) | 53,739 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 71,636 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 40,172 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 144,656 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 146,030 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 175,853 | 12 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | 93,304 | 95,118 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | 212,520 | 215,439 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | 42,153 | 53,739 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 71,636 | 65,013 | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | 37,595 | 38,468 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | 143,638 | 132,570 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | 165,197 | 159,958 | — | w=12 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 0.590 (0.570–0.592) | 0.593 (0.576–0.600) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.294 (0.290–0.316) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.130 (2.080–2.160) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.430 (1.400–1.430) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1.440 (1.430–1.450) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.319 (0.313–0.329) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.345 (0.344–0.355) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.348 (0.341–0.355) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 0.490 (0.464–0.509) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.297 (0.290–0.306) | 0.286 (0.279–0.294) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 1.380 (1.380–1.380) | 0.980 (0.970–0.990) | — |
| FrankenPHP worker (warm, embedded) | on | — | 0.795 (0.793–0.798) | 0.930 (0.920–0.930) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 1.440 (1.440–1.460) | 1.430 (1.410–1.440) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 0.345 (0.342–0.352) | 0.354 (0.347–0.361) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.420 (0.410–0.444) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.320 (0.319–0.331) | 0.326 (0.316–0.342) | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 1.110 (1.100–1.150) | 1.090 (1.080–1.110) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.498 (0.484–0.538) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 4.330 (4.260–4.410) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.860 (2.840–2.920) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.580 (2.570–2.600) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.441 (0.440–0.454) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.639 (0.636–0.654) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.624 (0.613–0.652) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 0.823 (0.796–0.846) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.470 (0.451–0.479) | 0.451 (0.434–0.491) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 2.750 (2.730–2.770) | 2.040 (2.020–2.060) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.540 (1.520–1.560) | 1.750 (1.750–1.760) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 3.010 (2.990–3.050) | 2.800 (2.780–2.820) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 0.692 (0.672–0.708) | 0.745 (0.714–0.753) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.799 (0.783–0.870) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.610 (0.601–0.636) | 0.618 (0.612–0.670) | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 2.520 (2.490–2.540) | 2.250 (2.230–2.320) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.740 (0.691–0.792) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 9.370 (9.250–9.590) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.460 (6.390–6.560) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.630 (5.620–5.710) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.709 (0.703–0.719) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.370 (1.310–1.390) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.500 (1.480–1.510) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.790 (1.660–1.830) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.950 (0.890–1.000) | 0.930 (0.870–1.000) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 5.840 (5.830–5.870) | 4.410 (4.360–4.430) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.230 (3.220–3.240) | 3.620 (3.580–3.630) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 6.550 (6.460–6.700) | 6.230 (6.200–6.260) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 1.140 (1.100–1.160) | 1.750 (1.720–1.790) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 1.780 (1.670–1.840) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.310 (1.300–1.370) | 1.310 (1.290–1.410) | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 4.040 (4.000–4.130) | 3.620 (3.610–3.630) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.900 (0.890–1.040) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 14.380 (14.240–14.530) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.920 (9.920–10.030) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.050 (9.010–9.150) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.000 (0.960–1.010) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.750 (1.710–1.800) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.300 (2.230–2.340) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 2.670 (2.570–2.750) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.480 (1.380–1.490) | 1.450 (1.350–1.510) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 8.960 (8.890–9.170) | 6.800 (6.780–6.860) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.010 (4.980–5.040) | 5.570 (5.490–5.610) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10.130 (9.900–10.250) | 9.750 (9.640–9.870) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 1.400 (1.400–1.510) | 2.640 (2.530–2.670) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 2.790 (2.630–2.870) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 2.100 (2.060–2.150) | 2.180 (1.940–2.200) | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 1.350 (1.330–1.350) | 1.380 (1.360–1.470) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.930 (0.930–0.970) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 7.760 (7.610–7.790) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.770 (3.720–3.810) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.020 (2.990–3.170) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 3.350 (3.020–3.450) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.880 (1.820–1.920) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.850 (1.810–1.930) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.110 (1.010–1.150) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.030 (0.970–1.170) | 0.970 (0.930–1.070) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 2.490 (2.480–2.510) | 4.120 (4.010–4.280) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.420 (2.400–2.440) | 3.120 (3.080–5.340) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 3.330 (3.250–3.430) | 5.430 (5.340–5.580) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 1.860 (1.840–1.940) | 2.100 (2.060–2.140) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.910 (0.890–1.000) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.834 (0.810–0.860) | 0.860 (0.825–0.880) | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 3.620 (3.570–3.780) | 2.610 (2.590–2.690) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.460 (1.360–1.510) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.150 (17.840–18.350) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 13.020 (12.860–13.230) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.380 (7.220–7.460) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 15.950 (15.840–16.840) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.360 (3.270–3.640) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.760 (3.520–3.910) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.820 (1.680–85.620) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.880 (1.670–2.000) | 1.610 (1.570–2.050) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 4.600 (4.570–4.640) | 5.770 (5.740–5.930) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.170 (4.060–4.200) | 4.960 (4.900–5.080) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 4.800 (4.770–4.820) | 6.730 (6.690–6.750) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 2.800 (2.680–2.920) | 3.060 (2.960–3.210) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 1.450 (1.430–1.520) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.460 (1.420–1.590) | 1.480 (1.440–1.610) | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 12.380 (12.320–12.560) | 9.530 (8.930–9.630) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 18.520 (17.560–19.750) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.010 (40.790–42.860) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 34.150 (33.870–34.400) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.420 (25.100–25.560) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44.910 (44.540–45.280) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 12.570 (11.810–15.140) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.940 (5.800–6.040) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 14.440 (3.340–180.710) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 3.830 (3.250–4.040) | 3.540 (3.330–3.840) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 8.110 (8.070–8.220) | 8.140 (8.110–8.290) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.290 (7.160–7.570) | 8.030 (7.970–8.180) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 8.580 (8.360–8.810) | 10.360 (10.310–10.590) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 7.340 (7.220–7.630) | 5.040 (4.860–5.280) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 2.710 (2.620–3.100) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 3.150 (3.040–3.240) | 3.080 (3.050–3.460) | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 21.670 (21.450–22.110) | 18.400 (18.090–28.980) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 44.270 (42.270–47.260) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 63.970 (63.270–64.700) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 55.130 (54.680–55.730) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 44.270 (43.870–45.010) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 75.640 (73.960–76.450) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 41.280 (38.990–44.580) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 9.370 (8.240–11.180) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 5.120 (4.770–5.250) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 76.530 (5.460–174.290) | 5.420 (5.160–76.510) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 11.560 (11.480–11.880) | 10.950 (10.890–11.130) | — |
| FrankenPHP worker (warm, embedded) | on | — | 10.125 (9.940–10.220) | 10.520 (10.460–10.680) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 12.360 (12.210–12.450) | 14.220 (14.030–14.240) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 13.620 (13.350–14.090) | 7.110 (6.970–7.150) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 4.510 (4.450–4.960) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 5.140 (4.890–5.350) | 5.180 (4.420–5.370) | — |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 176,348 | 217,610 | 221,478 | 209,912 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 27,590 | 27,574 | 27,308 | 27,127 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 123,948 | 123,101 | 121,729 | 120,141 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 113,424 | 138,959 | 134,733 | 137,849 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 169,529 | 212,294 | 216,023 | 212,520 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 94,924 | 97,778 | 94,181 | 93,304 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 39,036 | 39,140 | 38,623 | 38,634 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 128,364 | 148,824 | 152,660 | 151,456 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 175,584 | 220,716 | 220,184 | 215,439 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 128,141 | 138,499 | 144,656 | 143,638 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 162,249 | 173,302 | 173,858 | 159,958 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 94,513 | 103,412 | 98,051 | 95,118 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 39,544 | 42,582 | 42,015 | 41,548 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 128,058 | 146,664 | 147,805 | 147,584 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.7 | 827.4 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.7 | 1,461.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.7 | 323.4 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.3 | 427.8 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 71.9 | 680.1 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.4 | 1,080.0 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.0 | 238.1 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 488.6 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 889.4 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 86.0 | 444.4 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.3 | 390.3 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.6 | 852.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.6 | 805.4 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.9 | 2,057.3 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.0 | 120.0 | 120.0 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.5 | 130.5 | 130.5 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 89.0 | 1,058.2 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.3 | 2,034.6 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 87.2 | 1,035.4 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 102.3 | 1,731.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 82.8 | 459.0 | 4.6 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 82.0 | 448.0 | 4.1 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.2 | 918.4 | 2.5 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.7 | 64: 118.7 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.3 | 32: 101.6 | 19.3 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 372.6 | 32: 843.9 | 471.3 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.0 | 8: 130.5 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 89.0 | 64: 120.3 | 31.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 87.2 | 64: 102.3 | 15.1 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 82.0 | 32: 101.2 | 19.2 | 20 | 1.0 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.2 | 1,006.1 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.8 | 1,909.5 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 94.9 | 439.2 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.2 | 445.2 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 104.9 | 1,038.2 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.6 | 1,989.3 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.8 | 442.7 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 105.2 | 1,038.6 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.3 | 1,986.4 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 129.5 | 500.3 | 9.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 115.8 | 488.2 | 8.3 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 143.0 | 1,064.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 390.8 | 824.3 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.6 | 2,080.2 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 148.2 | 148.3 | 148.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 161.0 | 161.0 | 161.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.2 | 1,064.8 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,042.8 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,069.3 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 126.6 | 2,042.8 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 90.2 | 481.6 | 5.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 85.4 | 474.7 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 115.4 | 1,072.4 | 3.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.2 | 64: 157.8 | 39.6 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 115.8 | 32: 143.0 | 27.2 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 390.8 | 32: 867.6 | 476.8 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 148.2 | 8: 161.0 | 12.8 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.2 | 64: 126.5 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 126.6 | 30.9 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 85.4 | 32: 115.4 | 30.0 | 20 | 1.5 |

## Integrity checks

**1 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 4 | on | 384 | 3 | FAIL | 0 |


## C2 — Home

`/` — The landing page, rendered by a template, with no database access.

# Worker / opcache / concurrency matrix

Every arm on one server host (the load generator runs on a separate client host
when `CLIENT_SSH` is set, client -> network -> server), through one harness, so
a difference between two rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-attach-cache` | volucer attach + HTTP cache (disk, hit/origin mix) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-prefork-cache` | volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) |
| `swoole-upstream` | volucer upstream -> Swoole BASE (warm origin) |
| `swoole-upstream-cache` | volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |
| `fpm-cache` | nginx fastcgi_cache + php-fpm (hit/origin mix) |
| `nginx-swoole` | nginx -> Swoole BASE (warm origin, HTTP proxy) |
| `nginx-swoole-cache` | nginx proxy_cache -> Swoole BASE (hit/origin mix) |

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
`pm.max_children` for `fpm`, Swoole's worker count for `nginx-swoole`
(nginx's own front workers are the separate `NGINX_WORKERS`), and
**threads** — not processes — for `frankenphp`, which is a single OS
process at every setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 76,074 (75,630–77,513) | 76,149 (74,591–76,303) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 146,230 (141,944–146,529) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,308 (19,242–19,724) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,524 (27,313–27,629) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 27,848 (27,654–28,128) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 88,225 (87,075–88,776) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 97,138 (96,745–97,669) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 97,038 (96,139–98,431) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 97,472 (95,760–100,251) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 151,485 (147,229–156,356) | 149,145 (143,928–153,354) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 33,578 (33,422–33,963) | 40,866 (40,701–40,907) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,556 (22,755–25,806) | 22,167 (21,699–22,449) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 25,106 (24,969–25,358) | 24,749 (24,654–24,822) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 91,207 (90,190–93,472) | 88,697 (87,632–90,210) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 106,843 (105,368–108,303) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 137,582 (136,284–140,042) | 137,922 (131,970–145,095) | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 76,590 (74,788–77,594) | 82,524 (81,583–84,286) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 184,045 (177,053–184,583) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,289 (19,045–19,508) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,434 (27,269–27,704) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,311 (29,229–29,557) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 86,782 (86,376–87,598) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 110,683 (108,033–112,565) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 108,226 (107,857–109,270) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 119,234 (117,795–119,781) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 186,902 (181,306–188,756) | 185,826 (180,167–195,816) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 33,621 (33,244–33,798) | 40,617 (40,176–40,728) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,919 (25,705–26,054) | 22,442 (22,241–22,781) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 24,961 (24,780–25,303) | 25,526 (25,471–25,860) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 102,026 (99,811–102,558) | 93,265 (92,327–94,038) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 119,321 (115,255–120,893) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 145,314 (142,656–151,967) | 146,193 (143,096–157,777) | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 74,333 (74,140–75,322) | 79,011 (78,293–79,438) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 185,673 (172,101–189,632) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,291 (19,036–19,405) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,237 (27,105–27,329) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,070 (29,029–29,236) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 86,267 (85,962–87,119) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 110,719 (107,781–111,541) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 108,995 (108,189–110,240) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 122,624 (121,454–124,663) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 193,875 (188,250–199,489) | 200,648 (197,144–205,735) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 33,831 (33,587–34,094) | 40,821 (40,800–41,055) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,950 (25,591–26,415) | 22,254 (22,048–22,627) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 24,783 (24,655–24,917) | 25,402 (25,175–25,419) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 102,146 (101,786–103,549) | 93,998 (93,628–95,415) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 119,217 (114,161–121,578) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 146,413 (145,207–152,273) | 152,538 (142,912–159,386) | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 72,723 (72,291–73,950) | 78,366 (77,243–78,876) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 183,352 (177,940–187,999) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,079 (18,839–19,209) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,112 (26,936–27,228) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 28,696 (28,585–28,863) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 86,116 (85,552–86,464) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 110,322 (109,544–110,702) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 108,819 (108,484–110,260) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 124,532 (121,781–124,832) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 191,253 (189,119–193,075) | 203,464 (190,230–214,258) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 34,136 (33,864–34,465) | 41,190 (41,144–41,323) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,591 (25,248–25,908) | 22,253 (21,991–22,364) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 24,551 (24,468–24,869) | 24,870 (24,641–25,057) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 100,934 (100,166–101,364) | 98,365 (96,809–98,603) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 116,136 (112,630–120,021) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 144,276 (140,034–154,954) | 153,872 (141,269–162,773) | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 82,524 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 185,673 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 19,308 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 27,524 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 29,311 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 88,225 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 110,719 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 108,995 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 124,532 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 203,464 | 32 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 41,190 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 25,950 | 4 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 25,526 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 102,146 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 119,321 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 153,872 | 32 | — | on | 384 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | 72,723 | 78,366 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | 191,253 | 203,464 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | 34,136 | 41,190 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 25,591 | 22,253 | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | 24,551 | 24,870 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | 100,934 | 98,365 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | 144,276 | 153,872 | — | w=32 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 0.732 (0.720–0.737) | 0.736 (0.732–0.749) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.355 (0.349–0.367) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 3.050 (2.990–3.070) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.020 (2.000–2.020) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.050 (2.040–2.070) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.392 (0.374–0.398) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.438 (0.433–0.441) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.435 (0.423–0.449) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 0.566 (0.548–0.582) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.333 (0.320–0.345) | 0.337 (0.327–0.352) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 1.710 (1.690–1.720) | 1.280 (1.280–1.290) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.260 (2.230–2.310) | 2.550 (2.520–2.610) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 2.290 (2.270–2.310) | 2.240 (2.230–2.260) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 0.451 (0.440–0.468) | 0.437 (0.431–0.442) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.524 (0.512–0.533) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.385 (0.378–0.390) | 0.385 (0.363–0.402) | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 1.410 (1.390–1.450) | 1.360 (1.340–1.380) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.578 (0.571–0.615) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.210 (6.150–6.270) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.170 (4.120–4.200) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.660 (3.620–3.680) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.604 (0.591–0.610) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.810 (0.780–0.838) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.815 (0.800–0.825) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 0.920 (0.900–0.930) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.544 (0.528–0.555) | 0.542 (0.513–0.564) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 3.430 (3.400–3.460) | 2.680 (2.670–2.710) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.510 (4.480–4.550) | 5.170 (5.090–5.210) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 4.710 (4.640–4.740) | 4.370 (4.360–4.470) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 0.900 (0.880–0.970) | 1.040 (1.030–1.060) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.970 (0.950–1.010) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.738 (0.706–0.750) | 0.731 (0.674–0.747) | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 3.230 (3.190–3.250) | 2.820 (2.800–2.870) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.837 (0.779–0.940) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.230 (13.120–13.340) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.170 (9.150–9.220) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.250 (8.210–8.290) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.990 (0.980–1.000) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.520 (1.480–1.580) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.030 (2.020–2.060) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.900 (1.830–1.990) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.080 (1.050–1.110) | 1.030 (1.010–1.050) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 7.280 (7.210–7.340) | 5.780 (5.740–5.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.610 (9.420–9.740) | 11.120 (10.950–11.240) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10.080 (10.020–10.130) | 9.600 (9.570–9.710) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 1.570 (1.540–1.610) | 2.420 (2.400–2.450) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 2.080 (2.030–2.160) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.550 (1.480–1.560) | 1.480 (1.420–1.580) | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 5.190 (5.110–5.240) | 4.460 (4.420–4.530) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.010 (0.950–1.070) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 20.380 (20.280–20.670) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14.130 (14.050–14.220) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 13.190 (13.100–13.220) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.410 (1.400–1.450) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.080 (2.040–2.110) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.080 (3.050–3.160) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 2.920 (2.880–2.990) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.700 (1.640–1.720) | 1.580 (1.490–1.730) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 11.100 (10.990–11.190) | 8.900 (8.860–8.910) | — |
| FrankenPHP worker (warm, embedded) | on | — | 14.870 (14.710–15.110) | 17.100 (16.990–17.310) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 15.550 (15.380–15.620) | 15.150 (15.000–15.220) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 2.030 (2.020–2.090) | 3.520 (3.480–3.620) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 3.240 (3.060–3.350) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 2.410 (2.220–2.510) | 2.250 (2.130–2.500) | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 1.770 (1.700–1.780) | 1.770 (1.730–1.820) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.150 (1.130–1.170) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10.340 (10.290–10.460) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 5.630 (5.580–5.640) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.170 (4.110–4.210) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 6.400 (6.210–6.470) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.730 (2.720–2.770) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.760 (2.720–2.770) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.400 (1.370–1.420) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.130 (1.080–1.200) | 1.130 (1.110–1.290) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 3.020 (2.980–3.070) | 4.660 (4.590–4.850) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.740 (3.690–954.400) | 4.820 (4.770–4.950) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 4.370 (4.300–4.420) | 6.740 (6.600–6.790) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 2.810 (2.780–2.860) | 3.370 (3.330–3.390) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 1.210 (1.140–1.240) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.040 (1.000–1.060) | 1.020 (1.000–1.090) | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 4.930 (4.760–5.050) | 3.300 (3.190–3.400) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.840 (1.770–2.140) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 23.600 (23.400–23.880) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 18.000 (17.840–18.330) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 12.050 (11.990–12.380) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 24.070 (23.450–24.220) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.220 (6.130–6.970) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.790 (5.630–5.940) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 2.970 (2.540–3.250) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 2.330 (1.880–2.440) | 2.050 (1.880–2.520) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 5.430 (5.380–5.440) | 7.220 (7.160–7.340) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.490 (6.430–6.550) | 7.850 (7.740–7.920) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 6.830 (6.680–6.940) | 9.730 (9.290–10.040) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 4.650 (4.630–4.700) | 5.000 (4.920–5.080) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 1.910 (1.830–2.030) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.800 (1.730–1.890) | 1.830 (1.680–1.880) | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 15.810 (15.600–16.040) | 11.340 (10.880–11.480) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 22.500 (21.390–23.060) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 52.360 (51.940–53.100) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 47.350 (46.790–47.550) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 39.090 (38.310–39.480) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 64.360 (63.880–65.970) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 40.130 (38.580–40.420) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 8.990 (8.880–9.280) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 5.340 (4.660–6.030) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 4.170 (3.750–4.720) | 4.190 (3.810–4.950) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 9.690 (9.570–9.780) | 10.010 (9.940–10.040) | — |
| FrankenPHP worker (warm, embedded) | on | — | 12.060 (11.850–12.450) | 14.440 (14.310–14.760) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 12.510 (12.320–12.590) | 15.470 (15.340–15.530) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 12.150 (11.760–12.230) | 7.720 (7.610–7.880) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 3.640 (3.330–3.730) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 3.690 (3.490–3.870) | 3.740 (3.420–3.840) | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 27.300 (27.030–27.750) | 22.120 (21.400–22.540) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 50.590 (47.740–53.700) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 81.210 (80.340–83.270) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 76.750 (76.580–77.170) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 67.370 (65.990–68.340) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 104.560 (103.130–106.540) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 81.570 (80.510–82.460) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 19.860 (15.420–21.230) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 7.440 (6.990–8.160) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 6.200 (5.960–6.470) | 6.340 (5.410–6.680) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 13.690 (13.540–13.890) | 13.370 (13.240–13.530) | — |
| FrankenPHP worker (warm, embedded) | on | — | 17.900 (17.510–18.210) | 20.750 (20.710–21.100) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 17.910 (17.720–18.250) | 21.090 (21.030–21.440) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 21.000 (20.700–21.090) | 11.210 (11.100–12.540) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 5.590 (5.190–6.230) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 5.930 (5.190–6.160) | 5.510 (5.130–6.230) | — |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 146,230 | 184,045 | 185,673 | 183,352 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 19,308 | 19,289 | 19,291 | 19,079 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 88,225 | 86,782 | 86,267 | 86,116 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 97,472 | 119,234 | 122,624 | 124,532 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 151,485 | 186,902 | 193,875 | 191,253 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 76,074 | 76,590 | 74,333 | 72,723 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 27,524 | 27,434 | 27,237 | 27,112 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 97,138 | 110,683 | 110,719 | 110,322 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 149,145 | 185,826 | 200,648 | 203,464 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 91,207 | 102,026 | 102,146 | 100,934 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 137,922 | 146,193 | 152,538 | 153,872 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 76,149 | 82,524 | 79,011 | 78,366 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 27,848 | 29,311 | 29,070 | 28,696 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 97,038 | 108,226 | 108,995 | 108,819 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.7 | 827.4 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.7 | 1,461.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.7 | 323.4 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.3 | 427.8 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 71.9 | 680.1 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.4 | 1,080.0 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.0 | 238.1 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 488.6 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 889.4 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 86.0 | 444.4 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.3 | 390.3 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.6 | 852.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.6 | 805.4 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.9 | 2,057.3 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.0 | 120.0 | 120.0 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.5 | 130.5 | 130.5 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 89.0 | 1,058.2 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.3 | 2,034.6 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 87.2 | 1,035.4 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 102.3 | 1,731.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 82.8 | 459.0 | 4.6 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 82.0 | 448.0 | 4.1 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.2 | 918.4 | 2.5 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.7 | 64: 118.7 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.3 | 32: 101.6 | 19.3 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 372.6 | 32: 843.9 | 471.3 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.0 | 8: 130.5 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 89.0 | 64: 120.3 | 31.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 87.2 | 64: 102.3 | 15.1 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 82.0 | 32: 101.2 | 19.2 | 20 | 1.0 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.2 | 1,006.1 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.8 | 1,909.5 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 94.9 | 439.2 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.2 | 445.2 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 104.9 | 1,038.2 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.6 | 1,989.3 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.8 | 442.7 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 105.2 | 1,038.6 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.3 | 1,986.4 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 129.5 | 500.3 | 9.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 115.8 | 488.2 | 8.3 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 143.0 | 1,064.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 390.8 | 824.3 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.6 | 2,080.2 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 148.2 | 148.3 | 148.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 161.0 | 161.0 | 161.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.2 | 1,064.8 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,042.8 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,069.3 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 126.6 | 2,042.8 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 90.2 | 481.6 | 5.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 85.4 | 474.7 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 115.4 | 1,072.4 | 3.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.2 | 64: 157.8 | 39.6 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 115.8 | 32: 143.0 | 27.2 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 390.8 | 32: 867.6 | 476.8 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 148.2 | 8: 161.0 | 12.8 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.2 | 64: 126.5 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 126.6 | 30.9 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 85.4 | 32: 115.4 | 30.0 | 20 | 1.5 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


## C6 — API Items

`/api/items-fast` — The ORM API request without row hydration: rows fetched as plain data, serialized as JSON.

# Worker / opcache / concurrency matrix

Every arm on one server host (the load generator runs on a separate client host
when `CLIENT_SSH` is set, client -> network -> server), through one harness, so
a difference between two rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-attach-cache` | volucer attach + HTTP cache (disk, hit/origin mix) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-prefork-cache` | volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) |
| `swoole-upstream` | volucer upstream -> Swoole BASE (warm origin) |
| `swoole-upstream-cache` | volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |
| `fpm-cache` | nginx fastcgi_cache + php-fpm (hit/origin mix) |
| `nginx-swoole` | nginx -> Swoole BASE (warm origin, HTTP proxy) |
| `nginx-swoole-cache` | nginx proxy_cache -> Swoole BASE (hit/origin mix) |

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
`pm.max_children` for `fpm`, Swoole's worker count for `nginx-swoole`
(nginx's own front workers are the separate `NGINX_WORKERS`), and
**threads** — not processes — for `frankenphp`, which is a single OS
process at every setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 60,354 (59,731–61,627) | 60,443 (59,320–61,743) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 148,277 (139,952–150,332) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,460 (10,397–10,472) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,270 (14,172–14,540) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,335 (14,297–14,545) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,495 (51,790–52,730) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 64,761 (63,726–65,218) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 63,914 (63,471–64,310) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 73,656 (69,823–74,608) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 149,026 (139,548–155,335) | 153,416 (145,930–153,877) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 30,115 (29,533–30,307) | 35,245 (35,161–35,439) | — |
| FrankenPHP worker (warm, embedded) | on | — | 44,608 (44,267–45,589) | 49,208 (48,401–49,698) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 13,532 (13,455–13,559) | 13,547 (13,419–13,705) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 65,201 (64,301–65,687) | 59,582 (59,305–59,792) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 88,159 (87,742–90,246) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 142,677 (135,148–145,488) | 140,807 (138,399–146,179) | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 60,196 (58,608–60,791) | 63,870 (63,795–64,407) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 174,617 (166,578–177,191) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,459 (10,371–10,467) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,370 (14,255–14,576) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,550 (14,334–14,568) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,500 (51,145–52,648) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 66,770 (66,083–67,475) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 67,880 (67,462–68,916) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 88,674 (87,239–89,822) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 181,700 (173,977–194,982) | 193,521 (186,975–198,387) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 30,056 (29,979–30,251) | 35,388 (35,282–35,434) | — |
| FrankenPHP worker (warm, embedded) | on | — | 44,319 (43,931–46,113) | 52,027 (51,326–52,527) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 13,517 (13,515–13,584) | 13,575 (13,312–13,711) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 66,129 (65,114–66,225) | 63,806 (63,574–64,370) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 103,974 (103,367–104,733) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 153,446 (142,648–159,125) | 154,580 (146,760–166,682) | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 59,768 (57,970–59,949) | 62,762 (62,378–63,203) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 168,889 (167,792–172,329) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,337 (10,185–10,372) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,226 (14,124–14,458) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,353 (14,155–14,507) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,570 (51,132–51,603) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 66,097 (65,863–67,489) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,225 (67,942–69,095) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 95,312 (94,147–96,796) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 202,080 (189,473–206,051) | 204,027 (202,272–221,214) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 30,333 (29,294–30,498) | 35,557 (35,467–35,794) | — |
| FrankenPHP worker (warm, embedded) | on | — | 45,366 (44,403–47,245) | 54,100 (53,741–54,140) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 13,489 (13,387–13,615) | 13,569 (13,429–13,710) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 65,095 (64,417–65,867) | 65,422 (65,287–65,732) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 109,137 (108,657–109,977) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 153,721 (147,347–161,482) | 158,067 (148,937–167,110) | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 58,997 (58,092–59,173) | 61,976 (61,921–62,244) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 168,468 (166,081–170,591) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,329 (10,255–10,383) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,204 (14,005–14,283) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,196 (14,128–14,430) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,355 (51,027–51,461) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 66,204 (65,964–67,017) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 67,747 (67,409–68,369) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 96,988 (95,085–97,954) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 196,761 (193,493–207,374) | 205,261 (197,319–210,234) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 30,185 (29,594–30,428) | 35,595 (35,494–35,638) | — |
| FrankenPHP worker (warm, embedded) | on | — | 45,781 (44,370–46,900) | 54,125 (54,038–54,846) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 13,457 (13,372–13,581) | 13,488 (13,428–13,718) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 64,433 (64,258–64,791) | 64,965 (64,522–65,629) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 110,246 (107,208–110,508) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 156,715 (149,968–165,899) | 155,228 (150,155–168,463) | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 63,870 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 174,617 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 10,460 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 14,370 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 14,550 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 52,495 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 66,770 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 68,225 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 96,988 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 205,261 | 32 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 35,595 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 54,125 | 8 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 13,575 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 66,129 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 110,246 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 158,067 | 32 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | 58,997 | 61,976 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | 196,761 | 205,261 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | 30,185 | 35,595 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 45,781 | 54,125 | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | 13,457 | 13,488 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | 64,433 | 64,965 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | 156,715 | 155,228 | — | w=12 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 0.930 (0.910–0.940) | 0.940 (0.920–0.950) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.333 (0.325–0.361) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 5.630 (5.620–5.670) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.940 (3.900–4.000) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.110 (4.050–4.130) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.471 (0.460–0.499) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.703 (0.634–0.825) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.735 (0.621–0.776) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 0.726 (0.659–0.749) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.330 (0.309–0.356) | 0.319 (0.309–0.333) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 1.930 (1.910–1.970) | 1.550 (1.540–1.570) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.260 (1.230–1.280) | 1.060 (1.050–1.070) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 4.290 (4.250–4.300) | 4.210 (4.140–4.270) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 0.555 (0.534–0.587) | 0.594 (0.567–0.628) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.570 (0.561–0.578) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.361 (0.352–0.386) | 0.367 (0.349–0.374) | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 1.780 (1.770–1.840) | 1.740 (1.720–1.760) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.540 (0.500–0.620) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 11.400 (11.390–11.510) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.170 (8.050–8.220) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.400 (7.380–7.520) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.030 (1.020–1.040) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.170 (1.130–1.190) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.250 (1.190–1.280) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.200 (1.190–1.240) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.519 (0.490–0.571) | 0.504 (0.492–0.521) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 3.880 (3.870–3.900) | 3.180 (3.170–3.190) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.590 (2.480–2.620) | 2.060 (2.030–2.080) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 8.720 (8.670–8.750) | 8.580 (8.480–8.770) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 1.150 (1.150–1.170) | 1.410 (1.370–1.430) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.880 (0.860–0.890) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.689 (0.663–0.746) | 0.683 (0.628–0.721) | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 4.120 (4.110–4.260) | 3.640 (3.580–3.680) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.786 (0.735–0.815) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 24.300 (24.280–24.690) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.620 (17.330–17.670) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 17.120 (17.030–17.380) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.000 (1.920–2.060) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.140 (2.080–2.170) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.160 (3.040–3.170) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 2.380 (2.300–2.430) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.010 (0.960–1.090) | 1.000 (0.890–1.020) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 8.190 (8.160–8.470) | 6.800 (6.760–6.820) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.420 (5.190–5.550) | 4.320 (4.300–4.320) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 18.580 (18.380–18.640) | 18.280 (18.130–18.450) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 2.380 (2.360–2.500) | 3.630 (3.570–3.670) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 1.760 (1.750–1.790) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.460 (1.390–1.530) | 1.420 (1.350–1.520) | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 6.480 (6.460–6.580) | 5.810 (5.740–5.820) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.930 (0.900–0.970) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 37.220 (36.950–37.400) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 26.950 (26.730–27.330) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 26.810 (26.420–27.010) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 7.640 (7.580–7.850) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.200 (3.200–3.230) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 4.630 (4.600–4.660) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 3.810 (3.630–3.850) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.590 (1.430–1.620) | 1.530 (1.450–1.610) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 12.600 (12.510–12.840) | 10.440 (10.440–10.460) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.240 (8.020–8.550) | 6.680 (6.620–6.710) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 28.350 (28.200–28.590) | 28.080 (27.750–28.350) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 3.430 (3.170–3.520) | 5.030 (4.780–5.260) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 2.880 (2.800–2.920) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 2.210 (2.110–2.300) | 2.230 (2.030–2.290) | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 2.170 (2.130–2.450) | 2.100 (2.070–2.310) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.290 (1.260–1.350) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.290 (18.090–19.090) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.500 (10.340–10.830) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.900 (7.770–8.080) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 14.370 (14.340–15.110) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 5.470 (5.310–5.800) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.800 (5.650–5.820) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 2.550 (1.900–2.970) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.280 (1.280–2.960) | 1.330 (1.250–1.720) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 3.160 (3.150–3.230) | 4.700 (4.580–4.760) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.420 (2.360–2.510) | 3.530 (3.520–3.630) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 6.990 (6.900–7.340) | 9.460 (9.420–11.150) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 5.230 (5.150–5.270) | 6.570 (6.510–7.220) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 2.870 (2.850–2.890) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.130 (1.080–1.170) | 1.120 (1.090–1.140) | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 7.580 (7.490–7.700) | 4.660 (4.350–4.900) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 4.790 (3.010–5.580) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.440 (41.290–41.720) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 31.330 (30.650–34.490) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.620 (25.160–26.960) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 38.840 (38.520–39.180) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 24.140 (23.220–25.460) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 11.930 (11.220–12.650) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 4.390 (3.960–4.460) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 2.170 (1.940–5.700) | 2.270 (1.980–2.510) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 5.730 (5.680–5.800) | 7.330 (7.160–7.370) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.260 (4.190–4.400) | 5.720 (5.690–5.840) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 11.480 (11.360–11.960) | 14.680 (14.330–16.330) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 10.630 (10.610–10.940) | 10.570 (9.930–10.980) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 5.310 (5.300–5.500) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.790 (1.710–1.890) | 1.840 (1.660–1.870) | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 21.520 (21.240–22.190) | 14.940 (14.350–17.280) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 29.200 (28.910–30.380) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 93.190 (92.960–94.710) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 77.880 (76.740–78.530) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 86.360 (80.820–88.770) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 93.380 (92.770–96.820) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 85.390 (82.320–86.280) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 51.500 (50.640–51.940) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 9.080 (8.140–10.410) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 4.310 (3.950–6.660) | 4.570 (4.010–6.220) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 10.500 (10.450–10.950) | 10.660 (10.590–10.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.720 (7.610–7.760) | 9.770 (9.560–9.840) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 21.470 (21.260–22.570) | 23.960 (23.820–25.540) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 23.890 (23.630–24.110) | 16.950 (16.160–17.010) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 7.410 (7.310–7.540) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 3.580 (3.460–3.820) | 3.770 (3.340–3.780) | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 35.750 (35.240–36.490) | 28.790 (28.180–30.130) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 58.060 (57.680–58.330) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 144.380 (143.710–145.500) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 125.350 (123.840–126.850) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 151.120 (146.420–156.150) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 147.880 (145.950–150.750) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 147.310 (144.530–150.420) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110.760 (106.670–113.320) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 12.970 (12.100–15.120) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 6.360 (5.810–7.820) | 6.310 (5.930–7.320) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 15.410 (15.130–15.700) | 14.740 (14.680–14.950) | — |
| FrankenPHP worker (warm, embedded) | on | — | 10.910 (10.710–11.020) | 13.190 (13.040–13.290) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 31.570 (31.200–31.790) | 33.800 (33.440–36.180) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 37.620 (37.190–37.780) | 28.990 (27.620–32.820) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 10.740 (10.530–11.110) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 5.320 (5.150–5.850) | 5.550 (4.980–5.920) | — |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 148,277 | 174,617 | 168,889 | 168,468 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 10,460 | 10,459 | 10,337 | 10,329 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 52,495 | 51,500 | 51,570 | 51,355 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 73,656 | 88,674 | 95,312 | 96,988 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 149,026 | 181,700 | 202,080 | 196,761 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 60,354 | 60,196 | 59,768 | 58,997 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 14,270 | 14,370 | 14,226 | 14,204 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 64,761 | 66,770 | 66,097 | 66,204 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 153,416 | 193,521 | 204,027 | 205,261 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 65,201 | 66,129 | 65,095 | 64,433 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 140,807 | 154,580 | 158,067 | 155,228 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 60,443 | 63,870 | 62,762 | 61,976 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 14,335 | 14,550 | 14,353 | 14,196 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 63,914 | 67,880 | 68,225 | 67,747 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.7 | 827.4 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.7 | 1,461.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.7 | 323.4 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.3 | 427.8 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 71.9 | 680.1 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.4 | 1,080.0 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.0 | 238.1 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 488.6 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 889.4 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 86.0 | 444.4 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.3 | 390.3 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.6 | 852.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.6 | 805.4 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.9 | 2,057.3 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.0 | 120.0 | 120.0 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.5 | 130.5 | 130.5 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 89.0 | 1,058.2 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.3 | 2,034.6 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 87.2 | 1,035.4 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 102.3 | 1,731.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 82.8 | 459.0 | 4.6 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 82.0 | 448.0 | 4.1 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.2 | 918.4 | 2.5 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.7 | 64: 118.7 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.3 | 32: 101.6 | 19.3 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 372.6 | 32: 843.9 | 471.3 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.0 | 8: 130.5 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 89.0 | 64: 120.3 | 31.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 87.2 | 64: 102.3 | 15.1 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 82.0 | 32: 101.2 | 19.2 | 20 | 1.0 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.2 | 1,006.1 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.8 | 1,909.5 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 94.9 | 439.2 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.2 | 445.2 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 104.9 | 1,038.2 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.6 | 1,989.3 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.8 | 442.7 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 105.2 | 1,038.6 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.3 | 1,986.4 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 129.5 | 500.3 | 9.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 115.8 | 488.2 | 8.3 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 143.0 | 1,064.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 390.8 | 824.3 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.6 | 2,080.2 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 148.2 | 148.3 | 148.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 161.0 | 161.0 | 161.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.2 | 1,064.8 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,042.8 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,069.3 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 126.6 | 2,042.8 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 90.2 | 481.6 | 5.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 85.4 | 474.7 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 115.4 | 1,072.4 | 3.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.2 | 64: 157.8 | 39.6 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 115.8 | 32: 143.0 | 27.2 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 390.8 | 32: 867.6 | 476.8 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 148.2 | 8: 161.0 | 12.8 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.2 | 64: 126.5 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 126.6 | 30.9 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 85.4 | 32: 115.4 | 30.0 | 20 | 1.5 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


## C5 — HTML Items

`/items-fast` — The ORM page without row hydration: rows fetched as plain data, rendered by a template.

# Worker / opcache / concurrency matrix

Every arm on one server host (the load generator runs on a separate client host
when `CLIENT_SSH` is set, client -> network -> server), through one harness, so
a difference between two rows is the server rather than the measurement:

| arm | what it is |
|---|---|
| `volucer-attach` | volucer attach (warm, unix relay) |
| `volucer-attach-cache` | volucer attach + HTTP cache (disk, hit/origin mix) |
| `volucer-prefork` | volucer spawn_cgi children (cold, unix) |
| `volucer-prefork-cache` | volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) |
| `swoole-upstream` | volucer upstream -> Swoole BASE (warm origin) |
| `swoole-upstream-cache` | volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) |
| `rr` | RoadRunner worker (warm, pipe) |
| `frankenphp` | FrankenPHP worker (warm, embedded) |
| `fpm` | nginx + php-fpm (cold, unix) |
| `fpm-cache` | nginx fastcgi_cache + php-fpm (hit/origin mix) |
| `nginx-swoole` | nginx -> Swoole BASE (warm origin, HTTP proxy) |
| `nginx-swoole-cache` | nginx proxy_cache -> Swoole BASE (hit/origin mix) |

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
`pm.max_children` for `fpm`, Swoole's worker count for `nginx-swoole`
(nginx's own front workers are the separate `NGINX_WORKERS`), and
**threads** — not processes — for `frankenphp`, which is a single OS
process at every setting. `proc_kind` in `matrix.tsv` records which. The rows that are
actually comparable are the ones whose *total PHP process count* matches:
`prefork` costs `workers x (children + 1)` because every socket carries a
master as well as its children, so `w=1 ch=15` is 16 PHP processes and
equals `w=16` on any one-process-per-slot arm.

## Throughput (requests/sec)

### rps at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 42,844 (42,222–43,392) | 42,616 (42,011–43,269) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 122,402 (119,235–125,697) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,647 (8,622–8,716) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,548 (11,307–11,637) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,439 (11,321–11,561) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,570 (44,240–44,831) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,371 (53,634–54,727) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 53,329 (52,260–53,471) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 38,915 (35,650–45,225) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 125,230 (114,937–128,544) | 127,327 (104,268–130,675) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 22,019 (21,764–22,219) | 25,357 (25,210–25,405) | — |
| FrankenPHP worker (warm, embedded) | on | — | 17,916 (17,627–18,222) | 18,244 (18,081–18,282) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10,832 (10,752–10,923) | 10,907 (10,821–10,935) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 54,301 (53,605–54,531) | 49,774 (49,576–50,430) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 57,558 (55,098–59,535) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 128,056 (122,334–130,870) | 123,518 (120,735–128,028) | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 42,266 (41,672–43,175) | 44,456 (44,112–45,143) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 130,488 (127,898–131,470) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,657 (8,597–8,712) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,507 (11,329–11,596) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,394 (11,315–11,506) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,338 (43,845–44,390) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,142 (54,117–55,694) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,815 (55,272–55,976) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 52,847 (49,278–58,699) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 158,887 (148,870–163,979) | 163,359 (153,993–166,010) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 22,026 (21,720–22,150) | 24,752 (24,449–24,854) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,017 (17,767–18,116) | 18,191 (18,150–18,447) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10,846 (10,670–10,881) | 10,921 (10,849–11,133) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 54,761 (54,169–55,013) | 53,096 (52,913–53,591) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 65,801 (65,054–68,041) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 143,193 (134,411–150,162) | 134,185 (132,158–144,736) | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 41,985 (41,249–42,129) | 43,539 (43,305–44,228) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 129,512 (127,204–131,165) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,598 (8,515–8,656) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,448 (11,313–11,483) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,301 (11,066–11,424) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,166 (43,815–44,433) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,655 (54,423–55,703) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,427 (55,202–56,109) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 62,612 (61,565–63,843) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 179,030 (171,564–180,104) | 177,461 (174,915–177,891) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 22,422 (22,009–22,512) | 25,247 (25,058–25,315) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,229 (18,016–18,474) | 18,277 (18,137–18,499) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10,756 (10,620–10,952) | 10,844 (10,719–10,934) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 54,141 (53,241–54,458) | 54,290 (53,937–54,376) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 70,112 (68,355–70,954) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 144,354 (137,295–146,505) | 136,556 (131,586–141,130) | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 41,479 (40,947–42,576) | 43,402 (42,730–43,791) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 127,977 (124,767–130,861) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,553 (8,474–8,558) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,309 (11,142–11,526) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,193 (11,026–11,326) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,162 (43,893–44,236) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,632 (53,940–55,635) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,442 (55,044–55,813) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 65,104 (64,446–65,629) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 181,689 (175,727–184,271) | 172,077 (168,425–174,179) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 22,298 (22,167–22,681) | 25,589 (25,325–25,723) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,166 (17,959–18,541) | 18,268 (18,033–18,352) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10,825 (10,785–10,897) | 10,892 (10,793–10,960) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 53,450 (52,752–53,831) | 53,960 (53,344–54,258) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 68,984 (67,618–70,806) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 142,542 (133,879–145,890) | 134,516 (132,618–136,968) | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 44,456 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 130,488 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 8,657 | 1 | 12 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 11,548 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 11,439 | 1 | 64 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 44,570 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,142 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,815 | 1 | 64 | on | 128 |
| volucer upstream -> Swoole BASE (warm origin) | 65,104 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 181,689 | 12 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 25,589 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 18,277 | 8 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 10,921 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 54,761 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 70,112 | 12 | — | on | 256 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 144,354 | 12 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | 41,479 | 43,402 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | 181,689 | 172,077 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | 22,298 | 25,589 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 18,166 | 18,268 | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | 10,825 | 10,892 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | 53,450 | 53,960 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | 142,542 | 134,516 | — | w=12 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 1.300 (1.290–1.320) | 1.350 (1.320–1.360) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.397 (0.385–0.419) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.800 (6.770–6.830) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.940 (4.900–5.040) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.180 (5.120–5.230) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.549 (0.536–0.583) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.940 (0.771–0.990) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.930 (0.880–1.040) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.080 (1.000–1.750) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.357 (0.337–0.373) | 0.357 (0.350–0.373) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 2.640 (2.620–2.660) | 2.180 (2.180–2.190) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.290 (3.240–3.340) | 3.180 (3.170–3.190) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 5.360 (5.320–5.400) | 5.270 (5.240–5.280) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 0.684 (0.657–0.720) | 0.735 (0.722–0.810) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 0.860 (0.848–0.880) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.389 (0.376–0.415) | 0.407 (0.386–0.419) | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 2.590 (2.540–2.640) | 2.510 (2.440–2.550) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.543 (0.521–0.555) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.740 (13.660–13.860) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.240 (10.130–10.390) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.560 (9.470–9.660) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.250 (1.240–1.250) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.400 (1.380–1.440) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.530 (1.510–1.590) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 1.950 (1.620–2.740) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.545 (0.529–0.589) | 0.567 (0.497–0.585) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 5.330 (5.290–5.400) | 4.570 (4.540–4.620) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.600 (6.550–6.680) | 6.440 (6.350–6.460) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 10.900 (10.850–11.040) | 10.710 (10.510–10.790) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 1.410 (1.380–1.460) | 1.670 (1.600–1.700) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 1.400 (1.400–1.440) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 0.718 (0.682–0.778) | 0.776 (0.709–0.788) | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 5.910 (5.900–6.020) | 5.300 (5.240–5.360) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.771 (0.764–0.784) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 29.240 (29.130–29.390) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 21.890 (21.830–22.130) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 21.950 (21.670–22.360) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.350 (2.270–2.410) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.550 (2.530–2.580) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.820 (3.740–3.870) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 3.730 (3.500–3.900) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.070 (1.020–1.200) | 1.110 (1.050–1.120) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 11.150 (11.070–11.340) | 9.690 (9.650–9.760) | — |
| FrankenPHP worker (warm, embedded) | on | — | 13.770 (13.560–13.920) | 13.570 (13.420–13.720) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 23.220 (22.880–23.480) | 22.950 (22.750–23.240) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 2.920 (2.760–2.960) | 4.450 (4.360–4.530) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 3.410 (3.130–3.490) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.550 (1.490–1.620) | 1.640 (1.580–1.710) | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 9.230 (8.990–9.350) | 8.470 (8.410–8.640) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 0.950 (0.940–0.990) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 45.080 (44.790–45.240) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.810 (33.160–34.230) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 34.080 (33.710–34.460) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 9.000 (8.960–9.080) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 4.040 (4.030–4.140) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.700 (5.660–5.790) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 5.730 (5.710–5.760) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.670 (1.610–1.840) | 1.780 (1.690–1.830) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 17.140 (16.860–17.270) | 14.760 (14.680–14.920) | — |
| FrankenPHP worker (warm, embedded) | on | — | 21.080 (20.660–21.390) | 20.770 (20.730–21.050) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 35.400 (35.100–35.480) | 35.010 (34.850–35.360) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 4.140 (3.860–4.290) | 6.110 (5.860–6.180) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 5.530 (5.450–5.590) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 2.400 (2.320–2.580) | 2.520 (2.520–2.620) | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 3.230 (3.140–3.330) | 2.880 (2.790–2.930) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 1.620 (1.590–1.800) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 22.580 (22.390–23.720) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.950 (12.720–13.140) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.590 (9.560–9.630) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 17.100 (16.950–17.580) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.730 (6.510–6.890) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 7.000 (6.840–7.450) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 5.480 (4.330–5.910) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 2.310 (1.680–4.790) | 2.010 (1.630–7.370) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 4.170 (4.120–4.210) | 5.930 (5.860–6.050) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.680 (4.570–4.850) | 5.370 (5.190–5.430) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 8.660 (8.270–8.790) | 11.210 (10.240–12.070) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 6.200 (6.080–6.370) | 7.990 (7.870–8.250) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 4.200 (3.820–4.450) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 1.330 (1.290–1.400) | 1.390 (1.350–1.580) | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 11.610 (11.270–11.870) | 6.720 (6.390–6.850) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 11.790 (11.260–12.700) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 50.890 (49.890–51.060) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 38.010 (37.120–38.400) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 31.950 (31.670–33.260) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45.240 (44.880–45.810) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 30.800 (30.180–30.970) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 14.080 (13.500–14.440) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 8.240 (7.660–9.330) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 5.440 (2.970–10.210) | 3.470 (3.220–11.570) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 7.330 (7.310–7.420) | 9.970 (9.820–10.070) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.400 (8.350–8.540) | 9.050 (8.910–9.210) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 14.050 (13.970–14.560) | 16.330 (16.120–16.640) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 12.930 (12.800–13.140) | 12.790 (12.650–13.030) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 6.320 (6.290–6.420) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 2.130 (2.050–2.140) | 2.170 (2.150–2.210) | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 30.920 (30.580–31.530) | 22.080 (21.920–22.250) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 41.890 (41.610–42.780) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 112.520 (112.160–113.380) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 96.150 (95.190–96.720) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 105.670 (104.000–108.910) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 107.420 (107.100–108.940) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 102.280 (101.400–103.360) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 67.330 (66.370–69.520) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 15.090 (12.040–17.120) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 7.350 (5.410–13.540) | 7.910 (6.510–9.840) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 13.480 (13.430–13.680) | 14.060 (13.910–14.170) | — |
| FrankenPHP worker (warm, embedded) | on | — | 16.160 (15.930–16.670) | 16.950 (16.860–17.120) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 27.100 (26.080–27.590) | 28.860 (28.120–32.560) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 28.720 (28.640–29.520) | 19.770 (18.990–21.130) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 11.020 (10.160–11.560) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 4.260 (3.950–4.360) | 4.250 (4.050–4.410) | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | 50.430 (49.470–51.580) | 41.330 (40.120–41.740) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | 73.720 (73.350–75.470) | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 176.130 (175.690–177.470) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 155.270 (152.710–156.850) | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 177.200 (175.090–190.670) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 171.040 (169.920–175.490) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 175.020 (166.810–179.040) | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 146.710 (140.390–150.450) | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | 17.380 (15.280–18.720) | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | 9.000 (8.190–10.450) | 9.170 (8.340–11.180) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | 19.690 (19.580–20.180) | 19.260 (19.140–19.410) | — |
| FrankenPHP worker (warm, embedded) | on | — | 23.990 (23.420–24.470) | 24.850 (24.630–25.530) | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | 38.850 (38.660–38.930) | 41.250 (40.650–42.460) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | 45.450 (44.970–46.200) | 34.580 (34.460–35.500) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | 16.340 (15.280–16.850) | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | 6.400 (6.260–6.900) | 6.570 (6.220–6.860) | — |

## opcache

Every cell in this run was measured with opcache **on**, which is the
production case and the only one where a shared OPcache segment can exist —
so the ON/OFF ratio is not a column here.
The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)
has the ON/OFF ratio for the arms both runs share.

## Shape comparisons

### Shape comparisons at concurrency 64

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=12 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 122,402 | 130,488 | 129,512 | 127,977 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 8,647 | 8,657 | 8,598 | 8,553 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 44,570 | 44,338 | 44,166 | 44,162 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 38,915 | 52,847 | 62,612 | 65,104 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 125,230 | 158,887 | 179,030 | 181,689 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 42,844 | 42,266 | 41,985 | 41,479 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 11,548 | 11,507 | 11,448 | 11,309 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 54,371 | 55,142 | 54,655 | 54,632 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 127,327 | 163,359 | 177,461 | 172,077 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 54,301 | 54,761 | 54,141 | 53,450 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 123,518 | 134,185 | 136,556 | 134,516 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 42,616 | 44,456 | 43,539 | 43,402 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 11,439 | 11,394 | 11,301 | 11,193 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 53,329 | 55,815 | 55,427 | 55,442 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.7 | 827.4 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.7 | 1,461.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.7 | 323.4 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.3 | 427.8 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 71.9 | 680.1 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.4 | 1,080.0 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.0 | 238.1 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 488.6 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 889.4 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 86.0 | 444.4 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.3 | 390.3 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.6 | 852.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.6 | 805.4 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.9 | 2,057.3 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.0 | 120.0 | 120.0 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.5 | 130.5 | 130.5 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 89.0 | 1,058.2 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.3 | 2,034.6 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 87.2 | 1,035.4 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 102.3 | 1,731.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 82.8 | 459.0 | 4.6 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 82.0 | 448.0 | 4.1 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.2 | 918.4 | 2.5 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.7 | 64: 118.7 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.3 | 32: 101.6 | 19.3 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 372.6 | 32: 843.9 | 471.3 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.0 | 8: 130.5 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 89.0 | 64: 120.3 | 31.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 87.2 | 64: 102.3 | 15.1 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 82.0 | 32: 101.2 | 19.2 | 20 | 1.0 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.2 | 1,006.1 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.8 | 1,909.5 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 94.9 | 439.2 | 6.8 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.2 | 445.2 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 104.9 | 1,038.2 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.6 | 1,989.3 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.8 | 442.7 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 105.2 | 1,038.6 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.3 | 1,986.4 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 129.5 | 500.3 | 9.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 115.8 | 488.2 | 8.3 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 143.0 | 1,064.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 390.8 | 824.3 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.6 | 2,080.2 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 148.2 | 148.3 | 148.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 161.0 | 161.0 | 161.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.2 | 1,064.8 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,042.8 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,069.3 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 126.6 | 2,042.8 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 90.2 | 481.6 | 5.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 85.4 | 474.7 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 115.4 | 1,072.4 | 3.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.2 | 64: 157.8 | 39.6 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 115.8 | 32: 143.0 | 27.2 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 390.8 | 32: 867.6 | 476.8 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 148.2 | 8: 161.0 | 12.8 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.2 | 64: 126.5 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 126.6 | 30.9 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 85.4 | 32: 115.4 | 30.0 | 20 | 1.5 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


