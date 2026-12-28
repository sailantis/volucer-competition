# 4 endpoints, 20 arms, PHP 8.5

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
| `volucer-embedded` | volucer embedded PHP (no hop, lanes) |
| `volucer-embedded-cache` | volucer embedded PHP + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork` | volucer embedded NTS prefork (no hop, forked workers) |
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.6/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.6/full-20-arms/memory.tsv`.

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

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 95,647 (91,827–99,424) | 97,186 (96,143–99,059) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 177,854 (175,217–182,678) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,660 (27,002–28,240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,600 (38,764–40,427) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 40,234 (39,482–40,489) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 125,594 (123,538–127,820) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 129,767 (128,235–133,675) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 129,792 (128,852–134,702) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 118,481 (111,183–122,013) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 176,824 (170,961–179,010) | — | — | 172,674 (157,671–185,537) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 41,665 (41,534–42,516) | — | — | 53,094 (52,768–53,728) | — |
| FrankenPHP worker (warm, embedded) | on | — | 65,810 (65,465–66,182) | 57,139 (56,326–58,065) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,814 (38,570–39,244) | 37,802 (37,452–39,445) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 127,809 (126,989–131,904) | 122,709 (121,657–126,157) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 129,416 (127,540–130,764) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 164,002 (155,885–167,317) | — | — | 165,697 (157,095–169,223) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 154,895 (146,753–160,577) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 190,044 (186,405–200,482) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 150,754 (146,915–154,179) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 200,601 (199,432–208,068) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 50,542 (50,313–51,904) | 50,594 (50,253–51,105) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 49,102 (48,177–50,598) | 48,255 (47,797–49,218) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 49,421 (49,212–50,115) | 48,658 (47,936–49,054) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 131,196 (129,770–131,905) | 123,953 (122,496–130,568) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 97,333 (94,548–98,401) | 105,204 (104,448–105,945) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 219,861 (211,464–222,172) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,767 (26,559–27,906) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,487 (38,935–40,375) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,749 (42,199–43,134) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 123,555 (122,567–126,054) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 150,007 (149,061–153,252) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 147,695 (145,919–150,241) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 141,491 (138,857–146,849) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 223,184 (203,690–230,767) | — | — | 214,178 (208,035–227,354) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 41,917 (41,585–43,009) | — | — | 53,308 (53,154–53,833) | — |
| FrankenPHP worker (warm, embedded) | on | — | 68,464 (67,857–68,894) | 61,156 (60,346–62,080) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,467 (38,359–39,019) | 39,846 (39,741–41,648) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 138,905 (137,682–141,486) | 129,335 (129,138–133,395) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 139,537 (134,763–140,005) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 171,220 (165,706–180,922) | — | — | 170,805 (158,276–182,088) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 191,524 (189,340–200,024) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,669 (220,517–252,249) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 203,493 (201,894–210,544) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 294,050 (284,039–302,974) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 53,949 (52,838–54,451) | 53,161 (52,634–53,834) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 50,702 (49,557–51,645) | 49,976 (49,113–51,442) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,138 (50,567–51,914) | 52,687 (52,182–53,428) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 151,352 (148,659–153,391) | 148,299 (147,867–150,469) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 93,983 (91,057–96,282) | 97,159 (96,129–98,902) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 214,026 (210,803–218,372) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,693 (26,980–28,469) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 38,984 (38,413–40,194) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,275 (41,528–42,763) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 123,444 (121,517–125,769) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 153,345 (151,760–155,298) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 149,489 (148,934–152,890) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 146,940 (142,509–149,945) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 225,246 (208,758–231,732) | — | — | 227,484 (213,097–232,132) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 42,205 (41,925–43,668) | — | — | 53,619 (53,529–54,405) | — |
| FrankenPHP worker (warm, embedded) | on | — | 71,333 (70,579–71,712) | 64,029 (63,980–65,528) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 37,977 (37,746–38,423) | 38,981 (38,850–39,809) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 144,510 (143,224–148,232) | 129,897 (127,868–134,367) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 139,660 (135,219–143,847) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 170,852 (165,317–181,576) | — | — | 169,703 (161,980–183,722) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 200,771 (196,337–218,276) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 233,598 (226,928–255,831) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 245,245 (238,311–249,106) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 372,420 (358,822–377,253) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 56,354 (55,917–56,838) | 55,897 (55,696–56,881) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 50,346 (49,977–51,285) | 50,763 (49,642–52,280) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,447 (50,547–52,585) | 52,874 (52,316–53,576) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 148,166 (147,314–149,854) | 149,709 (145,850–150,285) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 93,777 (91,576–96,586) | 96,446 (95,483–97,596) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 210,248 (207,164–216,400) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,482 (26,829–28,060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 38,646 (38,054–39,723) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 41,804 (41,505–42,575) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 122,713 (120,798–124,008) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 152,310 (149,999–153,078) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 150,538 (146,954–151,766) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 143,781 (141,712–145,572) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 225,906 (212,030–233,273) | — | — | 223,363 (214,915–231,205) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 42,780 (41,949–42,980) | — | — | 53,600 (53,574–54,326) | — |
| FrankenPHP worker (warm, embedded) | on | — | 71,877 (70,176–73,225) | 65,090 (64,275–66,443) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 36,964 (36,766–38,210) | 38,669 (37,619–39,843) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 143,320 (141,609–144,325) | 134,329 (131,170–136,311) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 136,811 (134,183–138,212) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 163,621 (162,862–174,144) | — | — | 168,823 (162,980–183,490) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 213,452 (200,463–221,174) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,816 (227,194–257,093) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 256,279 (254,402–261,026) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 398,836 (382,591–403,473) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 60,062 (59,469–60,898) | 60,051 (59,261–60,627) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 49,722 (48,762–51,148) | 51,034 (49,731–53,168) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,370 (51,034–52,065) | 52,555 (52,338–53,957) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 150,138 (148,824–150,405) | 144,863 (143,461–148,709) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 105,204 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 219,861 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 27,767 | 1 | 12 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 39,600 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 42,749 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 125,594 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 153,345 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 150,538 | 1 | 64 | on | 384 |
| volucer upstream -> Swoole BASE (warm origin) | 146,940 | 12 | — | on | 256 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 227,484 | 32 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 53,619 | 32 | — | on | 256 |
| FrankenPHP worker (warm, embedded) | 71,877 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 39,846 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 144,510 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 139,660 | 12 | — | on | 256 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 171,220 | 12 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 213,452 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 234,816 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 256,279 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 398,836 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 60,062 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 51,034 | 16 | — | on | 384 |
| ePHPm per_request (one PHP thread per request) | 52,874 | 24 | — | on | 256 |
| ePHPm worker (warm, one boot per worker) | 151,352 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 93,777 | 96,446 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 225,906 | — | — | 223,363 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 42,780 | — | — | 53,600 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 71,877 | 65,090 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 36,964 | 38,669 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 143,320 | 134,329 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 163,621 | — | — | 168,823 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 60,062 | 60,051 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 49,722 | 51,034 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 51,370 | 52,555 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 150,138 | 144,863 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.589 (0.565–0.616) | 0.573 (0.563–0.580) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.289 (0.284–0.296) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.130 (2.080–2.180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.400 (1.370–1.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1.420 (1.410–1.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.309 (0.302–0.319) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.337 (0.317–0.366) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.335 (0.327–0.338) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.470 (0.453–0.473) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.293 (0.284–0.298) | — | — | 0.295 (0.270–0.299) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.380 (1.350–1.380) | — | — | 0.970 (0.960–0.980) | — |
| FrankenPHP worker (warm, embedded) | on | — | 0.793 (0.787–0.798) | 0.920 (0.900–0.930) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 1.460 (1.450–1.480) | 1.450 (1.380–1.460) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.347 (0.334–0.356) | 0.354 (0.342–0.362) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.437 (0.430–0.445) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.326 (0.315–0.342) | — | — | 0.320 (0.312–0.339) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.357 (0.344–0.368) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.279 (0.265–0.284) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.360 (0.353–0.370) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.258 (0.247–0.259) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 0.960 (0.930–0.970) | 0.910 (0.900–0.920) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.120 (1.100–1.150) | 1.090 (1.060–1.120) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.080 (1.060–1.090) | 1.030 (1.030–1.050) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.396 (0.395–0.400) | 0.416 (0.397–0.422) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.120 (1.100–1.150) | 1.060 (1.060–1.080) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.493 (0.471–0.517) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 4.310 (4.290–4.500) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.840 (2.780–2.880) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.570 (2.550–2.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.439 (0.419–0.444) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.640 (0.618–0.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.617 (0.581–0.646) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.803 (0.767–0.819) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.445 (0.439–0.496) | — | — | 0.454 (0.437–0.485) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.760 (2.690–2.780) | — | — | 2.020 (2.000–2.030) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.540 (1.530–1.550) | 1.750 (1.730–1.770) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 3.030 (2.980–3.040) | 2.820 (2.680–2.820) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.698 (0.685–0.706) | 0.737 (0.712–0.745) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.837 (0.833–0.880) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.628 (0.593–0.652) | — | — | 0.631 (0.589–0.679) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.591 (0.555–0.595) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.464 (0.438–0.501) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.537 (0.522–0.542) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.354 (0.341–0.360) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.960 (1.940–2.000) | 1.950 (1.910–1.970) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.220 (2.130–2.260) | 2.200 (2.160–2.210) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 2.180 (2.150–2.200) | 2.000 (1.960–2.010) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.742 (0.733–0.755) | 0.753 (0.746–0.755) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.530 (2.470–2.610) | 2.280 (2.220–2.300) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.754 (0.725–0.774) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 9.210 (8.940–9.500) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.410 (6.200–6.470) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.610 (5.550–5.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.696 (0.680–0.705) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.350 (1.310–1.360) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.480 (1.460–1.490) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.650 (1.610–1.670) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.920 (0.890–1.000) | — | — | 0.910 (0.890–0.980) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.840 (5.650–5.890) | — | — | 4.390 (4.320–4.400) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.220 (3.200–3.250) | 3.640 (3.550–3.650) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.550 (6.470–6.610) | 6.230 (6.090–6.250) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.170 (1.090–1.180) | 1.750 (1.700–1.780) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.780 (1.730–1.870) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.340 (1.240–1.380) | — | — | 1.350 (1.230–1.400) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.210 (1.090–1.230) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.010 (0.920–1.050) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.930 (0.920–0.950) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.599 (0.575–0.617) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.220 (4.200–4.260) | 4.220 (4.150–4.230) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.850 (4.800–4.950) | 4.820 (4.620–4.950) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.730 (4.630–4.810) | 4.470 (4.400–4.520) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.600 (1.580–1.610) | 1.580 (1.580–1.620) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.000 (3.880–4.100) | 3.570 (3.530–3.640) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.900 (0.830–0.950) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 14.180 (13.920–14.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.930 (9.660–10.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.030 (8.840–9.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.970 (0.960–0.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.730 (1.680–1.780) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.270 (2.120–2.330) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.580 (2.550–2.610) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.390 (1.330–1.550) | — | — | 1.390 (1.360–1.460) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.850 (8.800–9.000) | — | — | 6.790 (6.720–6.810) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.970 (4.860–5.090) | 5.560 (5.450–5.610) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.290 (9.990–10.370) | 9.710 (9.420–10.000) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.420 (1.360–1.500) | 2.600 (2.540–2.650) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.800 (2.740–2.880) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.120 (1.980–2.130) | — | — | 2.030 (1.890–2.140) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.730 (1.680–1.840) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.480 (1.360–1.560) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.360 (1.350–1.390) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.850 (0.842–0.900) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.520 (5.300–5.610) | 5.610 (5.440–5.770) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.550 (7.320–7.740) | 7.270 (6.910–7.490) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.300 (7.200–7.350) | 7.010 (6.810–7.030) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.430 (2.420–2.450) | 2.480 (2.430–2.500) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.320 (1.290–1.400) | 1.360 (1.320–1.410) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.960 (0.860–0.980) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 7.680 (7.420–7.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.730 (3.630–3.790) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.960 (2.950–2.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 3.400 (3.040–3.610) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.870 (1.820–1.880) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.890 (1.830–1.900) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.080 (1.050–1.280) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.980 (0.930–1.010) | — | — | 0.960 (0.900–1.830) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.480 (2.470–2.520) | — | — | 4.080 (3.940–4.100) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.450 (2.400–2.480) | 3.110 (3.030–3.160) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 3.320 (3.250–3.360) | 5.450 (5.390–5.530) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.860 (1.800–1.890) | 2.100 (2.040–2.160) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.930 (0.816–0.990) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.870 (0.815–0.900) | — | — | 0.850 (0.795–0.900) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.860 (0.803–0.940) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.802 (0.716–0.804) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.920 (0.860–0.940) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.757 (0.740–0.795) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.060 (4.030–4.090) | 4.930 (4.910–4.980) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.730 (3.080–3.790) | 4.410 (4.110–4.640) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.000 (3.980–4.050) | 4.420 (4.380–4.420) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.400 (1.340–1.420) | 1.540 (1.390–1.570) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.610 (3.590–3.860) | 2.570 (2.480–2.600) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.480 (1.440–1.540) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 17.920 (17.390–18.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.870 (12.630–12.950) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.390 (7.310–7.490) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 15.890 (15.480–16.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.300 (3.190–3.390) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.630 (3.520–3.970) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.850 (1.750–1.950) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.630 (1.520–1.760) | — | — | 1.800 (1.530–2.030) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.580 (4.480–4.620) | — | — | 5.740 (5.720–5.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.140 (4.060–4.180) | 4.970 (4.870–5.020) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.830 (4.740–4.840) | 6.800 (6.660–6.870) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.770 (2.650–2.830) | 3.100 (2.960–3.190) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.470 (1.380–1.530) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.530 (1.440–1.550) | — | — | 1.530 (1.410–1.630) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.330 (1.240–1.390) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.230 (1.040–1.360) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.520 (1.470–1.610) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.100 (1.090–1.270) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.140 (5.080–5.200) | 6.050 (5.960–6.280) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 5.580 (5.330–6.360) | 6.310 (6.100–6.680) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.370 (5.340–5.430) | 6.640 (6.570–6.740) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.830 (1.770–1.920) | 1.940 (1.870–1.960) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 12.440 (12.060–12.970) | 9.420 (9.190–9.730) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 18.710 (18.200–19.320) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.190 (40.660–41.780) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.770 (32.710–34.520) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.040 (24.620–25.330) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44.850 (44.030–45.850) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 12.890 (11.770–15.640) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.760 (5.470–6.320) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.260 (3.170–3.560) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.330 (3.220–4.160) | — | — | 3.610 (3.160–4.140) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.130 (7.830–8.190) | — | — | 8.120 (8.070–8.230) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.230 (7.110–7.450) | 8.150 (7.890–8.430) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.590 (8.470–8.620) | 10.550 (10.360–10.650) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 7.430 (7.160–7.530) | 5.050 (4.920–5.120) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.870 (2.660–2.950) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.160 (2.900–3.260) | — | — | 3.220 (2.870–3.430) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.350 (2.310–2.420) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.130 (2.080–2.330) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.520 (3.140–3.720) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.820 (1.690–1.960) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.780 (7.730–7.800) | 8.420 (8.280–8.630) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.120 (8.810–10.920) | 10.520 (9.690–10.950) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.160 (8.050–8.280) | 9.540 (9.520–9.700) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.870 (3.770–4.100) | 3.950 (3.860–4.180) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 21.740 (21.030–22.170) | 18.220 (17.880–18.460) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 43.890 (41.800–44.920) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 63.830 (62.720–64.530) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 54.950 (53.260–55.830) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 43.920 (43.310–44.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 73.930 (73.020–74.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 43.780 (42.680–47.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 10.750 (8.300–15.100) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.640 (4.480–4.930) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.360 (5.190–5.750) | — | — | 5.310 (4.930–5.850) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.490 (11.360–11.690) | — | — | 10.920 (10.760–11.160) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.950 (9.780–10.050) | 10.540 (10.420–10.670) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.620 (12.190–12.670) | 14.070 (13.660–14.480) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.720 (13.570–13.970) | 7.220 (7.020–7.240) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 4.210 (4.080–4.840) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 5.160 (4.880–5.250) | — | — | 5.040 (4.420–5.270) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.470 (3.410–3.850) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.720 (3.530–5.390) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.610 (4.070–4.720) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 2.590 (2.410–2.610) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.130 (14.880–16.510) | 15.160 (13.870–15.180) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 13.790 (13.590–14.440) | 14.710 (14.370–15.360) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.810 (10.710–10.980) | 12.350 (12.220–12.420) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.120 (4.840–5.200) | 5.960 (5.550–6.180) | — | — |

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

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**1 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| FrankenPHP worker (warm, embedded) (w=4) | 57,139 | 61,156 | 64,029 | 65,090 |
| volucer embedded PHP (no hop, lanes) (w=12) | 154,895 | 191,524 | 200,771 | 213,452 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 190,044 | 234,669 | 233,598 | 234,816 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 50,594 | 53,161 | 55,897 | 60,051 |
| ePHPm per_request (one PHP thread per request) (w=16) | 48,658 | 52,687 | 52,874 | 52,555 |
| ePHPm worker (warm, one boot per worker) (w=16) | 123,953 | 148,299 | 149,709 | 144,863 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 150,754 | 203,493 | 245,245 | 256,279 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 200,601 | 294,050 | 372,420 | 398,836 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 177,854 | 219,861 | 214,026 | 210,248 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 27,660 | 27,767 | 27,693 | 27,482 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 125,594 | 123,555 | 123,444 | 122,713 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 118,481 | 141,491 | 146,940 | 143,781 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 176,824 | 223,184 | 225,246 | 225,906 |
| volucer embedded NTS prefork, per_request mode (w=12) | 49,102 | 50,702 | 50,346 | 49,722 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 129,416 | 139,537 | 139,660 | 136,811 |
| volucer embedded NTS prefork, per_request mode (w=16) | 48,255 | 49,976 | 50,763 | 51,034 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 95,647 | 97,333 | 93,983 | 93,777 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 39,600 | 39,487 | 38,984 | 38,646 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 129,767 | 150,007 | 153,345 | 152,310 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 172,674 | 214,178 | 227,484 | 223,363 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 127,809 | 138,905 | 144,510 | 143,320 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 165,697 | 170,805 | 169,703 | 168,823 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 97,186 | 105,204 | 97,159 | 96,446 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 40,234 | 42,749 | 42,275 | 41,804 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 129,792 | 147,695 | 149,489 | 150,538 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.3 | 829.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.3 | 1,468.4 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.5 | 326.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.8 | 433.1 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.6 | 684.3 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.8 | 1,083.4 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.2 | 240.7 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 491.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 891.3 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.1 | 437.2 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 391.6 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 100.9 | 855.1 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.8 | 809.7 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.4 | 2,067.8 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 121.7 | 121.7 | 121.7 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.3 | 131.3 | 131.3 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,063.9 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.1 | 2,044.1 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,036.3 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.0 | 1,719.8 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.4 | 463.6 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.5 | 444.4 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.1 | 931.2 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.5 | 70.1 | 64.5 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 62.9 | 327.9 | 5.2 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 59.1 | 315.8 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.5 | 61.1 | 55.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.7 | 65.3 | 59.7 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 58.0 | 346.8 | 4.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 64.8 | 440.9 | 3.6 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.6 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.0 | 109.4 | 107.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.3 | 64: 119.3 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 100.9 | 18.9 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.8 | 32: 844.4 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 121.7 | 8: 131.3 | 9.6 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.1 | 31.6 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.0 | 14.6 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.5 | 32: 101.1 | 20.6 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.5 | 16: 59.7 | 4.2 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 58.0 | 16: 64.8 | 6.8 | 4 | 1.7 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 107.0 | 10.8 | 8 | 1.3 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.0 | 1,007.4 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.9 | 1,915.2 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 18 | 92.1 | 437.4 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.7 | 449.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.8 | 1,047.3 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.0 | 2,007.2 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.6 | 448.5 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.8 | 1,047.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 2,003.0 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.5 | 498.6 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.9 | 488.9 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 138.5 | 1,054.4 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 391.2 | 827.9 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.2 | 2,090.5 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 150.4 | 150.4 | 150.4 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 163.1 | 163.1 | 163.1 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.1 | 1,070.6 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.4 | 2,053.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.4 | 1,072.4 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 128.1 | 2,049.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.7 | 484.1 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.1 | 477.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,082.7 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.0 | 87.6 | 82.0 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.3 | 73.0 | 67.3 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 78.5 | 344.7 | 6.5 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.7 | 348.5 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.5 | 75.2 | 69.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 73.9 | 79.6 | 73.9 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 71.1 | 363.5 | 5.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 79.1 | 465.8 | 4.4 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 104.1 | 106.5 | 104.1 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.5 | 121.0 | 118.5 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.0 | 64: 157.9 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.9 | 32: 138.5 | 26.6 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 391.2 | 32: 867.2 | 476.0 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 150.4 | 8: 163.1 | 12.7 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.1 | 64: 126.4 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.4 | 64: 128.1 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.1 | 32: 113.6 | 29.5 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.5 | 16: 73.9 | 4.4 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 71.1 | 16: 79.1 | 8.0 | 4 | 2.0 |
| ePHPm per_request (one PHP thread per request) | on | 16: 104.1 | 24: 118.5 | 14.4 | 8 | 1.8 |
| ePHPm worker (warm, one boot per worker) | on | 16: 115.7 | 24: 131.4 | 15.7 | 8 | 2.0 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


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
| `volucer-embedded` | volucer embedded PHP (no hop, lanes) |
| `volucer-embedded-cache` | volucer embedded PHP + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork` | volucer embedded NTS prefork (no hop, forked workers) |
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.6/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.6/full-20-arms/memory.tsv`.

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

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 76,127 (74,393–78,719) | 76,810 (76,235–78,403) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 148,297 (143,829–154,607) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,409 (19,215–19,965) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,442 (27,118–28,139) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 28,310 (27,496–28,634) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 89,615 (88,407–90,666) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 98,036 (96,880–99,422) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 98,530 (97,744–101,308) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 97,654 (95,488–101,579) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 149,305 (142,698–161,620) | — | — | 147,311 (140,077–157,978) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 33,745 (33,362–34,070) | — | — | 41,031 (40,631–41,891) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,807 (25,306–26,237) | 22,311 (22,132–22,871) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 24,980 (24,832–25,489) | 24,787 (24,490–25,466) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 91,935 (91,534–94,651) | 88,638 (88,334–91,202) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 109,396 (108,362–112,414) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 138,627 (131,514–142,343) | — | — | 145,127 (134,794–147,868) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 128,799 (123,313–135,125) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 161,808 (153,613–165,159) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 121,918 (115,693–124,463) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 171,206 (160,576–171,482) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 33,143 (32,804–33,763) | 33,068 (31,796–33,129) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 32,895 (32,047–34,071) | 32,161 (31,892–32,861) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,441 (33,940–34,693) | 33,949 (33,843–34,567) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 108,776 (105,723–111,017) | 105,507 (100,924–108,421) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 77,442 (75,639–78,365) | 81,942 (81,090–85,868) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 181,667 (176,239–187,999) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,306 (19,248–19,828) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,464 (27,148–28,109) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,690 (29,194–30,170) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 87,650 (86,794–89,496) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 111,971 (110,403–112,949) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 109,487 (107,875–110,098) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 118,574 (117,357–120,370) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 185,208 (180,198–187,910) | — | — | 187,479 (181,911–196,529) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 33,706 (33,426–34,633) | — | — | 40,569 (40,263–41,315) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,151 (25,531–26,423) | 22,408 (22,335–22,986) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 24,875 (24,473–25,308) | 25,574 (25,481–26,291) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 101,266 (99,849–103,982) | 92,457 (90,835–94,352) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 122,513 (119,390–125,293) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 146,653 (132,528–155,935) | — | — | 156,193 (144,752–158,756) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 164,525 (162,132–170,858) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 199,860 (189,511–213,961) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 157,350 (152,135–160,264) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 233,886 (223,785–235,806) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 34,686 (33,914–35,219) | 34,304 (33,922–34,891) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 32,765 (32,349–33,409) | 33,214 (32,841–34,147) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,483 (34,278–34,976) | 35,183 (35,008–35,706) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 127,849 (123,659–129,087) | 127,074 (123,634–128,242) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 75,478 (74,141–76,943) | 79,348 (78,601–81,175) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 184,512 (182,214–189,176) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,314 (18,612–19,916) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,263 (26,961–27,895) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,438 (29,031–29,672) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 87,616 (85,044–88,631) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 111,382 (111,102–112,634) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110,792 (109,264–112,255) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 125,168 (123,809–125,818) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 195,440 (187,981–198,939) | — | — | 193,993 (188,894–202,639) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,080 (33,688–35,057) | — | — | 40,947 (40,623–41,928) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,204 (25,612–26,607) | 22,589 (22,036–23,153) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 24,694 (24,376–25,185) | 25,293 (25,157–25,703) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 100,956 (100,313–102,707) | 95,445 (92,211–96,667) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 120,110 (112,360–124,558) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 143,961 (141,339–163,704) | — | — | 158,256 (145,584–160,177) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 176,540 (174,033–180,291) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 211,604 (198,698–235,281) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 184,104 (174,838–187,896) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 289,236 (280,548–306,132) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 34,952 (34,052–35,614) | 34,861 (34,100–35,722) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 32,476 (32,087–34,901) | 33,121 (32,698–33,895) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,382 (34,149–35,020) | 35,351 (35,021–35,860) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 126,817 (125,072–129,833) | 126,171 (125,157–126,852) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 75,225 (73,983–75,493) | 77,611 (77,063–79,531) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 182,120 (178,151–190,329) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,176 (18,730–19,882) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 26,919 (26,697–27,475) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 28,960 (28,789–29,553) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 86,735 (85,608–88,180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 110,553 (110,212–112,270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110,323 (109,907–111,110) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 125,628 (125,438–126,681) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 195,311 (189,850–197,794) | — | — | 199,253 (179,603–205,055) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,193 (33,967–35,368) | — | — | 41,357 (40,849–41,610) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,632 (25,193–26,384) | 22,299 (21,818–22,946) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 24,424 (24,198–25,227) | 24,980 (24,699–25,941) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 100,363 (99,432–101,486) | 98,321 (97,250–100,039) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 117,378 (97,196–122,354) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 139,374 (139,214–157,279) | — | — | 158,074 (149,955–159,342) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 179,720 (177,977–182,119) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 207,123 (200,289–226,969) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 193,279 (186,128–195,027) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 318,328 (308,328–320,598) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38,214 (38,016–38,712) | 38,256 (37,469–39,135) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 32,372 (32,155–32,961) | 33,052 (32,878–33,902) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,285 (33,927–34,744) | 34,948 (34,739–35,835) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 125,613 (122,736–127,694) | 124,489 (122,485–125,632) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 81,942 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 184,512 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 19,409 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 27,464 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 29,690 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 89,615 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 111,971 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 110,792 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 125,628 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 199,253 | 32 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 41,357 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 26,204 | 4 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 25,574 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 101,266 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 122,513 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 158,256 | 32 | — | on | 256 |
| volucer embedded PHP (no hop, lanes) | 179,720 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 211,604 | 8 | — | on | 256 |
| volucer embedded NTS prefork (no hop, forked workers) | 193,279 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 318,328 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 38,256 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 33,214 | 16 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 35,351 | 24 | — | on | 256 |
| ePHPm worker (warm, one boot per worker) | 127,849 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 75,225 | 77,611 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 195,311 | — | — | 199,253 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 34,193 | — | — | 41,357 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 25,632 | 22,299 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 24,424 | 24,980 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 100,363 | 98,321 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 139,374 | — | — | 158,074 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 38,214 | 38,256 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 32,372 | 33,052 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 34,285 | 34,948 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 125,613 | 124,489 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.736 (0.715–0.750) | 0.731 (0.717–0.742) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.350 (0.332–0.364) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 3.020 (2.950–3.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.010 (1.960–2.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.020 (2.010–2.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.376 (0.357–0.392) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.434 (0.416–0.452) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.421 (0.401–0.430) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.579 (0.543–0.586) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.341 (0.313–0.357) | — | — | 0.345 (0.317–0.372) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.700 (1.680–1.720) | — | — | 1.280 (1.250–1.280) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.240 (2.210–2.290) | 2.540 (2.480–2.570) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 2.310 (2.270–2.320) | 2.240 (2.180–2.260) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.440 (0.418–0.452) | 0.440 (0.423–0.443) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.510 (0.499–0.518) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.383 (0.372–0.403) | — | — | 0.361 (0.358–0.395) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.428 (0.408–0.444) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.326 (0.323–0.346) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.450 (0.441–0.474) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.300 (0.298–0.322) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.610 (1.570–1.620) | 1.520 (1.510–1.570) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.680 (1.630–1.790) | 1.620 (1.520–1.710) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.570 (1.550–1.590) | 1.460 (1.430–1.470) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.478 (0.468–0.493) | 0.490 (0.477–0.513) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.400 (1.380–1.430) | 1.360 (1.320–1.400) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.578 (0.548–0.611) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.210 (6.040–6.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.160 (4.070–4.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.600 (3.550–3.670) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.593 (0.561–0.601) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.784 (0.769–0.816) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.802 (0.793–0.812) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.930 (0.900–0.960) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.545 (0.522–0.556) | — | — | 0.541 (0.500–0.556) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.420 (3.330–3.450) | — | — | 2.680 (2.630–2.710) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.480 (4.430–4.590) | 5.180 (5.040–5.200) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.730 (4.640–4.810) | 4.410 (4.300–4.420) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.900 (0.870–0.930) | 1.030 (0.990–1.050) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.940 (0.930–0.970) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.731 (0.688–0.811) | — | — | 0.680 (0.673–0.743) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.664 (0.637–0.693) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.537 (0.497–0.570) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.697 (0.685–0.720) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.441 (0.435–0.458) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.240 (3.190–3.310) | 3.180 (3.130–3.220) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.460 (3.440–3.590) | 3.490 (3.390–3.590) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.280 (3.240–3.300) | 3.050 (2.990–3.050) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.880 (0.870–0.900) | 0.880 (0.870–0.900) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.190 (3.110–3.250) | 2.810 (2.730–2.840) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.841 (0.829–0.890) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.190 (12.790–13.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.160 (8.950–9.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.150 (8.090–8.280) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.970 (0.960–1.010) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.500 (1.460–1.510) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.040 (1.950–2.060) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.910 (1.840–1.920) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.070 (1.050–1.090) | — | — | 1.090 (1.050–1.140) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.230 (7.030–7.310) | — | — | 5.770 (5.640–5.820) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.520 (9.350–9.720) | 10.950 (10.660–11.240) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.100 (9.920–10.250) | 9.640 (9.460–9.710) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.630 (1.590–1.670) | 2.370 (2.330–2.500) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.060 (2.030–2.170) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.560 (1.380–1.610) | — | — | 1.420 (1.410–1.570) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.330 (1.290–1.350) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.120 (1.020–1.190) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.190 (1.170–1.310) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.743 (0.709–0.780) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.000 (6.850–7.180) | 6.960 (6.770–7.130) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.500 (6.910–7.740) | 7.130 (7.020–7.220) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.140 (7.030–7.190) | 6.770 (6.670–6.850) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.880 (1.830–1.890) | 1.870 (1.860–1.880) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.010 (5.010–5.120) | 4.490 (4.380–4.520) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.020 (0.960–1.130) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 20.320 (19.570–20.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14.220 (13.950–14.370) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 13.040 (12.810–13.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.430 (1.410–1.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.050 (2.030–2.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.040 (3.010–3.050) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.870 (2.800–2.930) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.650 (1.620–1.650) | — | — | 1.670 (1.530–1.900) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.080 (10.720–11.160) | — | — | 8.850 (8.790–8.970) | — |
| FrankenPHP worker (warm, embedded) | on | — | 14.890 (14.480–15.150) | 17.040 (16.530–17.390) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 15.630 (15.140–15.770) | 15.070 (14.460–15.230) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.060 (1.950–2.070) | 3.510 (3.450–3.600) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.140 (3.080–3.830) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.490 (2.180–2.510) | — | — | 2.150 (2.140–2.330) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.020 (1.990–2.030) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.710 (1.540–1.760) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.750 (1.740–1.820) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.040 (1.040–1.080) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.180 (8.990–9.270) | 9.130 (9.000–9.380) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 11.570 (11.280–11.780) | 11.510 (11.120–11.850) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.020 (10.870–11.150) | 10.640 (10.370–10.700) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.910 (2.870–2.960) | 2.890 (2.860–2.910) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.740 (1.620–1.830) | 1.700 (1.650–1.750) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.110 (1.050–1.130) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10.450 (10.140–10.520) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 5.590 (5.510–5.630) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.140 (4.050–4.260) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 6.410 (6.040–6.740) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.730 (2.680–2.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.730 (2.700–2.780) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.360 (1.300–1.450) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.170 (1.040–1.270) | — | — | 1.270 (1.110–1.320) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.990 (2.960–3.040) | — | — | 4.610 (4.590–4.740) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.700 (3.620–3.760) | 4.810 (4.680–4.860) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.370 (4.300–4.410) | 6.700 (6.580–6.970) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.840 (2.810–3.070) | 3.390 (3.350–3.500) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.190 (1.160–1.250) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.030 (1.000–1.110) | — | — | 1.050 (0.970–1.060) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.060 (1.020–1.180) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.920 (0.860–1.000) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.110 (1.090–1.340) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.980 (0.920–1.010) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.670 (4.660–4.690) | 5.930 (5.830–6.100) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.390 (3.950–4.530) | 5.820 (5.610–6.220) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.490 (5.450–5.600) | 6.650 (6.540–6.830) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.680 (1.630–1.770) | 1.760 (1.690–1.870) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.780 (4.720–4.970) | 3.240 (3.080–4.150) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.910 (1.830–2.070) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 23.330 (22.800–23.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 18.020 (17.480–18.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 12.020 (11.910–12.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 23.910 (23.130–24.180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.690 (5.680–7.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.680 (5.600–5.890) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.800 (2.580–3.230) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.250 (1.890–2.700) | — | — | 2.030 (1.830–2.350) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.360 (5.200–5.480) | — | — | 7.270 (7.010–7.350) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.450 (6.320–6.540) | 7.870 (7.730–7.910) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.810 (6.750–6.900) | 9.360 (9.100–9.520) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.880 (4.580–5.160) | 5.120 (4.970–5.490) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.900 (1.830–1.950) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.840 (1.680–1.980) | — | — | 1.800 (1.670–1.830) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.180 (1.800–2.550) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.440 (1.360–1.560) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.000 (1.980–2.030) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.390 (1.360–1.470) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.410 (6.410–6.550) | 7.450 (7.200–7.510) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.320 (7.150–7.870) | 8.040 (7.450–9.840) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.140 (7.030–7.160) | 8.870 (8.800–8.990) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.240 (2.200–2.340) | 2.240 (2.230–2.370) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 15.510 (15.310–15.760) | 11.050 (10.890–11.740) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 22.340 (20.710–22.780) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 51.780 (50.510–53.690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 47.450 (46.080–47.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 38.960 (38.500–39.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 62.810 (61.750–65.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 39.860 (38.380–40.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 9.060 (8.870–9.720) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.090 (4.510–5.900) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.310 (3.980–4.490) | — | — | 4.410 (4.200–5.040) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 9.570 (9.300–9.760) | — | — | 9.970 (9.740–10.060) | — |
| FrankenPHP worker (warm, embedded) | on | — | 11.980 (11.830–12.140) | 14.320 (14.170–14.540) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.530 (12.230–12.590) | 15.540 (15.380–15.640) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 12.160 (11.820–12.420) | 7.880 (7.740–7.960) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.490 (3.140–4.480) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.800 (3.360–4.220) | — | — | 3.470 (3.340–3.790) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.070 (3.590–4.230) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.340 (2.310–2.840) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.370 (4.090–4.580) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 2.350 (2.230–2.610) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.350 (10.190–10.700) | 11.110 (10.920–11.440) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 14.090 (13.410–15.150) | 15.160 (15.100–16.050) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.030 (10.860–11.190) | 12.680 (12.600–12.790) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.210 (4.080–4.470) | 4.730 (4.560–4.880) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 26.600 (26.350–26.930) | 22.090 (21.610–22.750) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 51.560 (46.800–53.510) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 81.540 (78.090–82.320) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 77.200 (75.540–78.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 66.900 (65.590–67.390) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 102.950 (101.620–104.180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 81.620 (80.380–82.240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 20.120 (18.030–23.610) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 7.750 (6.500–8.450) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.270 (6.130–6.840) | — | — | 6.320 (5.520–6.960) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.660 (13.290–13.930) | — | — | 13.410 (13.290–13.650) | — |
| FrankenPHP worker (warm, embedded) | on | — | 17.790 (17.350–18.020) | 20.870 (20.420–21.280) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.230 (17.510–18.460) | 20.810 (20.310–21.320) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 21.040 (20.570–21.170) | 11.360 (11.110–11.970) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.840 (5.450–7.780) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.130 (5.360–6.260) | — | — | 5.260 (5.060–6.180) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.550 (5.370–5.600) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.890 (4.250–5.410) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.800 (5.620–6.010) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.270 (3.100–3.330) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.590 (19.480–128.350) | 21.670 (21.050–23.680) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 19.880 (19.360–20.380) | 22.240 (19.390–23.460) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 15.020 (14.790–15.170) | 16.560 (16.170–16.920) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.770 (5.600–6.380) | 7.100 (6.660–7.550) | — | — |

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

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**1 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| FrankenPHP worker (warm, embedded) (w=4) | 22,311 | 22,408 | 22,589 | 22,299 |
| volucer embedded PHP (no hop, lanes) (w=12) | 128,799 | 164,525 | 176,540 | 179,720 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 161,808 | 199,860 | 211,604 | 207,123 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 33,068 | 34,304 | 34,861 | 38,256 |
| ePHPm per_request (one PHP thread per request) (w=16) | 33,949 | 35,183 | 35,351 | 34,948 |
| ePHPm worker (warm, one boot per worker) (w=16) | 105,507 | 127,074 | 126,171 | 124,489 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 121,918 | 157,350 | 184,104 | 193,279 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 171,206 | 233,886 | 289,236 | 318,328 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 148,297 | 181,667 | 184,512 | 182,120 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 19,409 | 19,306 | 19,314 | 19,176 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 89,615 | 87,650 | 87,616 | 86,735 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 97,654 | 118,574 | 125,168 | 125,628 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 149,305 | 185,208 | 195,440 | 195,311 |
| volucer embedded NTS prefork, per_request mode (w=12) | 32,895 | 32,765 | 32,476 | 32,372 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 109,396 | 122,513 | 120,110 | 117,378 |
| volucer embedded NTS prefork, per_request mode (w=16) | 32,161 | 33,214 | 33,121 | 33,052 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 76,127 | 77,442 | 75,478 | 75,225 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 27,442 | 27,464 | 27,263 | 26,919 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 98,036 | 111,971 | 111,382 | 110,553 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 147,311 | 187,479 | 193,993 | 199,253 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 91,935 | 101,266 | 100,956 | 100,363 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 145,127 | 156,193 | 158,256 | 158,074 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 76,810 | 81,942 | 79,348 | 77,611 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 28,310 | 29,690 | 29,438 | 28,960 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 98,530 | 109,487 | 110,792 | 110,323 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.3 | 829.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.3 | 1,468.4 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.5 | 326.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.8 | 433.1 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.6 | 684.3 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.8 | 1,083.4 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.2 | 240.7 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 491.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 891.3 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.1 | 437.2 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 391.6 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 100.9 | 855.1 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.8 | 809.7 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.4 | 2,067.8 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 121.7 | 121.7 | 121.7 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.3 | 131.3 | 131.3 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,063.9 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.1 | 2,044.1 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,036.3 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.0 | 1,719.8 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.4 | 463.6 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.5 | 444.4 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.1 | 931.2 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.5 | 70.1 | 64.5 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 62.9 | 327.9 | 5.2 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 59.1 | 315.8 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.5 | 61.1 | 55.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.7 | 65.3 | 59.7 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 58.0 | 346.8 | 4.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 64.8 | 440.9 | 3.6 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.6 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.0 | 109.4 | 107.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.3 | 64: 119.3 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 100.9 | 18.9 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.8 | 32: 844.4 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 121.7 | 8: 131.3 | 9.6 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.1 | 31.6 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.0 | 14.6 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.5 | 32: 101.1 | 20.6 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.5 | 16: 59.7 | 4.2 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 58.0 | 16: 64.8 | 6.8 | 4 | 1.7 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 107.0 | 10.8 | 8 | 1.3 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.0 | 1,007.4 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.9 | 1,915.2 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 18 | 92.1 | 437.4 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.7 | 449.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.8 | 1,047.3 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.0 | 2,007.2 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.6 | 448.5 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.8 | 1,047.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 2,003.0 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.5 | 498.6 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.9 | 488.9 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 138.5 | 1,054.4 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 391.2 | 827.9 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.2 | 2,090.5 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 150.4 | 150.4 | 150.4 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 163.1 | 163.1 | 163.1 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.1 | 1,070.6 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.4 | 2,053.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.4 | 1,072.4 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 128.1 | 2,049.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.7 | 484.1 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.1 | 477.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,082.7 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.0 | 87.6 | 82.0 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.3 | 73.0 | 67.3 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 78.5 | 344.7 | 6.5 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.7 | 348.5 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.5 | 75.2 | 69.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 73.9 | 79.6 | 73.9 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 71.1 | 363.5 | 5.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 79.1 | 465.8 | 4.4 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 104.1 | 106.5 | 104.1 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.5 | 121.0 | 118.5 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.0 | 64: 157.9 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.9 | 32: 138.5 | 26.6 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 391.2 | 32: 867.2 | 476.0 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 150.4 | 8: 163.1 | 12.7 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.1 | 64: 126.4 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.4 | 64: 128.1 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.1 | 32: 113.6 | 29.5 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.5 | 16: 73.9 | 4.4 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 71.1 | 16: 79.1 | 8.0 | 4 | 2.0 |
| ePHPm per_request (one PHP thread per request) | on | 16: 104.1 | 24: 118.5 | 14.4 | 8 | 1.8 |
| ePHPm worker (warm, one boot per worker) | on | 16: 115.7 | 24: 131.4 | 15.7 | 8 | 2.0 |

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
| `volucer-embedded` | volucer embedded PHP (no hop, lanes) |
| `volucer-embedded-cache` | volucer embedded PHP + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork` | volucer embedded NTS prefork (no hop, forked workers) |
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.6/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.6/full-20-arms/memory.tsv`.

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

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,902 (61,420–62,105) | 60,925 (60,783–63,305) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 147,089 (144,432–152,445) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,433 (10,260–10,677) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,394 (14,317–14,482) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,637 (14,354–14,759) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,551 (51,774–52,834) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 65,428 (64,890–65,985) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 64,241 (63,082–65,434) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 75,766 (67,495–83,249) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 149,716 (147,692–156,164) | — | — | 148,372 (141,535–161,823) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,215 (29,806–31,004) | — | — | 35,401 (35,219–35,900) | — |
| FrankenPHP worker (warm, embedded) | on | — | 45,610 (44,959–46,210) | 49,487 (48,670–50,367) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,400 (13,354–13,833) | 13,505 (13,431–13,950) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,047 (64,409–66,119) | 59,665 (58,260–60,884) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 89,530 (87,446–93,051) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 141,714 (134,364–146,898) | — | — | 145,728 (144,314–149,582) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 108,495 (105,893–111,561) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 165,155 (160,991–173,669) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 96,275 (92,670–97,919) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 163,446 (159,652–168,587) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,147 (16,038–16,276) | 16,638 (16,413–16,874) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,264 (15,136–15,297) | 15,153 (15,104–15,393) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,703 (16,604–16,941) | 17,282 (17,058–17,544) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 87,369 (86,158–88,880) | 86,902 (85,535–87,838) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 60,636 (59,880–62,263) | 65,283 (63,821–67,095) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 176,720 (174,034–177,506) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,383 (10,305–10,646) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,586 (14,398–14,617) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,706 (14,424–14,937) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,748 (51,275–53,131) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,402 (66,802–68,237) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,334 (67,402–69,293) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 90,190 (85,204–92,940) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 190,802 (189,126–193,117) | — | — | 190,065 (184,278–198,683) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,028 (29,670–30,989) | — | — | 35,521 (35,366–35,856) | — |
| FrankenPHP worker (warm, embedded) | on | — | 45,574 (45,249–46,443) | 51,844 (51,580–53,156) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,431 (13,173–13,811) | 13,625 (13,448–14,008) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,428 (64,588–65,966) | 64,175 (63,043–65,199) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 102,792 (101,530–107,433) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 154,942 (142,560–160,821) | — | — | 159,224 (155,207–165,904) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 124,306 (121,481–126,561) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 204,613 (198,184–219,149) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 113,467 (109,673–114,983) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 227,259 (212,540–230,415) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,168 (16,075–16,377) | 16,836 (16,703–17,079) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,163 (15,108–15,427) | 15,465 (15,269–15,561) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,810 (16,769–17,045) | 17,635 (17,551–17,845) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 102,024 (101,636–104,642) | 103,171 (100,976–104,288) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 60,548 (59,361–61,678) | 62,925 (62,265–65,406) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 174,107 (170,967–176,137) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,308 (10,266–10,458) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,424 (14,393–14,481) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,553 (14,470–14,825) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,398 (51,241–52,191) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,366 (66,237–67,983) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,412 (68,235–70,453) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 96,304 (94,780–97,042) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 199,841 (195,900–205,055) | — | — | 206,825 (195,478–219,854) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,328 (30,298–31,249) | — | — | 35,452 (35,421–35,841) | — |
| FrankenPHP worker (warm, embedded) | on | — | 46,365 (45,878–47,442) | 54,140 (53,591–54,950) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,456 (13,292–13,808) | 13,544 (13,414–13,924) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,027 (64,674–65,263) | 64,786 (64,220–66,146) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 109,820 (108,427–111,241) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 153,428 (144,886–161,227) | — | — | 160,830 (155,838–168,262) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 130,930 (129,392–133,746) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 223,959 (206,616–229,964) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 120,478 (116,467–122,668) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 277,344 (272,029–279,942) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,269 (16,032–16,436) | 16,766 (16,630–17,038) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,188 (15,050–15,390) | 15,361 (15,318–15,842) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,852 (16,794–16,982) | 17,562 (17,480–17,871) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,898 (103,044–105,311) | 103,780 (101,077–104,789) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 59,582 (59,494–61,571) | 62,708 (61,796–63,835) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 170,412 (168,583–171,484) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,290 (10,095–10,537) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,224 (14,184–14,300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,402 (14,239–14,574) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,526 (50,962–52,164) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,062 (66,813–67,649) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,064 (67,736–68,937) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 98,203 (96,492–99,689) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 202,278 (196,441–210,299) | — | — | 207,439 (194,455–218,133) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,402 (29,919–31,302) | — | — | 35,634 (35,527–36,137) | — |
| FrankenPHP worker (warm, embedded) | on | — | 46,448 (46,043–47,129) | 53,761 (53,334–55,355) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,442 (13,224–13,673) | 13,401 (13,331–13,886) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 64,142 (63,392–64,353) | 64,763 (64,017–66,541) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 109,742 (107,522–110,013) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 150,380 (147,660–162,142) | — | — | 157,967 (152,512–168,987) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 135,135 (132,930–136,219) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 223,898 (206,558–241,514) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 122,609 (119,684–124,002) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 294,157 (291,045–296,361) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 17,301 (17,005–17,450) | 18,105 (17,777–18,538) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,129 (14,907–15,389) | 15,310 (15,179–15,556) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,794 (16,681–16,981) | 17,559 (17,313–17,870) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,240 (102,492–104,989) | 102,548 (101,579–102,975) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 65,283 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 176,720 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 10,433 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 14,586 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 14,706 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 52,551 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 67,402 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 68,412 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 98,203 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 207,439 | 32 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 35,634 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 54,140 | 8 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 13,625 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 65,428 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 109,820 | 12 | — | on | 256 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 160,830 | 32 | — | on | 256 |
| volucer embedded PHP (no hop, lanes) | 135,135 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 223,959 | 8 | — | on | 256 |
| volucer embedded NTS prefork (no hop, forked workers) | 122,609 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 294,157 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 18,105 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 15,465 | 16 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 17,635 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 103,898 | 16 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 59,582 | 62,708 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 202,278 | — | — | 207,439 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 30,402 | — | — | 35,634 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 46,448 | 53,761 | — | — | — | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 13,442 | 13,401 | w=32 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 64,142 | 64,763 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 150,380 | — | — | 157,967 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 17,301 | 18,105 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 15,129 | 15,310 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 16,794 | 17,559 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 103,240 | 102,548 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.910 (0.910–0.910) | 0.920 (0.890–0.930) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.339 (0.327–0.351) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 5.650 (5.520–5.740) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.930 (3.890–3.960) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.010 (3.960–4.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.459 (0.443–0.491) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.686 (0.673–0.761) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.629 (0.558–0.741) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.691 (0.665–0.805) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.321 (0.319–0.336) | — | — | 0.329 (0.295–0.355) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.920 (1.870–1.950) | — | — | 1.540 (1.520–1.550) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.240 (1.220–1.250) | 1.060 (1.040–1.080) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.330 (4.200–4.350) | 4.210 (4.060–4.230) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.552 (0.521–0.555) | 0.609 (0.589–0.643) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.567 (0.538–0.581) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.359 (0.349–0.387) | — | — | 0.349 (0.342–0.356) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.485 (0.467–0.491) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.316 (0.301–0.322) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.572 (0.549–0.588) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.305 (0.291–0.317) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.540 (3.510–3.570) | 3.260 (3.240–3.320) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.760 (3.640–3.860) | 3.520 (3.430–3.730) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.360 (3.300–3.370) | 3.040 (2.990–3.100) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.591 (0.577–0.597) | 0.580 (0.574–0.593) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.780 (1.720–1.780) | 1.700 (1.680–1.760) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.543 (0.501–0.557) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 11.430 (11.190–11.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.050 (8.000–8.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.340 (7.190–7.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.030 (1.020–1.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.150 (1.140–1.160) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.210 (1.200–1.240) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.170 (1.110–1.260) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.509 (0.503–0.518) | — | — | 0.505 (0.493–0.525) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.880 (3.770–3.940) | — | — | 3.170 (3.140–3.180) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.520 (2.480–2.540) | 2.060 (2.010–2.080) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.780 (8.540–8.970) | 8.570 (8.280–8.670) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.150 (1.120–1.160) | 1.420 (1.320–1.490) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.880 (0.842–0.890) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.686 (0.656–0.745) | — | — | 0.659 (0.630–0.681) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.809 (0.781–0.825) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.532 (0.493–0.556) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.980 (0.930–0.990) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.432 (0.426–0.475) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.240 (7.130–7.290) | 6.810 (6.710–6.870) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.530 (7.250–7.700) | 7.100 (6.930–7.380) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 6.910 (6.820–6.930) | 6.350 (6.290–6.390) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.080 (1.050–1.080) | 1.050 (1.040–1.070) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.070 (3.980–4.160) | 3.630 (3.470–3.660) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.735 (0.713–0.770) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 24.420 (23.960–24.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.360 (17.280–17.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 16.920 (16.610–17.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.020 (1.940–2.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.140 (2.110–2.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.060 (2.940–3.110) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.250 (2.200–2.400) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.030 (0.990–1.100) | — | — | 0.990 (0.940–1.060) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.180 (7.940–8.210) | — | — | 6.820 (6.740–6.830) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.290 (5.170–5.370) | 4.300 (4.230–4.360) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.550 (18.090–18.840) | 18.380 (17.830–18.520) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.350 (2.280–2.470) | 3.650 (3.570–3.740) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.770 (1.760–1.800) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.470 (1.390–1.560) | — | — | 1.390 (1.320–1.450) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.620 (1.570–1.660) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.060 (1.000–1.140) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.920 (1.880–1.940) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.745 (0.744–0.773) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.360 (15.190–15.530) | 14.730 (14.520–14.890) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15.920 (15.640–16.350) | 15.180 (14.950–15.880) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.750 (14.640–14.820) | 13.900 (13.690–13.960) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.300 (2.270–2.320) | 2.260 (2.240–2.320) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 6.420 (6.210–6.440) | 5.730 (5.610–5.820) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.930 (0.910–0.970) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 37.380 (36.530–37.930) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 26.840 (26.720–26.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 26.420 (26.110–26.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 7.580 (7.520–7.860) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.210 (3.170–3.250) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 4.620 (4.540–4.650) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.740 (3.660–3.870) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.540 (1.470–1.610) | — | — | 1.560 (1.400–1.710) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 12.500 (12.170–12.700) | — | — | 10.440 (10.310–10.470) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.120 (8.000–8.210) | 6.750 (6.530–6.820) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 28.480 (27.840–28.900) | 28.310 (27.400–28.490) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 3.440 (3.330–3.580) | 4.830 (4.770–4.990) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.850 (2.810–2.980) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.310 (2.120–2.350) | — | — | 2.160 (2.030–2.270) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.350 (2.330–2.370) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.570 (1.470–1.720) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.900 (2.870–3.000) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.080 (1.070–1.090) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 21.130 (21.020–21.580) | 20.030 (19.440–20.410) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 24.830 (23.760–25.250) | 23.450 (23.120–24.410) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 22.620 (22.370–22.840) | 21.470 (21.100–21.720) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.590 (3.530–3.620) | 3.560 (3.530–3.570) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.080 (2.070–2.150) | 2.160 (2.060–2.210) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.250 (1.200–1.260) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.470 (18.090–18.850) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.430 (10.340–10.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.800 (7.720–8.010) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 14.450 (14.280–14.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 5.320 (5.210–5.840) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.780 (5.680–5.880) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.410 (1.670–2.810) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.360 (1.280–1.670) | — | — | 1.320 (1.260–1.500) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.130 (3.100–3.240) | — | — | 4.720 (4.680–4.740) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.400 (2.360–2.470) | 3.520 (3.470–3.580) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 7.020 (6.810–7.460) | 9.720 (9.220–10.010) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 5.250 (5.080–5.420) | 6.590 (6.470–6.650) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.770 (2.740–2.870) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.150 (1.020–1.290) | — | — | 1.120 (1.030–1.240) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.750 (1.630–1.820) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.970 (0.930–0.990) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.770 (1.610–1.920) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.150 (1.060–1.210) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.630 (6.580–6.820) | 8.160 (8.020–8.390) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 8.220 (8.000–8.660) | 11.170 (10.130–12.940) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.750 (7.680–8.020) | 9.210 (9.020–9.470) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.190 (2.150–2.210) | 2.290 (2.270–2.340) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 7.440 (7.340–7.730) | 4.460 (4.190–4.770) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.990 (3.710–5.160) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.680 (40.440–42.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30.590 (30.230–31.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.690 (24.800–25.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 39.420 (38.750–41.410) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 24.010 (23.480–24.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 11.900 (11.670–12.310) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.360 (3.740–4.830) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.140 (2.030–2.490) | — | — | 2.090 (2.030–3.130) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.730 (5.560–5.880) | — | — | 7.290 (7.190–7.380) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.170 (4.130–4.240) | 5.770 (5.750–5.860) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11.640 (11.320–11.860) | 13.660 (13.600–14.130) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 10.910 (10.770–11.410) | 10.440 (10.190–10.570) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.390 (5.290–5.440) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.780 (1.700–1.920) | — | — | 1.730 (1.690–1.810) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.790 (3.570–3.860) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.450 (1.280–1.490) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.500 (3.360–3.800) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.980 (1.860–2.030) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.510 (10.440–10.630) | 11.690 (11.610–11.930) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15.320 (14.550–17.130) | 19.220 (17.440–23.960) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.340 (11.180–11.380) | 12.970 (12.910–13.310) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.940 (2.890–2.980) | 3.190 (3.150–3.240) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 21.270 (20.990–21.630) | 14.770 (13.960–15.640) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 29.050 (27.900–30.000) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 93.460 (91.850–93.710) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 76.660 (76.220–76.880) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 83.350 (81.580–84.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 91.910 (91.360–92.690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 83.630 (82.170–84.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 53.010 (52.300–54.100) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 8.440 (7.990–10.050) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.260 (3.910–4.840) | — | — | 4.180 (3.940–4.810) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.520 (10.250–10.580) | — | — | 10.610 (10.510–10.820) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.550 (7.430–7.770) | 9.740 (9.620–9.900) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 21.730 (21.200–21.830) | 23.770 (23.530–24.150) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 23.970 (23.780–24.210) | 16.480 (16.090–17.790) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 7.380 (7.300–7.490) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.610 (3.460–3.920) | — | — | 3.440 (3.350–3.460) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.860 (5.760–5.910) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.540 (2.310–2.800) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.260 (4.820–5.900) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.860 (3.500–4.090) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 18.780 (18.670–19.260) | 19.650 (19.280–19.890) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 27.890 (26.400–35.120) | 34.290 (30.460–35.580) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 19.330 (19.160–19.440) | 21.180 (20.250–21.460) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.800 (4.700–4.920) | 5.510 (5.410–5.740) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 35.230 (33.920–35.940) | 28.610 (28.140–29.270) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 57.150 (56.320–58.650) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 144.630 (142.170–147.240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 124.490 (123.610–125.240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 149.640 (145.950–155.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 145.920 (143.880–148.500) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 144.050 (142.920–147.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 113.230 (111.240–115.890) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 11.960 (11.320–13.440) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.250 (5.730–6.560) | — | — | 6.170 (5.960–6.680) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 15.320 (14.900–15.340) | — | — | 14.700 (14.510–14.840) | — |
| FrankenPHP worker (warm, embedded) | on | — | 10.770 (10.640–10.980) | 13.180 (13.040–13.270) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 31.640 (31.380–32.050) | 33.660 (33.200–34.770) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 37.890 (37.630–38.630) | 28.910 (28.060–29.940) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.880 (10.820–10.920) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 5.720 (5.490–5.800) | — | — | 5.570 (4.820–5.770) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 7.990 (7.920–8.300) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.300 (3.710–7.210) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 7.230 (7.110–7.820) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 5.600 (5.370–6.390) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38.970 (38.060–39.350) | 39.770 (38.860–41.700) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 41.100 (39.500–42.880) | 47.280 (46.680–49.580) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 27.540 (27.080–27.730) | 28.500 (28.010–29.620) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.240 (6.060–6.340) | 7.470 (7.200–7.640) | — | — |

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

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**1 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| FrankenPHP worker (warm, embedded) (w=4) | 49,487 | 51,844 | 54,140 | 53,761 |
| volucer embedded PHP (no hop, lanes) (w=12) | 108,495 | 124,306 | 130,930 | 135,135 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 165,155 | 204,613 | 223,959 | 223,898 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 16,638 | 16,836 | 16,766 | 18,105 |
| ePHPm per_request (one PHP thread per request) (w=16) | 17,282 | 17,635 | 17,562 | 17,559 |
| ePHPm worker (warm, one boot per worker) (w=16) | 86,902 | 103,171 | 103,780 | 102,548 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 96,275 | 113,467 | 120,478 | 122,609 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 163,446 | 227,259 | 277,344 | 294,157 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 147,089 | 176,720 | 174,107 | 170,412 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 10,433 | 10,383 | 10,308 | 10,290 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 52,551 | 51,748 | 51,398 | 51,526 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 75,766 | 90,190 | 96,304 | 98,203 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 149,716 | 190,802 | 199,841 | 202,278 |
| volucer embedded NTS prefork, per_request mode (w=12) | 15,264 | 15,163 | 15,188 | 15,129 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 89,530 | 102,792 | 109,820 | 109,742 |
| volucer embedded NTS prefork, per_request mode (w=16) | 15,153 | 15,465 | 15,361 | 15,310 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 61,902 | 60,636 | 60,548 | 59,582 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 14,394 | 14,586 | 14,424 | 14,224 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 65,428 | 67,402 | 67,366 | 67,062 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 148,372 | 190,065 | 206,825 | 207,439 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 65,047 | 65,428 | 65,027 | 64,142 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 145,728 | 159,224 | 160,830 | 157,967 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 60,925 | 65,283 | 62,925 | 62,708 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 14,637 | 14,706 | 14,553 | 14,402 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 64,241 | 68,334 | 68,412 | 68,064 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.3 | 829.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.3 | 1,468.4 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.5 | 326.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.8 | 433.1 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.6 | 684.3 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.8 | 1,083.4 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.2 | 240.7 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 491.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 891.3 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.1 | 437.2 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 391.6 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 100.9 | 855.1 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.8 | 809.7 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.4 | 2,067.8 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 121.7 | 121.7 | 121.7 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.3 | 131.3 | 131.3 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,063.9 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.1 | 2,044.1 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,036.3 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.0 | 1,719.8 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.4 | 463.6 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.5 | 444.4 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.1 | 931.2 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.5 | 70.1 | 64.5 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 62.9 | 327.9 | 5.2 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 59.1 | 315.8 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.5 | 61.1 | 55.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.7 | 65.3 | 59.7 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 58.0 | 346.8 | 4.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 64.8 | 440.9 | 3.6 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.6 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.0 | 109.4 | 107.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.3 | 64: 119.3 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 100.9 | 18.9 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.8 | 32: 844.4 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 121.7 | 8: 131.3 | 9.6 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.1 | 31.6 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.0 | 14.6 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.5 | 32: 101.1 | 20.6 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.5 | 16: 59.7 | 4.2 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 58.0 | 16: 64.8 | 6.8 | 4 | 1.7 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 107.0 | 10.8 | 8 | 1.3 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.0 | 1,007.4 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.9 | 1,915.2 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 18 | 92.1 | 437.4 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.7 | 449.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.8 | 1,047.3 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.0 | 2,007.2 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.6 | 448.5 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.8 | 1,047.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 2,003.0 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.5 | 498.6 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.9 | 488.9 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 138.5 | 1,054.4 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 391.2 | 827.9 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.2 | 2,090.5 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 150.4 | 150.4 | 150.4 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 163.1 | 163.1 | 163.1 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.1 | 1,070.6 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.4 | 2,053.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.4 | 1,072.4 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 128.1 | 2,049.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.7 | 484.1 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.1 | 477.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,082.7 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.0 | 87.6 | 82.0 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.3 | 73.0 | 67.3 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 78.5 | 344.7 | 6.5 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.7 | 348.5 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.5 | 75.2 | 69.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 73.9 | 79.6 | 73.9 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 71.1 | 363.5 | 5.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 79.1 | 465.8 | 4.4 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 104.1 | 106.5 | 104.1 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.5 | 121.0 | 118.5 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.0 | 64: 157.9 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.9 | 32: 138.5 | 26.6 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 391.2 | 32: 867.2 | 476.0 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 150.4 | 8: 163.1 | 12.7 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.1 | 64: 126.4 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.4 | 64: 128.1 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.1 | 32: 113.6 | 29.5 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.5 | 16: 73.9 | 4.4 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 71.1 | 16: 79.1 | 8.0 | 4 | 2.0 |
| ePHPm per_request (one PHP thread per request) | on | 16: 104.1 | 24: 118.5 | 14.4 | 8 | 1.8 |
| ePHPm worker (warm, one boot per worker) | on | 16: 115.7 | 24: 131.4 | 15.7 | 8 | 2.0 |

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
| `volucer-embedded` | volucer embedded PHP (no hop, lanes) |
| `volucer-embedded-cache` | volucer embedded PHP + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork` | volucer embedded NTS prefork (no hop, forked workers) |
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.6/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.6/full-20-arms/memory.tsv`.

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

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 43,155 (42,591–43,604) | 43,419 (42,418–44,321) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 120,684 (119,193–124,779) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,595 (8,590–8,789) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,568 (11,461–11,597) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,575 (11,430–11,786) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,482 (44,105–45,123) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,849 (54,047–55,592) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 53,442 (52,684–53,511) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 43,213 (40,705–52,129) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 127,113 (120,251–137,045) | — | — | 123,154 (120,930–133,531) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,018 (21,989–22,480) | — | — | 25,471 (25,300–26,103) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,122 (17,691–18,222) | 18,152 (17,781–18,828) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,687 (10,644–10,936) | 10,737 (10,731–11,151) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 53,739 (53,189–54,689) | 49,591 (48,935–50,907) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 56,399 (55,495–59,231) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 124,460 (122,542–127,552) | — | — | 127,691 (125,413–132,805) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 73,070 (71,506–75,633) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 140,460 (134,674–146,126) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 68,626 (65,672–69,229) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 138,576 (133,343–140,779) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12,911 (12,816–12,992) | 12,991 (12,857–13,230) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,285 (12,164–12,654) | 12,274 (12,167–12,346) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,117 (12,948–13,203) | 13,358 (13,297–13,584) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 63,833 (63,120–64,548) | 63,534 (62,655–64,193) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,603 (41,741–43,317) | 45,106 (44,076–45,941) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 129,065 (128,131–132,401) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,602 (8,576–8,849) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,517 (11,408–11,690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,441 (11,313–11,743) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,417 (43,899–44,878) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,567 (54,966–55,928) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,882 (55,240–56,710) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 58,686 (54,546–60,027) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 159,252 (158,748–167,591) | — | — | 160,952 (151,525–167,489) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,187 (21,995–22,857) | — | — | 24,807 (24,665–25,211) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,215 (17,793–19,008) | 18,361 (17,972–19,001) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,782 (10,617–11,060) | 10,789 (10,708–11,228) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 53,997 (53,896–54,675) | 53,027 (52,199–53,941) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 66,394 (64,970–67,308) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 137,357 (133,049–139,620) | — | — | 139,247 (135,297–149,611) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 80,890 (80,553–82,998) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 183,706 (173,990–189,239) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 74,305 (70,530–74,480) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 183,170 (178,233–183,829) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12,989 (12,845–13,075) | 13,107 (12,938–13,219) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,314 (12,226–12,510) | 12,420 (12,279–12,634) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,142 (12,979–13,269) | 13,617 (13,479–13,912) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 72,718 (71,206–72,924) | 74,244 (73,287–75,335) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 41,627 (41,269–42,891) | 44,763 (44,180–45,245) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 129,983 (128,537–133,171) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,592 (8,548–8,812) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,436 (11,312–11,459) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,274 (11,167–11,561) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,112 (43,681–44,900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,045 (54,316–55,406) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,590 (54,762–55,904) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 64,128 (61,706–64,538) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 180,398 (176,732–185,198) | — | — | 176,024 (174,708–180,334) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,581 (22,390–23,144) | — | — | 25,297 (25,018–25,815) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,053 (17,853–19,173) | 18,404 (17,906–18,969) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,861 (10,586–11,025) | 10,885 (10,606–11,098) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 53,817 (53,507–54,326) | 54,128 (53,427–54,923) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 69,347 (68,150–71,276) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 137,955 (135,020–141,255) | — | — | 139,364 (129,764–150,666) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 85,939 (85,705–88,775) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 202,021 (189,444–216,246) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 75,857 (70,663–76,566) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 215,345 (211,866–218,416) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12,996 (12,873–13,112) | 13,073 (12,956–13,182) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,311 (12,230–12,473) | 12,475 (12,306–12,636) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,071 (13,043–13,252) | 13,611 (13,503–13,751) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,184 (71,603–73,611) | 74,107 (73,704–75,437) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 41,449 (41,172–42,321) | 44,138 (43,428–44,839) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 130,463 (128,225–130,882) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,486 (8,422–8,720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,381 (11,371–11,516) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,356 (11,226–11,557) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,005 (43,426–44,721) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,996 (54,312–55,648) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,515 (55,116–56,427) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 65,703 (62,191–65,849) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 180,535 (176,658–184,638) | — | — | 173,523 (169,273–177,305) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,562 (22,025–23,103) | — | — | 25,355 (25,253–25,772) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,278 (18,026–19,205) | 18,349 (18,079–19,017) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,803 (10,605–11,125) | 10,850 (10,634–11,093) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 52,854 (52,309–53,500) | 53,745 (53,188–54,916) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 70,268 (70,058–71,295) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 141,483 (135,043–151,541) | — | — | 145,868 (131,494–148,487) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 88,494 (86,296–90,700) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 208,094 (200,120–212,687) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 76,555 (71,005–76,848) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 225,784 (224,893–230,221) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,693 (13,573–13,865) | 13,976 (13,722–14,208) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,206 (12,118–12,385) | 12,345 (12,247–12,554) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,095 (13,019–13,258) | 13,554 (13,500–13,781) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 72,352 (71,382–72,802) | 73,820 (73,588–75,120) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 45,106 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 130,463 | 12 | — | on | 384 |
| volucer spawn_cgi children (cold, unix) | 8,602 | 1 | 12 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 11,568 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 11,575 | 1 | 64 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 44,482 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,567 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,882 | 1 | 64 | on | 128 |
| volucer upstream -> Swoole BASE (warm origin) | 65,703 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 180,535 | 12 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 25,471 | 32 | — | on | 64 |
| FrankenPHP worker (warm, embedded) | 18,404 | 8 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 10,885 | 64 | — | on | 256 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 54,128 | 64 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 70,268 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 145,868 | 32 | — | on | 384 |
| volucer embedded PHP (no hop, lanes) | 88,494 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 208,094 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 76,555 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 225,784 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 13,976 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 12,475 | 16 | — | on | 256 |
| ePHPm per_request (one PHP thread per request) | 13,617 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 74,244 | 24 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 41,449 | 44,138 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 180,535 | — | — | 173,523 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 22,562 | — | — | 25,355 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 18,278 | 18,349 | — | — | — | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 10,803 | 10,850 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 52,854 | 53,745 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 141,483 | — | — | 145,868 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 13,693 | 13,976 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 12,206 | 12,345 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 13,095 | 13,554 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 72,352 | 73,820 | — | — | w=24 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.300 (1.280–1.310) | 1.320 (1.290–1.350) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.409 (0.381–0.415) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.840 (6.700–6.880) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.920 (4.920–4.970) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.140 (5.020–5.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.558 (0.486–0.569) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.846 (0.800–0.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.910 (0.880–0.980) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.010 (0.920–1.260) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.361 (0.349–0.378) | — | — | 0.371 (0.342–0.375) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.630 (2.580–2.640) | — | — | 2.170 (2.120–2.200) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.250 (3.220–3.340) | 3.190 (3.080–3.250) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 5.450 (5.300–5.460) | 5.280 (5.120–5.330) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.642 (0.616–0.730) | 0.806 (0.650–0.830) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.849 (0.845–0.870) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.404 (0.394–0.413) | — | — | 0.391 (0.365–0.395) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.707 (0.671–0.726) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.367 (0.353–0.381) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.812 (0.787–0.880) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.347 (0.335–0.363) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.490 (4.450–4.530) | 4.230 (4.190–4.290) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.850 (4.610–5.050) | 4.660 (4.430–4.720) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.300 (4.280–4.360) | 3.990 (3.920–4.010) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.824 (0.814–0.834) | 0.797 (0.784–0.811) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.580 (2.540–2.630) | 2.480 (2.440–2.530) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.547 (0.537–0.550) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.820 (13.470–13.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.200 (10.040–10.320) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.510 (9.300–9.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.240 (1.230–1.250) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.380 (1.360–1.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.550 (1.510–1.580) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.820 (1.610–1.980) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.560 (0.528–0.596) | — | — | 0.571 (0.536–0.577) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.300 (5.130–5.330) | — | — | 4.540 (4.480–4.580) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.530 (6.230–6.670) | 6.380 (6.170–6.510) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.970 (10.640–11.150) | 10.790 (10.360–10.860) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.410 (1.370–1.420) | 1.640 (1.590–1.700) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.410 (1.380–1.450) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.761 (0.746–0.786) | — | — | 0.743 (0.685–0.770) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.290 (1.250–1.320) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.585 (0.565–0.611) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.470 (1.450–1.540) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.511 (0.505–0.525) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.050 (9.000–9.180) | 8.800 (8.730–8.910) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.510 (9.110–9.680) | 8.890 (8.230–9.170) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.880 (8.780–8.960) | 8.310 (8.130–8.380) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.510 (1.500–1.550) | 1.420 (1.400–1.440) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.970 (5.790–6.020) | 5.170 (5.090–5.210) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.761 (0.742–0.783) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 29.280 (28.640–29.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 21.850 (21.810–22.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 21.820 (21.390–22.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.390 (2.330–2.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.540 (2.520–2.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.830 (3.770–3.830) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.800 (3.710–4.050) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.100 (1.010–1.130) | — | — | 1.110 (1.030–1.130) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.040 (10.800–11.160) | — | — | 9.660 (9.450–9.780) | — |
| FrankenPHP worker (warm, embedded) | on | — | 13.890 (13.120–14.080) | 13.520 (13.100–13.880) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 23.050 (22.650–23.600) | 22.870 (22.410–23.500) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.890 (2.820–2.950) | 4.460 (4.400–4.620) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.370 (3.290–3.500) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.620 (1.580–1.670) | — | — | 1.610 (1.480–1.740) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.690 (2.600–2.710) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.140 (1.030–1.270) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.160 (3.040–3.380) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.870 (0.860–0.930) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.260 (19.080–19.460) | 18.960 (18.830–19.150) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 19.960 (19.310–20.540) | 18.620 (17.740–19.670) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 19.030 (18.800–19.070) | 18.030 (17.790–18.180) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.290 (3.270–3.360) | 3.160 (3.100–3.180) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 9.250 (9.050–9.310) | 8.350 (8.240–8.510) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.950 (0.940–0.970) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 45.260 (44.310–45.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.590 (33.040–33.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 33.620 (33.020–34.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 8.990 (8.940–9.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 4.050 (4.010–4.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.680 (5.600–5.720) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.690 (5.590–5.810) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.670 (1.620–1.760) | — | — | 1.760 (1.720–1.840) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 16.940 (16.550–17.340) | — | — | 14.890 (14.650–14.930) | — |
| FrankenPHP worker (warm, embedded) | on | — | 20.920 (19.890–21.260) | 20.750 (19.980–21.020) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 35.330 (34.400–36.080) | 35.150 (34.250–35.800) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.160 (3.820–4.440) | 6.210 (5.810–6.520) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.460 (5.440–5.550) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.440 (2.240–2.520) | — | — | 2.330 (2.310–2.650) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.970 (3.860–4.080) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.700 (1.670–1.790) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.740 (4.520–5.010) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.210 (1.170–1.330) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 26.780 (26.360–27.130) | 26.060 (25.900–26.540) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 31.330 (30.550–31.440) | 29.410 (28.350–29.720) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 29.090 (28.640–29.220) | 27.870 (27.360–27.990) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.140 (5.120–5.230) | 4.950 (4.870–4.970) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.200 (3.130–3.300) | 2.800 (2.740–2.850) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.680 (1.600–1.760) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 22.810 (22.720–24.510) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.940 (12.650–13.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.630 (9.220–9.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 17.290 (17.080–17.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.600 (6.540–6.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 7.110 (6.950–7.540) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.250 (3.790–6.810) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.920 (1.550–3.150) | — | — | 2.770 (2.090–2.910) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.150 (4.070–4.170) | — | — | 5.890 (5.700–5.970) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.700 (4.650–4.750) | 5.340 (5.150–5.420) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.420 (8.310–8.810) | 11.310 (10.670–12.750) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 6.260 (6.160–6.810) | 7.900 (7.830–8.870) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 4.670 (3.740–4.910) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.340 (1.330–1.350) | — | — | 1.420 (1.350–2.060) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.710 (2.630–2.740) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.170 (1.120–1.210) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.200 (1.700–2.460) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.580 (1.540–1.620) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.500 (7.410–7.890) | 9.340 (9.290–9.530) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.840 (8.100–10.850) | 12.310 (11.730–13.480) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 9.390 (9.100–9.670) | 11.060 (11.020–11.100) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.990 (2.940–3.140) | 3.240 (3.220–3.260) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 11.470 (11.440–11.880) | 6.480 (6.380–6.730) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 11.910 (11.310–12.230) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 50.630 (49.630–51.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 37.560 (37.380–37.910) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 32.150 (31.140–32.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45.010 (44.510–45.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 31.100 (30.890–32.100) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 14.030 (13.920–14.940) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 7.090 (6.090–9.140) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.360 (2.710–6.760) | — | — | 4.590 (3.750–5.950) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.230 (7.060–7.330) | — | — | 9.890 (9.640–10.010) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.390 (8.050–8.670) | 9.000 (8.690–9.200) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 14.240 (14.060–14.340) | 17.860 (17.280–19.380) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.140 (12.960–13.480) | 12.610 (12.330–13.220) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 6.340 (6.250–6.420) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.130 (2.070–2.140) | — | — | 2.120 (2.060–2.240) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.270 (4.230–4.280) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.620 (1.590–1.780) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.330 (4.220–4.590) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.040 (3.010–3.150) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12.260 (12.120–12.390) | 13.930 (13.790–14.220) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 17.420 (15.480–20.010) | 22.270 (19.660–25.410) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.030 (13.850–14.460) | 15.860 (15.370–16.340) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.250 (4.220–4.310) | 4.940 (4.850–4.950) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 31.100 (30.380–31.620) | 21.410 (21.100–21.750) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 42.080 (40.820–42.210) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 112.860 (110.520–113.770) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 96.320 (95.810–97.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 105.650 (104.610–110.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 107.810 (106.790–108.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 102.680 (101.060–103.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68.770 (66.250–71.000) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 12.600 (12.020–13.560) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.710 (6.150–10.770) | — | — | 8.180 (6.970–9.160) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.380 (13.060–13.530) | — | — | 14.100 (13.800–14.140) | — |
| FrankenPHP worker (warm, embedded) | on | — | 16.280 (15.250–16.620) | 16.880 (16.400–17.420) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 26.380 (26.100–27.370) | 28.810 (28.530–29.870) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 29.030 (28.880–29.180) | 19.940 (18.690–19.990) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.900 (10.770–12.020) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.220 (4.160–4.390) | — | — | 4.230 (3.850–4.410) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 6.260 (6.230–6.450) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 3.080 (2.770–3.380) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 7.670 (7.360–7.970) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 6.640 (6.390–6.960) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 22.580 (22.250–22.710) | 24.250 (23.950–24.410) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 32.160 (28.510–34.690) | 39.090 (37.300–44.160) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 24.060 (23.910–24.520) | 25.590 (25.430–26.090) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.410 (6.310–6.420) | 7.180 (7.130–7.300) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 50.830 (49.180–51.140) | 40.110 (38.520–41.670) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 72.670 (71.940–75.190) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 176.710 (172.790–178.620) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 153.820 (152.270–154.330) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 179.400 (172.470–183.790) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 169.100 (167.720–172.010) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 173.020 (170.440–175.640) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 146.000 (137.950–148.510) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 17.850 (16.100–18.050) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 7.880 (7.690–11.050) | — | — | 9.230 (7.790–12.050) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 19.570 (19.080–20.470) | — | — | 19.470 (19.120–19.510) | — |
| FrankenPHP worker (warm, embedded) | on | — | 24.090 (22.940–24.320) | 24.580 (23.710–25.090) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 39.290 (37.960–39.580) | 41.510 (40.540–41.880) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 45.970 (45.540–46.660) | 35.240 (34.030–37.110) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 15.940 (15.270–17.070) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.790 (5.760–7.120) | — | — | 6.450 (5.940–6.750) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 9.420 (9.110–9.640) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.880 (4.280–5.940) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 11.000 (10.550–13.320) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 10.430 (9.280–12.130) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 48.240 (46.930–51.270) | 49.700 (46.760–51.980) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 47.490 (44.780–50.520) | 55.730 (54.370–58.990) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34.470 (34.210–35.050) | 35.500 (35.220–36.270) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 8.400 (8.250–8.440) | 9.410 (9.260–9.480) | — | — |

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

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 128

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 256

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

### Shape comparisons at concurrency 384

Each row is one arm divided by another at the same worker count, so the ratio
is the single thing that differs between them. `PSS` is the same ratio for
summed PSS after load.

| comparison | metric | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| prefork: children=12 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=32 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |
| prefork: children=64 vs children=1 | rps | — | — | — | — | — | — | — | — | — |
|  | PSS | — | — | — | — | — | — | — | — | — |

## At equal PHP process counts

`workers` is not one quantity across arms (see the note above), so this is
the axis on which the arms can be read against each other. The count is the
measured `pids` of each arm's process tree, not the configured value, and the
parenthesised config is what produced it.

**1 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| FrankenPHP worker (warm, embedded) (w=4) | 18,152 | 18,361 | 18,404 | 18,349 |
| volucer embedded PHP (no hop, lanes) (w=12) | 73,070 | 80,890 | 85,939 | 88,494 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 140,460 | 183,706 | 202,021 | 208,094 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 12,991 | 13,107 | 13,073 | 13,976 |
| ePHPm per_request (one PHP thread per request) (w=16) | 13,358 | 13,617 | 13,611 | 13,554 |
| ePHPm worker (warm, one boot per worker) (w=16) | 63,534 | 74,244 | 74,107 | 73,820 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 68,626 | 74,305 | 75,857 | 76,555 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 138,576 | 183,170 | 215,345 | 225,784 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 120,684 | 129,065 | 129,983 | 130,463 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 8,595 | 8,602 | 8,592 | 8,486 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 44,482 | 44,417 | 44,112 | 44,005 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 43,213 | 58,686 | 64,128 | 65,703 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 127,113 | 159,252 | 180,398 | 180,535 |
| volucer embedded NTS prefork, per_request mode (w=12) | 12,285 | 12,314 | 12,311 | 12,206 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 56,399 | 66,394 | 69,347 | 70,268 |
| volucer embedded NTS prefork, per_request mode (w=16) | 12,274 | 12,420 | 12,475 | 12,345 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 43,155 | 42,603 | 41,627 | 41,449 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 11,568 | 11,517 | 11,436 | 11,381 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 54,849 | 55,567 | 55,045 | 54,996 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 123,154 | 160,952 | 176,024 | 173,523 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 53,739 | 53,997 | 53,817 | 52,854 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 127,691 | 139,247 | 139,364 | 145,868 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 43,419 | 45,106 | 44,763 | 44,138 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 11,575 | 11,441 | 11,274 | 11,356 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 53,442 | 55,882 | 55,590 | 55,515 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.3 | 829.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.3 | 1,468.4 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.5 | 326.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.8 | 433.1 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.6 | 684.3 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.8 | 1,083.4 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.2 | 240.7 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.8 | 491.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.2 | 891.3 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.1 | 437.2 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 391.6 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 100.9 | 855.1 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.8 | 809.7 | 28.7 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.4 | 2,067.8 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 121.7 | 121.7 | 121.7 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.3 | 131.3 | 131.3 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,063.9 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.1 | 2,044.1 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,036.3 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.0 | 1,719.8 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.4 | 463.6 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.5 | 444.4 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 101.1 | 931.2 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.5 | 70.1 | 64.5 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 62.9 | 327.9 | 5.2 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 59.1 | 315.8 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.5 | 61.1 | 55.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.7 | 65.3 | 59.7 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 58.0 | 346.8 | 4.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 64.8 | 440.9 | 3.6 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.6 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.0 | 109.4 | 107.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.3 | 64: 119.3 | 24.0 | 32 | 0.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 100.9 | 18.9 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.8 | 32: 844.4 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 121.7 | 8: 131.3 | 9.6 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.1 | 31.6 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.0 | 14.6 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.5 | 32: 101.1 | 20.6 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.5 | 16: 59.7 | 4.2 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 58.0 | 16: 64.8 | 6.8 | 4 | 1.7 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 107.0 | 10.8 | 8 | 1.3 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.0 | 1,007.4 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.9 | 1,915.2 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 18 | 92.1 | 437.4 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.7 | 449.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.8 | 1,047.3 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.0 | 2,007.2 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.6 | 448.5 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.8 | 1,047.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 2,003.0 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.5 | 498.6 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.9 | 488.9 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 138.5 | 1,054.4 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 391.2 | 827.9 | 30.1 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.2 | 2,090.5 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 150.4 | 150.4 | 150.4 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 163.1 | 163.1 | 163.1 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 94.1 | 1,070.6 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.4 | 2,053.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.4 | 1,072.4 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 128.1 | 2,049.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.7 | 484.1 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.1 | 477.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,082.7 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.0 | 87.6 | 82.0 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.3 | 73.0 | 67.3 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 78.5 | 344.7 | 6.5 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.7 | 348.5 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.5 | 75.2 | 69.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 73.9 | 79.6 | 73.9 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 71.1 | 363.5 | 5.1 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 79.1 | 465.8 | 4.4 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 104.1 | 106.5 | 104.1 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.5 | 121.0 | 118.5 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.0 | 64: 157.9 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.9 | 32: 138.5 | 26.6 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 391.2 | 32: 867.2 | 476.0 | 20 | 23.8 |
| FrankenPHP worker (warm, embedded) | on | 4: 150.4 | 8: 163.1 | 12.7 | 4 | 3.2 |
| nginx + php-fpm (cold, unix) | on | 32: 94.1 | 64: 126.4 | 32.3 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.4 | 64: 128.1 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.1 | 32: 113.6 | 29.5 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.5 | 16: 73.9 | 4.4 | 4 | 1.1 |
| volucer embedded NTS prefork, per_request mode | on | 12: 71.1 | 16: 79.1 | 8.0 | 4 | 2.0 |
| ePHPm per_request (one PHP thread per request) | on | 16: 104.1 | 24: 118.5 | 14.4 | 8 | 1.8 |
| ePHPm worker (warm, one boot per worker) | on | 16: 115.7 | 24: 131.4 | 15.7 | 8 | 2.0 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


