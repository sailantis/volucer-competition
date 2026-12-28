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

Rows: `results/matrix-0.10.0-rc.7/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.7/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 97,347 (93,898–98,890) | 96,207 (95,151–98,204) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 177,334 (173,128–183,654) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,480 (27,249–28,270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,517 (39,209–39,973) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 40,094 (39,385–40,182) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 125,155 (124,348–126,256) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 128,696 (127,400–133,385) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 130,271 (127,661–134,122) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 119,880 (116,505–121,323) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 173,763 (159,169–180,745) | — | — | 177,664 (174,078–179,724) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 42,450 (41,610–43,103) | — | — | 53,122 (53,030–53,681) | — |
| FrankenPHP worker (warm, embedded) | on | — | 65,589 (65,354–65,665) | 56,707 (55,888–57,399) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,985 (38,921–39,517) | 38,291 (38,002–38,513) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 129,161 (126,994–130,368) | 123,508 (120,459–125,905) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 130,767 (130,484–137,576) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 162,407 (161,160–162,986) | — | — | 163,336 (153,103–166,386) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 157,649 (149,824–159,587) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 189,765 (187,942–194,782) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 149,828 (147,875–152,188) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 198,960 (196,116–203,213) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 51,277 (49,811–51,768) | 51,319 (49,831–51,668) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 55,505 (53,471–56,475) | 55,213 (54,473–55,575) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 49,906 (49,218–50,152) | 48,969 (48,365–49,053) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 132,047 (129,646–133,191) | 127,117 (126,167–128,661) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 98,529 (93,078–100,743) | 104,970 (103,099–105,957) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 215,773 (209,687–220,857) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,596 (27,208–28,388) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,802 (39,148–39,998) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,734 (42,204–43,103) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 123,472 (121,138–124,477) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 149,688 (148,341–151,457) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 147,188 (146,929–148,518) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 141,269 (134,792–146,157) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 206,141 (196,999–232,737) | — | — | 219,209 (211,762–228,668) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 42,377 (42,041–43,226) | — | — | 53,351 (53,008–53,822) | — |
| FrankenPHP worker (warm, embedded) | on | — | 68,076 (67,694–68,434) | 61,070 (60,854–61,929) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,729 (38,064–39,183) | 40,172 (39,467–40,376) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 139,077 (138,652–141,065) | 129,965 (127,528–130,224) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 140,409 (137,918–151,398) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 170,998 (167,834–175,845) | — | — | 169,249 (156,954–176,420) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 191,085 (186,647–203,201) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,946 (221,207–238,048) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 206,144 (201,501–210,028) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 289,579 (284,507–293,664) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 53,583 (53,410–54,345) | 53,636 (53,152–54,648) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 57,511 (55,665–57,907) | 56,257 (55,277–56,831) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,649 (51,125–51,702) | 52,907 (52,275–53,221) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 151,234 (148,425–153,639) | 148,590 (147,322–153,382) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 95,806 (93,845–96,393) | 98,692 (96,042–98,950) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 216,708 (211,427–218,006) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,289 (27,153–28,027) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,380 (38,799–39,708) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,157 (41,825–42,459) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 121,739 (121,153–124,310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 152,830 (151,494–156,253) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 150,177 (147,695–151,570) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 143,912 (140,479–147,874) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 214,928 (205,468–238,732) | — | — | 219,705 (204,622–239,931) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 42,955 (42,165–43,760) | — | — | 53,937 (53,343–54,112) | — |
| FrankenPHP worker (warm, embedded) | on | — | 70,854 (70,194–71,494) | 64,429 (63,192–65,581) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,057 (37,733–38,606) | 39,147 (38,820–39,320) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 145,672 (143,541–146,156) | 130,422 (128,520–132,018) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 141,513 (138,574–151,002) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 169,774 (164,441–173,102) | — | — | 168,590 (156,508–176,430) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 197,041 (192,856–209,912) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,509 (227,721–245,270) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 246,211 (242,003–253,115) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 364,259 (360,050–375,712) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 56,754 (56,360–56,825) | 56,587 (56,158–57,088) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 56,954 (55,860–57,345) | 56,317 (55,651–56,658) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,688 (51,188–52,543) | 52,827 (52,385–53,261) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 148,551 (148,135–152,328) | 149,640 (147,946–151,467) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 94,239 (92,899–95,098) | 96,008 (95,231–97,847) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 209,548 (207,572–221,740) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,191 (26,983–27,698) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,053 (38,583–39,311) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 41,838 (41,598–42,290) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 121,807 (119,556–122,797) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 152,251 (151,595–154,158) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 149,354 (146,999–150,528) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 138,500 (134,885–141,527) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 219,487 (211,493–231,406) | — | — | 217,326 (204,248–244,918) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 42,729 (42,220–44,146) | — | — | 53,963 (53,598–54,143) | — |
| FrankenPHP worker (warm, embedded) | on | — | 71,485 (71,133–71,704) | 65,272 (65,059–65,884) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 37,366 (37,110–38,075) | 38,646 (38,511–39,149) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 143,469 (141,903–145,950) | 132,744 (129,683–133,545) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 137,401 (135,916–143,798) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 170,116 (159,589–172,397) | — | — | 170,359 (159,644–177,890) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 193,719 (190,227–207,367) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,436 (228,113–243,366) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 262,467 (256,726–267,809) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 399,485 (391,538–401,220) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 60,719 (60,270–61,336) | 60,422 (60,020–60,942) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 56,582 (56,134–56,926) | 56,422 (55,999–56,653) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,621 (51,494–51,973) | 52,869 (52,580–53,489) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 149,262 (146,287–149,605) | 147,227 (143,336–148,225) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 104,970 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 216,708 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 27,596 | 1 | 12 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 39,802 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 42,734 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 125,155 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 152,830 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 150,177 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 143,912 | 12 | — | on | 256 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 219,705 | 32 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 53,963 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 71,485 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 40,172 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 145,672 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 141,513 | 12 | — | on | 256 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 170,998 | 12 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 197,041 | 12 | — | on | 256 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 234,946 | 8 | — | on | 128 |
| volucer embedded NTS prefork (no hop, forked workers) | 262,467 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 399,485 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 60,719 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 57,511 | 12 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 52,907 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 151,234 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 94,239 | 96,008 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 219,487 | — | — | 217,326 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 42,729 | — | — | 53,963 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 71,485 | 65,272 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 37,366 | 38,646 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 143,469 | 132,744 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 170,116 | — | — | 170,359 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 60,719 | 60,422 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 56,582 | 56,422 | — | — | — | w=12 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 51,621 | 52,869 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 149,262 | 147,227 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.573 (0.565–0.596) | 0.584 (0.568–0.588) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.292 (0.278–0.303) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.130 (2.080–2.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.410 (1.390–1.410) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1.420 (1.420–1.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.311 (0.306–0.321) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.346 (0.314–0.353) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.332 (0.324–0.345) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.463 (0.452–0.468) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.292 (0.282–0.323) | — | — | 0.287 (0.279–0.293) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.360 (1.330–1.380) | — | — | 0.970 (0.960–0.980) | — |
| FrankenPHP worker (warm, embedded) | on | — | 0.798 (0.794–0.800) | 0.930 (0.910–0.940) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 1.460 (1.440–1.460) | 1.420 (1.410–1.430) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.349 (0.343–0.355) | 0.348 (0.341–0.370) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.432 (0.411–0.434) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.329 (0.327–0.330) | — | — | 0.327 (0.318–0.352) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.352 (0.347–0.360) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.281 (0.272–0.283) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.363 (0.359–0.368) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.260 (0.253–0.263) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 0.950 (0.950–0.970) | 0.910 (0.890–0.920) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.090 (0.990–1.180) | 0.930 (0.900–0.980) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.070 (1.060–1.080) | 1.030 (1.020–1.040) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.395 (0.392–0.401) | 0.407 (0.401–0.412) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.100 (1.080–1.160) | 1.070 (1.060–1.100) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.493 (0.487–0.513) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 4.340 (4.220–4.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.820 (2.800–2.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.560 (2.550–2.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.434 (0.427–0.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.638 (0.627–0.653) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.606 (0.603–0.612) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.793 (0.780–0.870) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.490 (0.424–0.525) | — | — | 0.456 (0.434–0.468) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.730 (2.680–2.750) | — | — | 2.020 (2.010–2.040) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.550 (1.540–1.550) | 1.750 (1.730–1.760) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 3.010 (2.970–3.060) | 2.780 (2.770–2.830) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.692 (0.666–0.707) | 0.728 (0.726–0.743) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.831 (0.769–0.850) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.629 (0.612–0.643) | — | — | 0.636 (0.607–0.688) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.576 (0.555–0.587) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.466 (0.448–0.510) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.530 (0.519–0.543) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.357 (0.350–0.365) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.970 (1.940–1.970) | 1.910 (1.860–1.930) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.020 (2.000–2.020) | 1.740 (1.700–1.900) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 2.160 (2.150–2.180) | 1.980 (1.970–2.010) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.743 (0.733–0.757) | 0.753 (0.730–0.760) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.480 (2.470–2.530) | 2.250 (2.230–2.310) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.762 (0.727–0.791) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 9.350 (9.100–9.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.340 (6.280–6.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.620 (5.570–5.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.707 (0.688–0.711) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.360 (1.300–1.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.470 (1.460–1.520) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.720 (1.560–1.740) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.960 (0.870–1.010) | — | — | 0.930 (0.835–1.020) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.740 (5.630–5.840) | — | — | 4.360 (4.340–4.420) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.240 (3.220–3.290) | 3.600 (3.550–3.670) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.540 (6.440–6.590) | 6.200 (6.170–6.260) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.150 (1.110–1.180) | 1.740 (1.710–1.760) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.770 (1.650–1.790) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.340 (1.320–1.390) | — | — | 1.360 (1.280–1.460) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.190 (1.130–1.250) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.010 (0.930–1.020) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.930 (0.920–0.950) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.598 (0.587–0.619) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.200 (4.190–4.230) | 4.160 (4.140–4.200) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.370 (4.060–4.460) | 3.960 (3.860–4.130) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.710 (4.630–4.760) | 4.480 (4.440–4.510) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.590 (1.560–1.600) | 1.580 (1.570–1.600) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.980 (3.950–4.040) | 3.620 (3.530–3.720) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.940 (0.801–0.960) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 14.360 (14.030–14.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.810 (9.750–9.960) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.000 (8.890–9.050) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.970 (0.960–1.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.710 (1.690–1.740) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.250 (2.160–2.300) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.700 (2.620–2.730) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.460 (1.330–1.530) | — | — | 1.470 (1.310–1.580) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.850 (8.550–8.950) | — | — | 6.760 (6.730–6.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.030 (4.980–5.030) | 5.530 (5.490–5.550) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.200 (10.020–10.250) | 9.700 (9.560–9.740) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.450 (1.340–1.530) | 2.640 (2.590–2.690) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.790 (2.650–2.820) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.050 (2.010–2.180) | — | — | 2.040 (1.950–2.200) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.890 (1.800–2.010) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.520 (1.460–1.580) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.370 (1.320–1.390) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.870 (0.836–0.880) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.410 (5.340–5.480) | 5.560 (5.360–5.590) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.690 (6.220–6.750) | 5.910 (5.770–6.170) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.260 (7.220–7.300) | 6.990 (6.890–7.020) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.450 (2.430–2.480) | 2.440 (2.430–2.500) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.370 (1.280–1.400) | 1.350 (1.340–1.420) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.960 (0.880–1.000) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 7.740 (7.420–7.820) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.760 (3.710–3.840) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.990 (2.950–3.110) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 3.450 (3.260–3.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.860 (1.820–1.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.890 (1.860–1.900) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.050 (1.020–1.110) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.000 (0.940–1.120) | — | — | 0.980 (0.950–1.030) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.420 (2.410–2.530) | — | — | 4.020 (4.010–4.080) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.410 (2.380–2.460) | 3.140 (3.060–3.190) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 3.310 (3.240–3.400) | 5.460 (5.450–5.680) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.850 (1.780–1.870) | 2.110 (2.050–2.170) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.910 (0.870–0.920) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.843 (0.830–0.860) | — | — | 0.838 (0.830–0.890) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.810 (0.802–0.910) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.776 (0.715–0.790) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.920 (0.870–0.940) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.791 (0.763–0.810) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.060 (4.000–4.090) | 4.870 (4.700–4.960) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.020 (1.940–2.310) | 4.250 (3.810–4.770) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.990 (3.930–4.020) | 4.400 (4.350–4.450) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.370 (1.340–1.430) | 1.480 (1.460–1.530) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.580 (3.480–3.870) | 2.580 (2.350–2.740) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.500 (1.400–1.550) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.040 (17.470–18.250) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.770 (12.730–12.910) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.340 (7.220–7.570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 15.960 (15.480–16.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.300 (3.220–3.470) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.760 (3.690–3.790) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.780 (1.660–1.980) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.840 (1.440–2.010) | — | — | 1.630 (1.530–2.090) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.520 (4.430–4.580) | — | — | 5.730 (5.660–5.860) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.160 (4.020–4.200) | 5.060 (4.930–5.100) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.820 (4.720–4.930) | 6.870 (6.790–7.110) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.760 (2.700–2.840) | 3.080 (3.040–3.220) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.430 (1.400–1.470) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.510 (1.460–1.520) | — | — | 1.550 (1.460–1.630) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.330 (1.320–1.570) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.170 (1.140–1.240) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.550 (1.500–1.570) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.130 (1.090–1.210) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.150 (5.090–5.180) | 6.010 (5.980–6.100) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.980 (3.560–4.700) | 6.070 (5.840–6.910) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.320 (5.290–5.360) | 6.670 (6.620–6.730) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.840 (1.730–1.880) | 1.870 (1.760–1.930) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 12.340 (12.040–12.610) | 9.280 (9.070–9.600) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 19.260 (18.500–19.840) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 40.310 (38.900–41.100) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.520 (33.000–34.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.150 (24.970–25.390) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45.400 (44.220–46.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 12.860 (9.590–13.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.870 (5.550–6.130) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.170 (2.990–3.680) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.620 (3.080–3.840) | — | — | 3.610 (3.290–4.120) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.990 (7.830–8.110) | — | — | 8.170 (8.060–8.220) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.280 (7.190–7.520) | 8.260 (8.150–8.360) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.560 (8.400–8.590) | 10.540 (10.320–10.560) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 7.470 (7.070–7.670) | 5.020 (4.970–5.120) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.650 (2.550–2.850) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.160 (3.100–3.310) | — | — | 3.210 (3.020–3.460) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.380 (2.360–2.540) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.210 (1.980–2.320) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.300 (3.020–3.600) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.930 (1.780–1.990) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.760 (7.690–7.790) | 8.330 (8.180–8.500) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.750 (6.530–7.280) | 10.770 (10.690–11.510) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.140 (8.000–8.200) | 9.550 (9.350–9.600) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.900 (3.600–4.020) | 4.020 (3.750–4.090) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 21.400 (21.250–21.770) | 17.850 (17.770–18.780) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 44.370 (40.080–45.520) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 65.330 (63.180–66.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 54.300 (53.710–55.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 44.190 (43.850–44.310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 74.760 (74.000–75.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 44.510 (43.760–45.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 10.610 (8.590–15.840) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.070 (4.660–5.790) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.390 (5.220–5.420) | — | — | 5.440 (4.810–5.830) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.370 (11.110–11.620) | — | — | 10.860 (10.830–10.940) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.880 (9.800–10.010) | 10.670 (10.400–10.720) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.350 (12.140–12.740) | 14.130 (14.120–14.250) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.580 (13.150–13.970) | 7.190 (7.080–8.140) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 4.300 (4.070–4.420) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.850 (4.580–5.490) | — | — | 4.980 (4.680–5.420) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.480 (3.220–3.640) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.550 (3.450–5.000) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.070 (3.320–4.420) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 2.540 (2.410–2.770) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.530 (14.260–15.770) | 15.160 (14.600–17.060) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.330 (9.790–11.510) | 15.880 (14.320–16.700) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.790 (10.770–10.840) | 12.170 (12.060–12.390) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.220 (5.090–5.790) | 5.900 (5.610–6.410) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 56,707 | 61,070 | 64,429 | 65,272 |
| volucer embedded PHP (no hop, lanes) (w=12) | 157,649 | 191,085 | 197,041 | 193,719 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 189,765 | 234,946 | 234,509 | 234,436 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 51,319 | 53,636 | 56,587 | 60,422 |
| ePHPm per_request (one PHP thread per request) (w=16) | 48,969 | 52,907 | 52,827 | 52,869 |
| ePHPm worker (warm, one boot per worker) (w=16) | 127,117 | 148,590 | 149,640 | 147,227 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 149,828 | 206,144 | 246,211 | 262,467 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 198,960 | 289,579 | 364,259 | 399,485 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 27,480 | 27,596 | 27,289 | 27,191 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 125,155 | 123,472 | 121,739 | 121,807 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 119,880 | 141,269 | 143,912 | 138,500 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 173,763 | 206,141 | 214,928 | 219,487 |
| volucer embedded NTS prefork, per_request mode (w=12) | 55,505 | 57,511 | 56,954 | 56,582 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 130,767 | 140,409 | 141,513 | 137,401 |
| volucer embedded NTS prefork, per_request mode (w=16) | 55,213 | 56,257 | 56,317 | 56,422 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 97,347 | 98,529 | 95,806 | 94,239 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 39,517 | 39,802 | 39,380 | 39,053 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 128,696 | 149,688 | 152,830 | 152,251 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 177,664 | 219,209 | 219,705 | 217,326 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 129,161 | 139,077 | 145,672 | 143,469 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 163,336 | 169,249 | 168,590 | 170,359 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 96,207 | 104,970 | 98,692 | 96,008 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 40,094 | 42,734 | 42,157 | 41,838 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 130,271 | 147,188 | 150,177 | 149,354 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.2 | 830.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.1 | 1,467.2 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.1 | 325.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.5 | 432.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.4 | 684.1 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.5 | 1,082.3 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.7 | 240.5 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.3 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.9 | 891.2 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.3 | 430.7 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 81.9 | 392.1 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.3 | 865.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 371.4 | 808.1 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.4 | 2,066.4 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.8 | 118.8 | 118.8 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.2 | 130.2 | 130.2 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,065.4 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.2 | 2,041.3 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.1 | 1,032.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.8 | 1,736.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 459.9 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.2 | 448.1 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.6 | 918.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.4 | 70.0 | 64.4 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.3 | 327.8 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 58.3 | 317.4 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.2 | 65.9 | 60.2 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.1 | 342.9 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.4 | 424.0 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 84.4 | 86.9 | 84.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.0 | 94.5 | 92.0 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.9 | 98.5 | 95.9 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.1 | 109.5 | 107.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.2 | 64: 119.1 | 23.9 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 81.9 | 32: 101.3 | 19.4 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 371.4 | 32: 843.4 | 472.0 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.8 | 8: 130.2 | 11.4 | 4 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.2 | 31.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.1 | 64: 101.8 | 15.7 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.2 | 32: 99.6 | 19.4 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 60.2 | 5.5 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.1 | 16: 55.4 | 4.3 | 4 | 1.1 |
| ePHPm per_request (one PHP thread per request) | on | 16: 84.4 | 24: 92.0 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.9 | 24: 107.1 | 11.2 | 8 | 1.4 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.3 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 158.2 | 1,918.9 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 15 | 93.5 | 439.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.8 | 449.0 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.3 | 1,046.8 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 137.1 | 2,003.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.2 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.4 | 1,046.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 1,998.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.4 | 497.2 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 112.6 | 489.0 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 141.5 | 1,081.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.1 | 831.2 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.3 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 149.2 | 149.2 | 149.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.9 | 159.9 | 159.9 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.8 | 1,072.7 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.8 | 2,051.3 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.3 | 1,073.0 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.4 | 2,048.0 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.6 | 482.5 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.2 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,079.2 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.1 | 87.7 | 82.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.2 | 73.0 | 67.2 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.1 | 348.8 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.3 | 349.9 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.1 | 74.9 | 69.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.8 | 80.5 | 74.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 63.1 | 354.7 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 69.5 | 455.2 | 3.9 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.7 | 106.1 | 103.7 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.4 | 120.8 | 118.4 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.3 | 64: 158.2 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 112.6 | 32: 141.5 | 28.9 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 395.1 | 32: 862.8 | 467.7 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 149.2 | 8: 159.9 | 10.7 | 4 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32: 93.8 | 64: 126.8 | 33.0 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.3 | 64: 127.4 | 31.1 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.2 | 32: 113.6 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.1 | 16: 74.8 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 63.1 | 16: 69.5 | 6.4 | 4 | 1.6 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.7 | 24: 118.4 | 14.7 | 8 | 1.8 |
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

Rows: `results/matrix-0.10.0-rc.7/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.7/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 77,301 (75,555–79,370) | 77,535 (76,214–78,319) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 149,827 (148,594–152,041) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,414 (19,254–19,680) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,498 (27,334–27,765) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 27,952 (27,789–28,341) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 88,972 (88,320–90,301) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 98,025 (96,108–101,927) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 98,240 (96,232–100,454) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 99,797 (98,008–101,035) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 152,164 (149,069–153,705) | — | — | 151,911 (147,018–154,871) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 33,918 (33,639–34,602) | — | — | 41,208 (41,144–41,359) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,634 (25,574–25,846) | 22,337 (22,136–22,601) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,373 (24,940–25,510) | 25,011 (24,834–25,078) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 92,722 (92,094–93,787) | 88,769 (88,060–89,328) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 107,174 (105,889–109,666) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 141,613 (133,959–144,061) | — | — | 139,920 (136,902–145,948) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 129,534 (126,900–134,069) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 161,899 (157,405–165,742) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 122,489 (119,321–124,066) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 164,712 (163,038–166,872) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 33,390 (33,176–34,011) | 33,329 (33,182–33,415) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 35,432 (33,851–35,708) | 35,299 (35,121–35,555) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,545 (34,444–34,687) | 33,818 (33,676–34,234) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 107,555 (106,636–110,515) | 105,957 (104,087–108,211) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 77,813 (75,991–78,414) | 83,834 (83,085–84,189) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 184,480 (175,285–189,485) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,382 (19,113–19,812) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,554 (27,239–27,659) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,658 (29,176–29,674) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 87,458 (86,946–87,748) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 111,360 (110,418–113,828) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 107,959 (107,205–110,771) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 119,376 (115,582–120,927) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 186,856 (181,125–194,547) | — | — | 191,778 (185,767–204,097) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 33,751 (33,337–34,856) | — | — | 40,730 (40,230–41,130) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,060 (25,951–26,075) | 22,553 (22,213–22,696) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,058 (24,792–25,256) | 25,743 (25,442–25,752) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 101,969 (100,527–103,216) | 93,090 (92,805–93,577) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 120,229 (117,544–121,842) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 150,396 (139,098–153,982) | — | — | 148,984 (145,982–157,205) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 166,780 (164,311–168,454) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 199,728 (196,512–208,120) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 157,415 (156,566–160,772) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 228,942 (220,537–235,864) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 34,625 (34,250–35,155) | 34,524 (34,045–34,634) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 35,944 (35,448–36,185) | 35,757 (35,475–35,813) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,821 (34,760–34,936) | 35,160 (35,120–35,682) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 128,785 (126,871–129,706) | 126,457 (125,420–127,024) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 76,281 (74,532–76,325) | 79,676 (78,521–80,791) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 185,274 (175,024–194,223) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,341 (18,974–19,717) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,408 (27,188–27,648) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,319 (28,972–29,367) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 86,841 (85,985–87,067) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 110,821 (109,510–113,720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110,409 (109,106–111,584) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 125,218 (122,785–125,866) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 193,183 (191,454–205,305) | — | — | 200,665 (188,949–207,896) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,450 (33,772–35,066) | — | — | 41,098 (40,761–41,606) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,154 (25,838–26,271) | 22,624 (22,156–22,671) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 24,731 (24,684–25,068) | 25,190 (24,996–25,357) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 101,955 (101,243–102,908) | 94,829 (94,588–95,555) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 116,090 (114,037–121,608) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 150,931 (139,472–153,256) | — | — | 151,049 (142,248–156,151) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 180,248 (173,861–181,689) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 208,956 (198,575–214,248) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 186,729 (184,498–189,374) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 285,425 (280,109–294,792) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 35,459 (35,068–35,498) | 35,198 (34,952–35,423) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 35,795 (35,024–36,071) | 35,516 (35,452–36,024) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,565 (34,342–34,974) | 35,330 (35,115–35,506) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 127,902 (125,869–128,221) | 125,909 (123,789–126,863) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 75,203 (73,114–76,023) | 79,244 (77,299–79,879) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 177,609 (173,209–189,739) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,214 (19,007–19,458) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,091 (27,029–27,708) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 28,923 (28,862–29,108) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 87,058 (85,775–88,236) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 110,530 (109,993–112,852) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110,081 (108,040–112,256) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 125,226 (124,733–127,729) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 196,633 (193,894–206,377) | — | — | 197,538 (184,519–212,654) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,583 (34,084–35,400) | — | — | 41,395 (41,136–41,748) | — |
| FrankenPHP worker (warm, embedded) | on | — | 25,977 (25,688–26,159) | 22,252 (7,358–22,707) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 24,678 (24,426–24,746) | 25,100 (24,967–25,318) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 100,732 (100,178–101,611) | 98,689 (97,306–99,917) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 117,011 (111,168–124,150) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 145,046 (144,101–155,970) | — | — | 150,018 (144,307–157,186) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 180,254 (176,130–181,126) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 210,942 (202,460–220,270) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 194,998 (191,757–195,439) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 315,762 (311,131–323,225) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38,805 (38,519–39,185) | 38,285 (38,061–38,640) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 35,770 (35,260–36,079) | 35,488 (35,381–35,541) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,368 (34,161–34,718) | 35,148 (34,771–35,172) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 126,909 (126,036–129,162) | 124,549 (123,217–125,548) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 83,834 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 185,274 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 19,414 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 27,554 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 29,658 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 88,972 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 111,360 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 110,409 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 125,226 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 200,665 | 32 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 41,395 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 26,154 | 4 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 25,743 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 101,969 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 120,229 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 151,049 | 32 | — | on | 256 |
| volucer embedded PHP (no hop, lanes) | 180,254 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 210,942 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 194,998 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 315,762 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 38,805 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 35,944 | 12 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 35,330 | 24 | — | on | 256 |
| ePHPm worker (warm, one boot per worker) | 128,785 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 75,203 | 79,244 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 196,633 | — | — | 197,538 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 34,583 | — | — | 41,395 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 25,977 | 22,252 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 24,678 | 25,100 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 100,732 | 98,689 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 145,046 | — | — | 150,018 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 38,805 | 38,285 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 35,770 | 35,488 | — | — | — | w=12 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 34,368 | 35,148 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 126,909 | 124,549 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.722 (0.707–0.740) | 0.722 (0.714–0.735) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.344 (0.339–0.348) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 3.040 (2.990–3.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.000 (1.980–2.020) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.050 (2.030–2.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.380 (0.377–0.392) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.436 (0.404–0.443) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.424 (0.397–0.452) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.553 (0.543–0.577) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.333 (0.328–0.337) | — | — | 0.332 (0.327–0.351) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.690 (1.660–1.710) | — | — | 1.270 (1.270–1.270) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.250 (2.230–2.260) | 2.540 (2.510–2.560) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 2.270 (2.260–2.320) | 2.230 (2.210–2.250) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.441 (0.431–0.445) | 0.440 (0.429–0.443) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.526 (0.509–0.529) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.372 (0.368–0.396) | — | — | 0.378 (0.360–0.389) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.426 (0.408–0.436) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.329 (0.320–0.336) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.448 (0.442–0.461) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.314 (0.308–0.316) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.580 (1.560–1.590) | 1.510 (1.500–1.510) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.630 (1.500–1.740) | 1.440 (1.380–1.540) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.560 (1.560–1.570) | 1.460 (1.440–1.470) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.484 (0.471–0.488) | 0.490 (0.479–0.498) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.390 (1.380–1.420) | 1.340 (1.330–1.360) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.554 (0.544–0.611) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.180 (6.060–6.260) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.150 (4.130–4.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.620 (3.620–3.670) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.596 (0.590–0.609) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.779 (0.727–0.789) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.822 (0.775–0.839) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.920 (0.910–0.970) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.541 (0.511–0.547) | — | — | 0.518 (0.485–0.553) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.410 (3.300–3.460) | — | — | 2.680 (2.640–2.700) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.500 (4.490–4.500) | 5.140 (5.110–5.220) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.690 (4.650–4.740) | 4.380 (4.380–4.410) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.910 (0.860–0.940) | 1.040 (1.010–1.040) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.960 (0.950–0.990) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.707 (0.694–0.773) | — | — | 0.720 (0.677–0.734) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.662 (0.652–0.670) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.541 (0.518–0.547) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.693 (0.677–0.698) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.449 (0.440–0.469) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.240 (3.200–3.290) | 3.180 (3.160–3.200) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.310 (3.150–3.400) | 2.880 (2.810–3.070) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.250 (3.240–3.260) | 3.030 (2.990–3.040) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.870 (0.860–0.880) | 0.880 (0.870–0.890) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.160 (3.130–3.230) | 2.800 (2.750–2.860) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.860 (0.741–0.950) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.170 (12.900–13.410) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.110 (9.040–9.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.210 (8.190–8.280) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.990 (0.980–1.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.470 (1.450–1.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.010 (2.000–2.030) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.860 (1.830–1.940) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.070 (1.060–1.080) | — | — | 1.040 (1.000–1.120) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.150 (7.020–7.280) | — | — | 5.760 (5.680–5.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.510 (9.460–9.640) | 10.940 (10.920–11.180) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.090 (9.970–10.120) | 9.640 (9.600–9.790) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.580 (1.540–1.640) | 2.400 (2.370–2.410) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.120 (2.040–2.140) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.500 (1.480–1.640) | — | — | 1.500 (1.440–1.600) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.300 (1.260–1.360) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.120 (1.050–1.210) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.210 (1.170–1.220) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.766 (0.745–0.772) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.900 (6.870–6.980) | 6.880 (6.820–6.920) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.800 (6.540–6.930) | 6.150 (5.910–6.420) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.110 (7.020–7.140) | 6.780 (6.740–6.820) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.860 (1.860–1.880) | 1.880 (1.860–1.910) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.030 (4.960–5.180) | 4.440 (4.380–4.550) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.090 (0.900–1.130) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 20.270 (19.980–20.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14.150 (13.840–14.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 13.090 (13.000–13.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.420 (1.410–1.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.060 (2.060–2.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.980 (2.930–3.160) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.900 (2.780–2.960) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.620 (1.520–1.650) | — | — | 1.610 (1.510–1.700) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.930 (10.680–11.110) | — | — | 8.850 (8.760–8.910) | — |
| FrankenPHP worker (warm, embedded) | on | — | 14.670 (14.560–14.830) | 17.050 (16.730–17.380) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 15.480 (15.450–15.650) | 14.940 (14.840–15.070) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.060 (1.920–2.100) | 3.540 (3.450–3.620) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.200 (3.070–3.300) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.400 (2.240–2.410) | — | — | 2.310 (2.160–2.450) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.020 (2.010–2.060) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.680 (1.610–1.720) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.750 (1.680–1.760) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.060 (1.020–1.080) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.090 (9.010–9.130) | 9.180 (9.070–9.210) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.470 (10.360–10.740) | 9.380 (9.140–9.600) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.990 (10.890–11.070) | 10.590 (10.560–10.700) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.890 (2.860–2.910) | 2.890 (2.880–2.930) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.720 (1.660–1.780) | 1.700 (1.680–1.760) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.100 (1.050–1.130) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10.460 (10.150–10.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 5.590 (5.560–5.640) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.140 (4.110–4.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 6.270 (6.130–6.490) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.760 (2.700–2.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.790 (2.740–2.820) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.430 (1.290–1.450) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.110 (1.080–1.220) | — | — | 1.170 (1.100–1.210) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.980 (2.920–3.010) | — | — | 4.630 (4.620–4.650) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.700 (3.640–3.790) | 4.760 (4.710–4.890) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.310 (4.280–4.380) | 6.710 (6.640–6.940) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.820 (2.790–2.880) | 3.370 (3.360–3.440) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.180 (1.140–1.230) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.010 (0.990–1.110) | — | — | 1.010 (1.000–1.060) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.070 (1.050–1.120) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.870 (0.838–0.970) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.110 (1.090–1.130) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.980 (0.940–0.990) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.640 (4.630–4.700) | 5.890 (5.750–6.010) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.470 (2.980–4.970) | 5.410 (5.210–5.930) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.440 (5.410–5.480) | 6.630 (6.600–6.870) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.670 (1.650–1.700) | 1.750 (1.680–1.850) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.830 (4.750–5.070) | 3.320 (3.220–3.340) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.960 (1.750–2.180) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 23.410 (23.050–23.520) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.770 (17.770–18.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 12.110 (11.780–12.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 24.000 (23.420–24.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 7.090 (6.860–7.610) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.730 (5.600–5.980) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.770 (2.590–3.110) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.010 (1.920–2.410) | — | — | 2.000 (1.880–2.180) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.410 (5.190–5.430) | — | — | 7.230 (7.160–7.320) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.450 (6.340–6.510) | 7.810 (7.730–7.960) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.820 (6.700–6.860) | 9.320 (9.070–9.760) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.710 (4.450–4.980) | 5.000 (4.860–5.240) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.900 (1.820–1.920) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.790 (1.740–1.910) | — | — | 1.810 (1.700–2.030) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.110 (2.010–2.160) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.380 (1.370–1.510) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.980 (1.900–2.120) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.430 (1.270–1.600) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.430 (6.400–6.500) | 7.440 (7.360–7.740) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.350 (5.800–6.530) | 9.970 (8.720–10.610) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.060 (7.020–7.090) | 8.910 (8.830–8.980) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.200 (2.150–2.270) | 2.320 (2.250–2.330) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 15.390 (15.260–15.830) | 11.040 (10.690–11.740) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 22.600 (21.940–23.320) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 52.520 (50.790–53.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 46.880 (46.440–47.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 39.210 (38.280–39.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 64.110 (62.990–64.970) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 40.280 (36.700–41.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 9.180 (8.610–9.430) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.710 (4.950–5.740) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.120 (4.040–4.260) | — | — | 4.250 (3.740–4.580) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 9.550 (9.340–9.680) | — | — | 9.810 (9.740–10.110) | — |
| FrankenPHP worker (warm, embedded) | on | — | 12.130 (11.830–12.270) | 14.320 (14.260–14.510) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.440 (12.200–12.710) | 15.650 (15.350–16.020) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 12.100 (12.060–12.330) | 7.990 (7.720–8.110) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.980 (3.270–4.410) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.640 (3.410–3.900) | — | — | 3.640 (3.560–3.930) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.170 (3.470–4.420) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.670 (2.500–3.010) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.260 (4.150–4.440) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 2.330 (2.160–2.610) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.260 (10.250–10.390) | 11.110 (11.040–11.240) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 11.370 (11.120–12.410) | 16.040 (15.940–17.170) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.030 (10.880–11.190) | 12.630 (12.560–12.770) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.290 (4.130–4.450) | 4.710 (4.580–4.820) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 26.560 (26.410–27.290) | 21.620 (21.360–22.590) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 52.460 (47.540–53.720) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 80.910 (78.800–81.240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 76.510 (74.860–76.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 66.950 (66.490–68.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 102.790 (102.070–104.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 83.200 (78.010–85.240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 23.550 (17.250–26.450) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 7.140 (6.540–7.700) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.200 (6.050–6.460) | — | — | 6.350 (5.650–6.940) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.640 (13.190–13.770) | — | — | 13.240 (13.170–13.450) | — |
| FrankenPHP worker (warm, embedded) | on | — | 17.590 (17.400–17.830) | 20.940 (20.590–22.170) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.110 (17.980–18.280) | 20.900 (20.880–20.970) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 20.970 (20.680–21.210) | 11.420 (11.060–11.840) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.560 (5.410–7.170) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 5.960 (5.460–6.140) | — | — | 5.900 (5.640–6.610) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.350 (5.280–5.580) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 5.040 (4.610–6.650) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.810 (5.640–5.890) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.100 (2.970–3.340) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.450 (19.240–19.560) | 20.520 (20.100–21.730) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15.820 (14.880–16.420) | 22.920 (22.510–24.240) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.980 (14.820–15.020) | 16.540 (16.410–16.600) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.770 (5.300–5.850) | 6.850 (6.580–7.210) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 22,337 | 22,553 | 22,624 | 22,252 |
| volucer embedded PHP (no hop, lanes) (w=12) | 129,534 | 166,780 | 180,248 | 180,254 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 161,899 | 199,728 | 208,956 | 210,942 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 33,329 | 34,524 | 35,198 | 38,285 |
| ePHPm per_request (one PHP thread per request) (w=16) | 33,818 | 35,160 | 35,330 | 35,148 |
| ePHPm worker (warm, one boot per worker) (w=16) | 105,957 | 126,457 | 125,909 | 124,549 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 122,489 | 157,415 | 186,729 | 194,998 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 164,712 | 228,942 | 285,425 | 315,762 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 19,414 | 19,382 | 19,341 | 19,214 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 88,972 | 87,458 | 86,841 | 87,058 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 99,797 | 119,376 | 125,218 | 125,226 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 152,164 | 186,856 | 193,183 | 196,633 |
| volucer embedded NTS prefork, per_request mode (w=12) | 35,432 | 35,944 | 35,795 | 35,770 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 107,174 | 120,229 | 116,090 | 117,011 |
| volucer embedded NTS prefork, per_request mode (w=16) | 35,299 | 35,757 | 35,516 | 35,488 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 77,301 | 77,813 | 76,281 | 75,203 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 27,498 | 27,554 | 27,408 | 27,091 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 98,025 | 111,360 | 110,821 | 110,530 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 151,911 | 191,778 | 200,665 | 197,538 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 92,722 | 101,969 | 101,955 | 100,732 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 139,920 | 148,984 | 151,049 | 150,018 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 77,535 | 83,834 | 79,676 | 79,244 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 27,952 | 29,658 | 29,319 | 28,923 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 98,240 | 107,959 | 110,409 | 110,081 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.2 | 830.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.1 | 1,467.2 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.1 | 325.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.5 | 432.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.4 | 684.1 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.5 | 1,082.3 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.7 | 240.5 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.3 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.9 | 891.2 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.3 | 430.7 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 81.9 | 392.1 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.3 | 865.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 371.4 | 808.1 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.4 | 2,066.4 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.8 | 118.8 | 118.8 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.2 | 130.2 | 130.2 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,065.4 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.2 | 2,041.3 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.1 | 1,032.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.8 | 1,736.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 459.9 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.2 | 448.1 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.6 | 918.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.4 | 70.0 | 64.4 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.3 | 327.8 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 58.3 | 317.4 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.2 | 65.9 | 60.2 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.1 | 342.9 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.4 | 424.0 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 84.4 | 86.9 | 84.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.0 | 94.5 | 92.0 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.9 | 98.5 | 95.9 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.1 | 109.5 | 107.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.2 | 64: 119.1 | 23.9 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 81.9 | 32: 101.3 | 19.4 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 371.4 | 32: 843.4 | 472.0 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.8 | 8: 130.2 | 11.4 | 4 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.2 | 31.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.1 | 64: 101.8 | 15.7 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.2 | 32: 99.6 | 19.4 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 60.2 | 5.5 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.1 | 16: 55.4 | 4.3 | 4 | 1.1 |
| ePHPm per_request (one PHP thread per request) | on | 16: 84.4 | 24: 92.0 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.9 | 24: 107.1 | 11.2 | 8 | 1.4 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.3 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 158.2 | 1,918.9 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 15 | 93.5 | 439.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.8 | 449.0 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.3 | 1,046.8 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 137.1 | 2,003.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.2 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.4 | 1,046.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 1,998.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.4 | 497.2 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 112.6 | 489.0 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 141.5 | 1,081.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.1 | 831.2 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.3 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 149.2 | 149.2 | 149.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.9 | 159.9 | 159.9 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.8 | 1,072.7 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.8 | 2,051.3 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.3 | 1,073.0 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.4 | 2,048.0 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.6 | 482.5 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.2 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,079.2 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.1 | 87.7 | 82.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.2 | 73.0 | 67.2 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.1 | 348.8 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.3 | 349.9 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.1 | 74.9 | 69.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.8 | 80.5 | 74.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 63.1 | 354.7 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 69.5 | 455.2 | 3.9 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.7 | 106.1 | 103.7 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.4 | 120.8 | 118.4 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.3 | 64: 158.2 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 112.6 | 32: 141.5 | 28.9 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 395.1 | 32: 862.8 | 467.7 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 149.2 | 8: 159.9 | 10.7 | 4 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32: 93.8 | 64: 126.8 | 33.0 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.3 | 64: 127.4 | 31.1 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.2 | 32: 113.6 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.1 | 16: 74.8 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 63.1 | 16: 69.5 | 6.4 | 4 | 1.6 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.7 | 24: 118.4 | 14.7 | 8 | 1.8 |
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

Rows: `results/matrix-0.10.0-rc.7/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.7/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,771 (60,561–62,147) | 60,846 (60,422–62,335) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 150,016 (141,700–150,869) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,453 (10,420–10,539) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,509 (14,431–14,624) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,545 (14,414–14,784) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,569 (52,146–53,765) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 65,540 (63,448–67,466) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 64,093 (64,012–65,747) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 80,262 (78,610–80,392) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 152,705 (146,346–158,233) | — | — | 149,767 (142,188–151,698) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,544 (30,266–30,696) | — | — | 35,452 (35,272–35,934) | — |
| FrankenPHP worker (warm, embedded) | on | — | 45,809 (45,308–46,541) | 49,344 (48,811–49,784) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,473 (13,439–13,762) | 13,619 (13,550–13,628) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,102 (64,574–65,577) | 60,196 (59,398–60,314) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 90,430 (88,115–90,836) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 143,222 (139,502–148,471) | — | — | 145,186 (139,892–146,942) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 107,514 (107,209–108,194) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 160,683 (158,629–163,961) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 96,393 (94,942–98,929) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 161,463 (160,302–166,711) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,182 (16,056–16,264) | 16,874 (16,467–16,922) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,346 (14,414–15,507) | 15,953 (15,906–16,117) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,718 (16,632–16,827) | 17,362 (17,262–17,477) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 87,970 (87,360–89,664) | 85,952 (85,870–87,474) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,157 (60,015–61,985) | 64,749 (64,493–66,344) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 175,541 (172,579–176,574) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,419 (10,371–10,546) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,430 (14,342–14,628) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,657 (14,386–14,933) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,454 (51,338–52,995) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,614 (66,793–68,724) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,011 (67,680–69,662) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 89,645 (88,928–92,671) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 190,552 (188,926–199,710) | — | — | 192,964 (187,265–199,771) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,340 (30,173–30,898) | — | — | 35,504 (35,428–35,811) | — |
| FrankenPHP worker (warm, embedded) | on | — | 46,273 (45,436–46,721) | 52,128 (51,621–52,908) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,527 (13,359–13,715) | 13,529 (13,462–13,658) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,896 (65,345–66,387) | 64,397 (63,394–64,766) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 103,798 (102,955–105,222) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 153,474 (148,379–160,219) | — | — | 159,024 (151,157–160,408) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 124,451 (122,203–125,443) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 200,265 (195,116–206,095) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 113,020 (112,706–113,953) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 223,824 (218,253–228,803) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,366 (16,050–16,394) | 17,018 (16,560–17,183) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,628 (15,584–15,785) | 16,207 (16,104–16,252) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,833 (16,670–16,981) | 17,708 (17,631–17,712) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,250 (102,092–104,308) | 103,455 (102,412–104,230) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,033 (60,088–61,181) | 63,492 (63,203–64,241) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 173,331 (172,781–176,705) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,360 (10,254–10,499) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,430 (14,319–14,533) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,553 (14,211–14,804) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,788 (51,254–52,580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,082 (66,524–67,828) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,656 (67,523–69,071) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 97,061 (94,930–98,623) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 202,139 (196,767–217,515) | — | — | 201,678 (190,846–212,496) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,613 (30,168–31,163) | — | — | 35,666 (35,117–35,830) | — |
| FrankenPHP worker (warm, embedded) | on | — | 47,336 (46,060–47,710) | 53,814 (53,451–54,769) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,602 (13,366–13,647) | 13,596 (13,473–13,775) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,163 (64,784–65,813) | 65,662 (64,910–66,307) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 109,082 (106,535–109,523) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 155,430 (152,996–161,184) | — | — | 160,421 (153,538–168,102) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 132,480 (130,591–133,051) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 213,675 (205,820–232,380) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 120,113 (116,931–121,589) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 273,055 (269,363–277,454) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,335 (16,264–16,382) | 16,956 (16,676–17,124) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,631 (15,530–15,712) | 16,192 (16,103–16,258) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,847 (16,660–16,934) | 17,640 (17,571–17,727) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 104,302 (103,645–104,897) | 103,635 (103,440–103,890) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 60,358 (59,772–60,561) | 62,611 (61,997–63,831) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 170,895 (169,824–172,148) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,337 (10,167–10,415) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,294 (14,093–14,483) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,406 (14,360–14,575) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,523 (50,802–52,316) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,082 (66,313–67,858) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,163 (67,353–69,544) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 98,220 (95,545–98,898) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 205,879 (205,575–211,694) | — | — | 199,361 (187,809–206,735) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 30,640 (30,559–31,056) | — | — | 35,647 (35,555–36,036) | — |
| FrankenPHP worker (warm, embedded) | on | — | 46,728 (45,588–48,532) | 54,365 (52,571–55,104) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,506 (13,446–13,617) | 13,634 (13,395–13,732) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 64,745 (64,257–65,017) | 65,221 (65,135–65,821) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 110,278 (107,582–111,379) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 161,553 (152,703–167,217) | — | — | 160,891 (155,820–175,153) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 135,492 (131,802–137,270) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 212,230 (206,649–227,166) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 121,619 (119,164–123,182) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 292,737 (287,107–296,708) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 17,326 (17,226–17,382) | 18,249 (18,063–18,409) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,459 (15,418–15,605) | 16,091 (16,034–16,257) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,805 (16,671–16,862) | 17,591 (17,536–17,697) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,655 (102,841–104,010) | 102,699 (101,910–102,787) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 64,749 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 175,541 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 10,453 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 14,509 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 14,657 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 52,569 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 67,614 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 68,656 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 98,220 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 205,879 | 12 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 35,666 | 32 | — | on | 256 |
| FrankenPHP worker (warm, embedded) | 54,365 | 8 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 13,634 | 64 | — | on | 384 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 65,896 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 110,278 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 161,553 | 12 | — | on | 384 |
| volucer embedded PHP (no hop, lanes) | 135,492 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 213,675 | 8 | — | on | 256 |
| volucer embedded NTS prefork (no hop, forked workers) | 121,619 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 292,737 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 18,249 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 16,207 | 16 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 17,708 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 104,302 | 16 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 60,358 | 62,611 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 205,879 | — | — | 199,361 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 30,640 | — | — | 35,647 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 46,728 | 54,365 | — | — | — | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 13,506 | 13,634 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 64,745 | 65,221 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 161,553 | — | — | 160,891 | — | w=12 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 17,326 | 18,249 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 15,459 | 16,091 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 16,805 | 17,591 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 103,655 | 102,699 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.910 (0.910–0.930) | 0.930 (0.910–0.940) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.337 (0.328–0.357) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 5.640 (5.610–5.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.900 (3.850–3.930) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.060 (3.990–4.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.449 (0.438–0.494) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.669 (0.573–0.726) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.653 (0.601–0.684) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.679 (0.670–0.688) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.318 (0.299–0.344) | — | — | 0.326 (0.291–0.346) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.900 (1.890–1.920) | — | — | 1.540 (1.520–1.550) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.230 (1.200–1.240) | 1.060 (1.040–1.070) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.280 (4.210–4.320) | 4.160 (4.160–4.200) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.539 (0.523–0.576) | 0.599 (0.557–0.619) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.557 (0.557–0.573) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.361 (0.344–0.371) | — | — | 0.352 (0.348–0.372) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.485 (0.480–0.491) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.327 (0.322–0.336) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.569 (0.558–0.579) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.308 (0.294–0.311) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.520 (3.520–3.550) | 3.230 (3.210–3.300) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.550 (3.430–4.240) | 3.480 (3.280–3.720) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.360 (3.340–3.370) | 3.030 (3.020–3.060) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.586 (0.574–0.590) | 0.590 (0.577–0.593) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.760 (1.730–1.790) | 1.710 (1.680–1.730) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.526 (0.509–0.588) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 11.430 (11.280–11.480) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.120 (8.020–8.180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.370 (7.240–7.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.030 (1.020–1.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.160 (1.130–1.170) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.230 (1.140–1.260) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.130 (1.070–1.220) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.511 (0.478–0.527) | — | — | 0.494 (0.476–0.520) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.850 (3.780–3.870) | — | — | 3.170 (3.140–3.170) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.480 (2.440–2.520) | 2.050 (2.020–2.070) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.690 (8.610–8.800) | 8.610 (8.520–8.680) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.150 (1.150–1.160) | 1.420 (1.370–1.430) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.870 (0.860–0.890) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.687 (0.656–0.713) | — | — | 0.664 (0.655–0.699) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.793 (0.777–0.809) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.547 (0.520–0.553) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.960 (0.920–0.980) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.449 (0.435–0.461) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.160 (7.140–7.320) | 6.730 (6.680–6.900) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.730 (7.150–7.850) | 6.640 (6.240–6.940) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 6.900 (6.840–6.960) | 6.330 (6.320–6.340) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.070 (1.060–1.080) | 1.040 (1.030–1.060) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.050 (4.020–4.090) | 3.570 (3.550–3.630) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.732 (0.707–0.757) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 24.250 (24.080–24.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.350 (17.210–17.480) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 16.970 (16.620–17.350) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.000 (1.940–2.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.140 (2.110–2.160) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.090 (3.000–3.150) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.280 (2.120–2.340) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.000 (0.910–1.010) | — | — | 1.030 (0.920–1.080) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.120 (7.990–8.230) | — | — | 6.780 (6.750–6.880) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.180 (5.120–5.340) | 4.320 (4.250–4.380) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.400 (18.330–18.630) | 18.280 (18.040–18.410) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.320 (2.280–2.440) | 3.590 (3.570–3.680) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.790 (1.750–1.840) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.450 (1.390–1.480) | — | — | 1.400 (1.320–1.470) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.600 (1.580–1.660) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.090 (0.990–1.170) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.940 (1.890–1.990) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.770 (0.742–0.775) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.300 (15.240–15.360) | 14.570 (14.450–14.820) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 16.130 (15.800–16.460) | 13.590 (13.380–14.300) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.760 (14.670–14.900) | 13.830 (13.800–13.950) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.300 (2.290–2.310) | 2.270 (2.260–2.280) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 6.330 (6.310–6.400) | 5.730 (5.620–5.820) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.920 (0.910–0.960) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 37.080 (36.970–37.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 26.640 (26.360–27.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 26.410 (26.130–26.550) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 7.650 (7.590–7.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.210 (3.170–3.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 4.570 (4.450–4.720) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.800 (3.680–3.880) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.480 (1.390–1.500) | — | — | 1.560 (1.460–1.700) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 12.410 (12.230–12.460) | — | — | 10.420 (10.330–10.450) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.080 (7.750–8.280) | 6.660 (6.570–6.930) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 28.310 (28.090–28.450) | 27.920 (27.710–28.390) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 3.430 (3.330–3.620) | 4.890 (4.710–4.990) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.840 (2.760–2.970) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.140 (2.090–2.250) | — | — | 2.120 (1.950–2.200) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.360 (2.360–2.410) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.650 (1.520–1.740) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.930 (2.910–2.970) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.080 (1.050–1.100) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 21.130 (21.040–21.250) | 19.890 (19.790–20.110) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 24.640 (23.810–24.910) | 20.740 (20.060–21.880) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 22.630 (22.490–22.690) | 21.360 (21.190–21.510) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.580 (3.560–3.600) | 3.540 (3.520–3.570) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.090 (2.080–2.220) | 2.120 (2.010–2.150) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.270 (1.160–1.280) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.440 (18.370–18.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.390 (10.220–10.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.730 (7.660–7.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 14.240 (14.120–14.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 5.310 (5.140–5.710) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.780 (5.690–6.150) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.150 (1.960–2.280) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.300 (1.260–1.590) | — | — | 1.400 (1.240–2.590) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.120 (3.100–3.150) | — | — | 4.700 (4.650–4.830) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.470 (2.400–2.480) | 3.535 (3.490–3.600) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.910 (6.840–7.510) | 9.850 (9.350–11.570) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 5.350 (5.170–5.410) | 6.660 (6.410–6.810) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.830 (2.760–2.900) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.100 (1.090–1.330) | — | — | 1.130 (1.060–1.250) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.710 (1.620–1.850) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.960 (0.930–0.970) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.670 (1.550–1.730) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.150 (1.150–1.180) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.710 (6.560–6.860) | 8.220 (8.100–8.430) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 8.670 (6.330–8.740) | 11.900 (11.310–12.230) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.700 (7.680–7.760) | 9.140 (9.080–9.440) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.170 (2.150–2.170) | 2.360 (2.260–2.370) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 7.450 (7.250–7.640) | 4.630 (4.350–5.130) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.880 (2.940–5.220) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.510 (41.210–41.860) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30.750 (30.200–31.490) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 26.000 (24.850–27.790) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 39.100 (37.710–40.670) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 24.030 (23.950–24.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 12.010 (11.880–12.440) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.620 (3.960–5.830) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.380 (2.030–2.550) | — | — | 2.110 (1.990–4.680) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.700 (5.620–5.730) | — | — | 7.310 (7.250–7.320) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.240 (4.110–4.280) | 5.710 (5.650–5.890) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11.840 (11.300–12.260) | 13.790 (13.280–15.480) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 10.800 (10.550–11.040) | 10.250 (10.060–11.150) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.420 (5.330–5.500) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.790 (1.720–1.840) | — | — | 1.740 (1.710–1.840) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.740 (3.640–3.810) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.450 (1.400–1.550) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.580 (3.290–3.840) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.890 (1.860–1.980) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.410 (10.330–10.550) | 11.640 (11.430–12.720) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 13.350 (12.290–14.860) | 20.440 (17.620–20.740) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.440 (11.310–11.700) | 13.400 (12.860–13.570) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.930 (2.920–2.950) | 3.170 (3.140–3.290) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 21.080 (21.070–21.630) | 14.650 (14.360–14.960) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 29.250 (28.520–29.840) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 92.920 (91.960–93.960) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 76.860 (76.370–77.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 86.150 (81.380–89.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 92.240 (90.310–93.170) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 84.740 (82.200–85.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 52.410 (50.190–53.920) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 8.690 (8.210–10.190) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.790 (3.670–6.620) | — | — | 4.590 (4.130–7.540) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.470 (10.310–10.630) | — | — | 10.680 (10.610–10.890) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.540 (7.390–7.700) | 9.850 (9.670–10.020) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 21.320 (21.230–22.770) | 24.330 (23.440–25.600) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 23.910 (23.530–24.070) | 16.390 (15.760–16.750) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 7.380 (7.240–7.510) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.750 (3.540–3.800) | — | — | 3.400 (3.340–3.640) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.730 (5.680–5.940) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.560 (2.480–2.670) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.120 (5.060–5.380) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.730 (3.480–3.840) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 18.740 (18.630–18.910) | 19.380 (19.280–19.740) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 24.360 (21.330–26.540) | 36.490 (34.080–38.990) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 19.330 (19.260–20.060) | 20.630 (20.350–21.100) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.710 (4.640–4.770) | 5.470 (5.180–5.630) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 35.160 (34.880–35.470) | 28.360 (27.830–29.480) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 57.680 (56.220–59.610) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 144.420 (143.140–145.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 124.290 (122.260–125.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 147.640 (142.390–149.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 146.660 (145.660–147.790) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 144.800 (141.840–145.640) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 112.610 (107.840–114.510) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 12.210 (11.470–13.250) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.460 (6.150–7.010) | — | — | 7.050 (6.160–7.290) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 15.060 (14.900–15.180) | — | — | 14.760 (14.560–14.840) | — |
| FrankenPHP worker (warm, embedded) | on | — | 10.760 (10.530–10.960) | 13.030 (12.920–13.630) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 31.370 (31.110–31.650) | 33.690 (33.310–34.340) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 37.560 (37.210–37.950) | 28.980 (28.310–29.610) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.910 (10.370–11.170) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 5.300 (5.130–5.670) | — | — | 5.450 (4.780–5.750) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 7.930 (7.850–8.150) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 5.420 (4.380–6.680) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 7.310 (6.780–7.860) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 5.370 (5.100–5.840) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38.350 (37.560–39.170) | 38.370 (37.400–39.580) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 34.310 (32.500–37.470) | 52.160 (46.120–56.510) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 27.420 (27.280–28.740) | 28.260 (28.070–29.050) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.260 (6.180–6.470) | 7.520 (7.350–7.730) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 49,344 | 52,128 | 53,814 | 54,365 |
| volucer embedded PHP (no hop, lanes) (w=12) | 107,514 | 124,451 | 132,480 | 135,492 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 160,683 | 200,265 | 213,675 | 212,230 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 16,874 | 17,018 | 16,956 | 18,249 |
| ePHPm per_request (one PHP thread per request) (w=16) | 17,362 | 17,708 | 17,640 | 17,591 |
| ePHPm worker (warm, one boot per worker) (w=16) | 85,952 | 103,455 | 103,635 | 102,699 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 96,393 | 113,020 | 120,113 | 121,619 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 161,463 | 223,824 | 273,055 | 292,737 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 10,453 | 10,419 | 10,360 | 10,337 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 52,569 | 51,454 | 51,788 | 51,523 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 80,262 | 89,645 | 97,061 | 98,220 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 152,705 | 190,552 | 202,139 | 205,879 |
| volucer embedded NTS prefork, per_request mode (w=12) | 15,346 | 15,628 | 15,631 | 15,459 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 90,430 | 103,798 | 109,082 | 110,278 |
| volucer embedded NTS prefork, per_request mode (w=16) | 15,953 | 16,207 | 16,192 | 16,091 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 61,771 | 61,157 | 61,033 | 60,358 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 14,509 | 14,430 | 14,430 | 14,294 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 65,540 | 67,614 | 67,082 | 67,082 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 149,767 | 192,964 | 201,678 | 199,361 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 65,102 | 65,896 | 65,163 | 64,745 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 145,186 | 159,024 | 160,421 | 160,891 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 60,846 | 64,749 | 63,492 | 62,611 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 14,545 | 14,657 | 14,553 | 14,406 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 64,093 | 68,011 | 68,656 | 68,163 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.2 | 830.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.1 | 1,467.2 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.1 | 325.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.5 | 432.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.4 | 684.1 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.5 | 1,082.3 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.7 | 240.5 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.3 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.9 | 891.2 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.3 | 430.7 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 81.9 | 392.1 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.3 | 865.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 371.4 | 808.1 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.4 | 2,066.4 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.8 | 118.8 | 118.8 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.2 | 130.2 | 130.2 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,065.4 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.2 | 2,041.3 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.1 | 1,032.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.8 | 1,736.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 459.9 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.2 | 448.1 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.6 | 918.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.4 | 70.0 | 64.4 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.3 | 327.8 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 58.3 | 317.4 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.2 | 65.9 | 60.2 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.1 | 342.9 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.4 | 424.0 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 84.4 | 86.9 | 84.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.0 | 94.5 | 92.0 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.9 | 98.5 | 95.9 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.1 | 109.5 | 107.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.2 | 64: 119.1 | 23.9 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 81.9 | 32: 101.3 | 19.4 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 371.4 | 32: 843.4 | 472.0 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.8 | 8: 130.2 | 11.4 | 4 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.2 | 31.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.1 | 64: 101.8 | 15.7 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.2 | 32: 99.6 | 19.4 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 60.2 | 5.5 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.1 | 16: 55.4 | 4.3 | 4 | 1.1 |
| ePHPm per_request (one PHP thread per request) | on | 16: 84.4 | 24: 92.0 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.9 | 24: 107.1 | 11.2 | 8 | 1.4 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.3 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 158.2 | 1,918.9 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 15 | 93.5 | 439.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.8 | 449.0 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.3 | 1,046.8 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 137.1 | 2,003.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.2 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.4 | 1,046.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 1,998.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.4 | 497.2 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 112.6 | 489.0 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 141.5 | 1,081.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.1 | 831.2 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.3 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 149.2 | 149.2 | 149.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.9 | 159.9 | 159.9 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.8 | 1,072.7 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.8 | 2,051.3 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.3 | 1,073.0 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.4 | 2,048.0 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.6 | 482.5 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.2 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,079.2 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.1 | 87.7 | 82.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.2 | 73.0 | 67.2 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.1 | 348.8 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.3 | 349.9 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.1 | 74.9 | 69.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.8 | 80.5 | 74.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 63.1 | 354.7 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 69.5 | 455.2 | 3.9 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.7 | 106.1 | 103.7 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.4 | 120.8 | 118.4 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.3 | 64: 158.2 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 112.6 | 32: 141.5 | 28.9 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 395.1 | 32: 862.8 | 467.7 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 149.2 | 8: 159.9 | 10.7 | 4 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32: 93.8 | 64: 126.8 | 33.0 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.3 | 64: 127.4 | 31.1 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.2 | 32: 113.6 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.1 | 16: 74.8 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 63.1 | 16: 69.5 | 6.4 | 4 | 1.6 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.7 | 24: 118.4 | 14.7 | 8 | 1.8 |
| ePHPm worker (warm, one boot per worker) | on | 16: 115.7 | 24: 131.4 | 15.7 | 8 | 2.0 |

## Integrity checks

**1 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 8 | on | 64 | 1 | FAIL | 0 |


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

Rows: `results/matrix-0.10.0-rc.7/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.7/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 43,182 (42,985–44,038) | 43,089 (42,595–44,043) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 123,862 (120,023–125,309) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,654 (8,621–8,722) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,617 (11,491–11,657) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,587 (11,510–11,689) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,755 (43,859–45,226) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,679 (53,960–55,289) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 53,439 (52,739–53,752) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 56,266 (56,008–56,703) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 125,733 (123,201–131,195) | — | — | 124,008 (109,871–131,395) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,248 (22,121–22,717) | — | — | 25,399 (25,296–25,749) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,335 (18,126–19,019) | 18,143 (17,990–18,818) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,804 (10,703–10,996) | 10,858 (10,823–11,013) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,238 (53,773–54,340) | 50,024 (49,586–50,294) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 58,338 (55,398–59,467) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 125,146 (123,003–128,282) | — | — | 129,638 (121,052–131,180) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 74,626 (73,458–75,278) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 141,478 (135,022–143,093) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 68,116 (67,580–68,926) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 136,012 (130,025–138,626) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12,943 (12,898–13,031) | 13,126 (12,889–13,320) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,742 (11,879–12,848) | 12,901 (12,786–12,987) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,035 (13,007–13,088) | 13,483 (13,407–13,531) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 64,515 (64,253–65,319) | 63,525 (63,316–65,038) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,645 (42,310–43,964) | 45,160 (44,061–45,947) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 129,951 (128,198–132,332) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,672 (8,474–8,740) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,606 (11,461–11,686) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,531 (11,331–11,592) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,549 (43,637–45,328) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,285 (54,968–56,297) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,617 (54,736–56,980) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 59,697 (56,186–62,193) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 159,979 (156,203–162,247) | — | — | 161,064 (154,629–169,576) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,307 (22,115–22,829) | — | — | 25,035 (24,827–25,132) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,090 (18,000–18,755) | 18,291 (18,196–18,710) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,884 (10,740–11,032) | 10,893 (10,865–10,996) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,426 (54,054–55,071) | 53,424 (52,849–53,711) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 67,013 (65,270–67,348) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 139,146 (132,816–147,903) | — | — | 143,464 (137,699–150,111) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 82,319 (81,056–83,264) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 184,698 (178,218–185,881) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 72,861 (72,287–74,636) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 180,111 (178,549–185,452) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12,964 (12,942–13,136) | 13,267 (13,071–13,344) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,819 (12,777–12,885) | 13,039 (12,996–13,093) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,199 (12,958–13,223) | 13,652 (13,435–13,696) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 72,679 (72,357–73,611) | 73,432 (72,754–75,319) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,229 (41,416–43,332) | 43,901 (43,574–44,845) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 130,546 (127,001–131,510) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,572 (8,532–8,673) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,547 (11,384–11,570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,400 (11,305–11,527) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,159 (43,418–45,091) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,400 (54,957–55,583) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,774 (55,653–56,356) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 64,438 (62,155–64,842) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 178,784 (176,253–185,037) | — | — | 177,086 (171,117–179,101) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,515 (22,402–22,938) | — | — | 25,367 (25,267–25,734) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,420 (18,363–18,876) | 18,445 (18,290–18,710) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,860 (10,749–10,889) | 10,890 (10,780–11,059) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,274 (53,707–54,580) | 53,862 (53,524–54,401) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 70,233 (69,206–70,753) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 138,179 (134,052–148,437) | — | — | 143,166 (139,931–147,918) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 87,306 (86,528–88,473) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 202,764 (192,690–208,562) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 74,225 (73,855–74,779) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 215,148 (211,959–216,280) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,027 (12,937–13,045) | 13,159 (13,047–13,226) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,912 (12,794–12,971) | 13,091 (12,935–13,171) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,168 (12,968–13,262) | 13,656 (13,507–13,709) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,462 (72,951–74,760) | 74,373 (74,170–76,418) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,241 (41,390–42,942) | 43,468 (42,876–44,219) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 128,599 (127,888–130,529) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,504 (8,486–8,573) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,502 (11,365–11,550) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,274 (11,256–11,549) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,072 (43,801–44,890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,913 (54,311–55,612) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,670 (54,965–56,489) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 64,475 (63,667–67,926) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 183,570 (178,629–186,133) | — | — | 173,186 (168,323–175,867) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,695 (22,668–23,112) | — | — | 25,645 (25,484–25,763) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,674 (18,057–19,582) | 18,306 (17,882–18,631) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,879 (10,768–11,015) | 10,908 (10,789–10,943) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 53,505 (53,252–53,766) | 53,962 (53,685–54,422) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 70,284 (67,956–71,688) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 137,608 (128,523–141,888) | — | — | 143,239 (140,350–144,650) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 89,246 (87,829–90,126) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 202,775 (194,759–208,759) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 75,545 (74,909–76,994) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 227,273 (224,754–228,341) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,774 (13,723–13,921) | 14,007 (13,891–14,221) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,819 (12,740–12,948) | 12,936 (12,883–12,948) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,142 (13,084–13,226) | 13,653 (13,446–13,689) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,250 (72,397–73,558) | 73,997 (72,729–75,008) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 45,160 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 130,546 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 8,672 | 1 | 12 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 11,617 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 11,587 | 1 | 64 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 44,755 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,400 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,774 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 64,475 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 183,570 | 12 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 25,645 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 18,674 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 10,908 | 64 | — | on | 384 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 54,426 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 70,284 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 143,464 | 32 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 89,246 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 202,775 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 75,545 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 227,273 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 14,007 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 13,091 | 16 | — | on | 256 |
| ePHPm per_request (one PHP thread per request) | 13,656 | 24 | — | on | 256 |
| ePHPm worker (warm, one boot per worker) | 74,373 | 24 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 42,241 | 43,468 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 183,570 | — | — | 173,186 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 22,695 | — | — | 25,645 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 18,674 | 18,306 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 10,879 | 10,908 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 53,505 | 53,962 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 137,608 | — | — | 143,239 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 13,774 | 14,007 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 12,819 | 12,936 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 13,142 | 13,653 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 73,250 | 73,997 | — | — | w=24 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.300 (1.270–1.310) | 1.330 (1.290–1.340) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.391 (0.379–0.402) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.800 (6.750–6.850) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.910 (4.880–4.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.130 (5.030–5.180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.539 (0.512–0.607) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.798 (0.758–0.950) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.870 (0.836–1.010) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.960 (0.950–0.970) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.351 (0.337–0.357) | — | — | 0.361 (0.328–0.373) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.610 (2.560–2.620) | — | — | 2.180 (2.160–2.190) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.210 (3.090–3.250) | 3.180 (3.080–3.210) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 5.380 (5.290–5.420) | 5.250 (5.180–5.280) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.675 (0.628–0.795) | 0.728 (0.655–0.850) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.843 (0.832–0.860) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.398 (0.385–0.405) | — | — | 0.384 (0.375–0.408) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.683 (0.671–0.706) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.364 (0.361–0.390) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.811 (0.804–0.819) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.358 (0.344–0.371) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.480 (4.460–4.490) | 4.210 (4.140–4.290) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.750 (4.600–5.220) | 4.360 (3.840–4.410) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.320 (4.300–4.350) | 3.950 (3.920–3.960) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.814 (0.803–0.819) | 0.791 (0.772–0.799) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.580 (2.500–2.600) | 2.480 (2.440–2.560) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.551 (0.529–0.564) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.750 (13.610–14.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.140 (10.070–10.290) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.500 (9.430–9.570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.240 (1.220–1.260) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.400 (1.360–1.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.520 (1.470–1.540) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.800 (1.650–1.990) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.545 (0.508–0.550) | — | — | 0.547 (0.532–0.604) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.260 (5.140–5.300) | — | — | 4.510 (4.500–4.550) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.560 (6.320–6.600) | 6.410 (6.260–6.450) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.870 (10.730–11.000) | 10.720 (10.570–10.780) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.410 (1.380–1.430) | 1.620 (1.600–1.720) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.390 (1.380–1.430) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.748 (0.692–0.790) | — | — | 0.721 (0.680–0.753) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.270 (1.240–1.290) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.577 (0.572–0.601) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.490 (1.450–1.550) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.519 (0.496–0.528) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.090 (8.990–9.120) | 8.700 (8.650–8.850) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.560 (9.100–9.600) | 8.250 (7.990–8.400) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.850 (8.810–8.940) | 8.280 (8.240–8.400) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.520 (1.490–1.520) | 1.440 (1.400–1.450) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.880 (5.730–5.990) | 5.280 (5.140–5.290) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.764 (0.731–0.770) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 29.220 (29.020–29.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 21.710 (21.620–21.950) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 21.750 (21.550–21.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.370 (2.290–2.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.510 (2.480–2.550) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.720 (3.600–3.790) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.620 (3.570–3.800) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.090 (0.990–1.170) | — | — | 1.110 (1.020–1.170) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.100 (10.890–11.150) | — | — | 9.630 (9.500–9.690) | — |
| FrankenPHP worker (warm, embedded) | on | — | 13.620 (13.280–13.670) | 13.480 (13.280–13.580) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 23.060 (22.950–23.320) | 22.830 (22.460–23.020) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.860 (2.850–2.990) | 4.510 (4.460–4.560) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.260 (3.200–3.340) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.620 (1.490–1.690) | — | — | 1.540 (1.500–1.590) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.640 (2.610–2.680) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.140 (1.100–1.200) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.150 (3.130–3.190) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.870 (0.845–0.880) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.210 (19.180–19.340) | 18.830 (18.740–18.990) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 19.440 (19.080–20.330) | 17.170 (15.930–18.360) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 18.910 (18.780–19.100) | 18.000 (17.890–18.130) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.280 (3.220–3.310) | 3.160 (3.070–3.160) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 9.060 (8.920–9.240) | 8.480 (8.250–8.600) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.960 (0.930–0.970) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 45.250 (44.800–45.370) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.290 (33.040–33.680) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 33.720 (33.090–33.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 9.070 (8.920–9.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 4.060 (3.990–4.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.730 (5.630–5.780) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.700 (5.580–5.800) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.610 (1.570–1.670) | — | — | 1.750 (1.690–1.820) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 16.850 (16.570–16.870) | — | — | 14.740 (14.650–14.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 20.500 (19.570–21.260) | 20.850 (20.370–21.240) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 35.160 (34.720–35.450) | 34.910 (34.830–35.270) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.310 (3.840–4.490) | 6.080 (5.830–6.250) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.420 (5.360–5.570) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.490 (2.410–2.570) | — | — | 2.370 (2.350–2.430) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.930 (3.820–4.040) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.740 (1.680–1.800) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.750 (4.610–4.900) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.220 (1.150–1.270) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 26.540 (26.350–26.770) | 25.990 (25.750–26.240) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 30.220 (28.550–30.460) | 25.690 (24.530–26.710) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 28.880 (28.800–29.030) | 27.670 (27.580–27.940) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.100 (5.060–5.150) | 4.950 (4.880–5.030) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.200 (3.070–3.260) | 2.800 (2.780–2.870) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.740 (1.700–1.800) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 22.900 (22.680–23.100) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.940 (12.760–13.020) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.490 (9.400–9.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 17.000 (16.860–17.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.700 (6.560–6.950) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 7.040 (7.000–7.220) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.110 (2.950–3.200) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.970 (2.230–3.100) | — | — | 2.460 (1.670–6.730) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.130 (4.050–4.140) | — | — | 5.870 (5.800–5.900) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.570 (4.370–4.700) | 5.270 (5.140–5.400) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.440 (8.260–8.760) | 10.750 (10.190–10.810) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 6.230 (6.080–6.510) | 7.840 (7.800–8.090) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.980 (3.690–4.560) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.380 (1.290–1.760) | — | — | 1.380 (1.310–1.610) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.760 (2.590–2.810) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.140 (1.110–1.180) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.270 (2.120–2.390) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.590 (1.530–1.660) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.450 (7.380–7.600) | 9.390 (9.350–9.730) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.630 (9.150–11.780) | 15.400 (12.970–17.650) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 9.440 (9.210–9.550) | 10.950 (10.870–11.050) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.950 (2.890–2.970) | 3.240 (3.180–3.360) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 11.550 (11.270–11.660) | 6.490 (6.210–6.670) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 11.810 (11.050–12.130) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 50.740 (50.340–51.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 36.800 (36.240–37.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 32.340 (31.270–33.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45.290 (44.360–47.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 30.790 (30.600–31.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 14.540 (14.070–14.940) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 6.300 (5.380–7.650) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.560 (5.050–7.210) | — | — | 4.320 (2.610–10.070) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.210 (7.120–7.250) | — | — | 9.760 (9.640–9.900) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.310 (8.070–8.640) | 9.020 (8.810–9.110) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 14.020 (13.730–14.360) | 18.580 (15.970–19.280) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.060 (12.900–13.650) | 12.560 (12.300–13.210) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 6.370 (6.300–6.410) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.090 (2.070–2.650) | — | — | 2.140 (2.070–2.640) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.240 (4.210–4.250) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.690 (1.600–1.770) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.400 (4.090–4.610) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.110 (3.040–3.290) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12.230 (12.020–12.450) | 13.870 (13.730–14.090) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15.150 (13.980–17.870) | 23.460 (20.330–23.770) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.070 (13.750–17.150) | 15.760 (15.560–16.320) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.190 (4.130–4.360) | 4.810 (4.790–5.030) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 30.810 (29.880–31.360) | 21.870 (21.660–22.200) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 41.610 (41.290–43.140) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 112.890 (111.970–113.360) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 94.720 (94.420–95.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 103.550 (101.150–108.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 107.540 (105.660–111.680) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 100.490 (99.650–102.360) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68.210 (65.720–71.850) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 12.960 (12.120–13.450) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 7.650 (5.540–12.970) | — | — | 7.410 (5.430–15.630) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.440 (13.380–13.580) | — | — | 13.900 (13.840–14.020) | — |
| FrankenPHP worker (warm, embedded) | on | — | 16.070 (15.670–16.360) | 16.890 (16.590–17.220) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 26.460 (26.290–27.230) | 28.920 (28.480–30.690) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 28.840 (28.710–29.330) | 20.060 (18.970–20.260) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.700 (10.130–11.340) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.360 (4.020–4.710) | — | — | 4.140 (3.900–4.280) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 6.350 (6.170–6.510) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.930 (2.900–2.960) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 7.750 (7.590–7.900) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 6.620 (6.280–7.190) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 22.460 (22.370–22.800) | 24.100 (24.010–24.830) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 29.650 (26.450–30.930) | 43.130 (38.980–44.560) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 23.940 (23.820–24.950) | 25.460 (25.120–26.480) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.300 (6.210–6.330) | 7.090 (6.970–7.220) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 49.970 (49.140–50.890) | 40.830 (39.960–41.660) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 73.830 (72.440–74.440) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 176.480 (175.290–177.280) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 152.010 (150.850–154.160) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 180.310 (171.540–186.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 169.530 (167.510–174.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 172.620 (168.420–175.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 143.750 (140.720–145.220) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 16.940 (16.420–18.090) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 10.320 (9.340–13.630) | — | — | 9.390 (9.080–12.420) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 19.490 (19.180–19.770) | — | — | 19.140 (19.070–19.340) | — |
| FrankenPHP worker (warm, embedded) | on | — | 23.870 (22.420–24.030) | 24.870 (24.630–25.700) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38.860 (38.190–39.320) | 41.380 (40.460–42.030) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 45.560 (45.390–45.790) | 34.610 (34.220–38.090) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 15.900 (15.120–16.850) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.860 (6.250–7.980) | — | — | 6.020 (5.820–6.830) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 9.380 (9.020–10.350) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.890 (4.730–6.680) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 10.690 (10.010–11.090) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 10.300 (9.970–11.080) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 48.220 (46.620–48.870) | 49.720 (46.570–50.770) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 42.620 (38.000–45.010) | 63.880 (60.960–77.780) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34.290 (33.990–35.080) | 35.180 (34.950–35.730) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 8.280 (8.210–8.400) | 9.330 (9.220–9.420) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 18,143 | 18,291 | 18,445 | 18,306 |
| volucer embedded PHP (no hop, lanes) (w=12) | 74,626 | 82,319 | 87,306 | 89,246 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 141,478 | 184,698 | 202,764 | 202,775 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 13,126 | 13,267 | 13,159 | 14,007 |
| ePHPm per_request (one PHP thread per request) (w=16) | 13,483 | 13,652 | 13,656 | 13,653 |
| ePHPm worker (warm, one boot per worker) (w=16) | 63,525 | 73,432 | 74,373 | 73,997 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 68,116 | 72,861 | 74,225 | 75,545 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 136,012 | 180,111 | 215,148 | 227,273 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 8,654 | 8,672 | 8,572 | 8,504 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 44,755 | 44,549 | 44,159 | 44,072 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 56,266 | 59,697 | 64,438 | 64,475 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 125,733 | 159,979 | 178,784 | 183,570 |
| volucer embedded NTS prefork, per_request mode (w=12) | 12,742 | 12,819 | 12,912 | 12,819 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 58,338 | 67,013 | 70,233 | 70,284 |
| volucer embedded NTS prefork, per_request mode (w=16) | 12,901 | 13,039 | 13,091 | 12,936 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 43,182 | 42,645 | 42,229 | 42,241 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 11,617 | 11,606 | 11,547 | 11,502 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 54,679 | 55,285 | 55,400 | 54,913 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 124,008 | 161,064 | 177,086 | 173,186 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 54,238 | 54,426 | 54,274 | 53,505 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 129,638 | 143,464 | 143,166 | 143,239 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 43,089 | 45,160 | 43,901 | 43,468 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 11,587 | 11,531 | 11,400 | 11,274 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 53,439 | 55,617 | 55,774 | 55,670 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.2 | 830.3 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.1 | 1,467.2 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.1 | 325.1 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.5 | 432.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.4 | 684.1 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 75.5 | 1,082.3 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.7 | 240.5 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.3 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.9 | 891.2 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.3 | 430.7 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 81.9 | 392.1 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 101.3 | 865.3 | 3.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 371.4 | 808.1 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.4 | 2,066.4 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.8 | 118.8 | 118.8 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 130.2 | 130.2 | 130.2 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.5 | 1,065.4 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.2 | 2,041.3 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.1 | 1,032.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.8 | 1,736.1 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 459.9 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.2 | 448.1 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.6 | 918.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.4 | 70.0 | 64.4 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.0 | 56.8 | 51.0 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.3 | 327.8 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 58.3 | 317.4 | 4.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.2 | 65.9 | 60.2 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.1 | 342.9 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.4 | 424.0 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 84.4 | 86.9 | 84.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.0 | 94.5 | 92.0 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.9 | 98.5 | 95.9 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 107.1 | 109.5 | 107.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.2 | 64: 119.1 | 23.9 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 81.9 | 32: 101.3 | 19.4 | 20 | 1.0 |
| RoadRunner worker (warm, pipe) | on | 12: 371.4 | 32: 843.4 | 472.0 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.8 | 8: 130.2 | 11.4 | 4 | 2.8 |
| nginx + php-fpm (cold, unix) | on | 32: 88.5 | 64: 120.2 | 31.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.1 | 64: 101.8 | 15.7 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.2 | 32: 99.6 | 19.4 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 60.2 | 5.5 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.1 | 16: 55.4 | 4.3 | 4 | 1.1 |
| ePHPm per_request (one PHP thread per request) | on | 16: 84.4 | 24: 92.0 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.9 | 24: 107.1 | 11.2 | 8 | 1.4 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 118.3 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 158.2 | 1,918.9 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 15 | 93.5 | 439.6 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.8 | 449.0 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 106.3 | 1,046.8 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 137.1 | 2,003.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 86.2 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 106.4 | 1,046.7 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.0 | 1,998.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.4 | 497.2 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 112.6 | 489.0 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 141.5 | 1,081.4 | 4.2 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.1 | 831.2 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.3 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 149.2 | 149.2 | 149.2 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.9 | 159.9 | 159.9 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.8 | 1,072.7 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.8 | 2,051.3 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 96.3 | 1,073.0 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.4 | 2,048.0 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.6 | 482.5 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.2 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.6 | 1,079.2 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.1 | 87.7 | 82.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 67.2 | 73.0 | 67.2 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.1 | 348.8 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 79.3 | 349.9 | 6.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 69.1 | 74.9 | 69.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.8 | 80.5 | 74.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 63.1 | 354.7 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 69.5 | 455.2 | 3.9 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.7 | 106.1 | 103.7 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 118.4 | 120.8 | 118.4 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 115.7 | 118.3 | 115.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.4 | 134.0 | 131.4 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 118.3 | 64: 158.2 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 112.6 | 32: 141.5 | 28.9 | 20 | 1.4 |
| RoadRunner worker (warm, pipe) | on | 12: 395.1 | 32: 862.8 | 467.7 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 149.2 | 8: 159.9 | 10.7 | 4 | 2.7 |
| nginx + php-fpm (cold, unix) | on | 32: 93.8 | 64: 126.8 | 33.0 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 96.3 | 64: 127.4 | 31.1 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.2 | 32: 113.6 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 69.1 | 16: 74.8 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 63.1 | 16: 69.5 | 6.4 | 4 | 1.6 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.7 | 24: 118.4 | 14.7 | 8 | 1.8 |
| ePHPm worker (warm, one boot per worker) | on | 16: 115.7 | 24: 131.4 | 15.7 | 8 | 2.0 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


