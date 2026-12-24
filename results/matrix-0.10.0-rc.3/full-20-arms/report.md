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

Rows: `results/matrix-0.10.0-rc.3/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.3/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 99,186 (95,932–100,761) | 97,658 (96,425–98,168) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 181,047 (176,754–184,822) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28,664 (27,987–29,871) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 40,501 (39,827–41,315) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 41,013 (39,369–41,330) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 129,086 (126,557–129,329) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 132,878 (129,737–134,582) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 131,407 (128,235–134,882) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 121,604 (120,347–125,680) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 182,246 (178,680–189,283) | — | — | 184,207 (173,537–190,004) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,236 (42,178–44,097) | — | — | 53,923 (52,905–54,453) | — |
| FrankenPHP worker (warm, embedded) | on | — | 67,056 (65,632–68,129) | 57,833 (57,005–58,667) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 40,233 (39,328–40,573) | 39,138 (37,897–39,258) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 131,999 (129,548–133,914) | 127,077 (124,209–128,535) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 133,684 (132,228–136,585) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 163,898 (163,475–170,663) | — | — | 165,554 (156,395–167,842) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 161,051 (153,525–164,860) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 195,933 (181,014–203,346) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 167,943 (160,972–172,250) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 211,513 (203,191–218,277) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 52,158 (51,139–52,888) | 51,144 (51,008–52,320) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 56,678 (54,018–57,792) | 55,801 (54,715–56,975) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 50,172 (49,912–51,023) | 49,453 (48,686–49,793) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 132,355 (130,657–133,520) | 127,311 (124,074–129,822) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 101,008 (96,273–101,771) | 107,045 (106,422–107,259) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 218,661 (208,233–226,310) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28,334 (28,179–29,352) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 40,062 (39,800–40,856) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 43,661 (43,010–44,374) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 126,721 (125,158–128,564) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 152,056 (150,145–155,130) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 148,256 (145,378–149,954) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 141,528 (139,854–144,669) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 226,377 (206,774–227,669) | — | — | 221,942 (214,966–244,469) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,164 (41,608–44,170) | — | — | 53,975 (53,141–54,440) | — |
| FrankenPHP worker (warm, embedded) | on | — | 69,592 (68,463–70,037) | 62,276 (61,150–62,778) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 39,577 (38,499–39,838) | 41,237 (40,417–41,479) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 139,938 (138,076–142,293) | 131,349 (129,963–133,138) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 144,249 (139,819–145,014) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 170,216 (168,865–183,203) | — | — | 172,547 (161,633–176,582) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 199,089 (190,710–206,272) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,721 (224,188–252,994) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 210,929 (204,649–214,236) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 296,194 (284,353–303,966) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 54,965 (54,050–55,030) | 54,441 (53,429–55,361) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 57,585 (56,469–58,144) | 56,815 (56,037–57,642) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,895 (51,198–52,409) | 53,493 (52,775–53,821) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 152,028 (149,824–152,934) | 147,047 (146,906–151,082) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 97,000 (96,050–97,606) | 100,030 (97,679–101,265) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 214,860 (211,234–224,257) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28,478 (27,921–28,766) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 40,358 (39,473–40,567) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 43,172 (42,195–43,494) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 124,688 (123,774–127,562) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 154,960 (153,291–156,635) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 149,386 (147,738–153,283) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 144,313 (138,254–149,556) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 227,588 (209,042–236,646) | — | — | 233,137 (230,507–239,602) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,765 (42,509–44,843) | — | — | 54,709 (54,153–55,133) | — |
| FrankenPHP worker (warm, embedded) | on | — | 72,344 (70,699–73,085) | 65,472 (42,392–66,492) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,665 (38,310–39,463) | 39,885 (38,733–40,181) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 147,151 (145,331–147,919) | 130,881 (129,559–134,955) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 139,078 (136,892–146,435) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 169,021 (166,738–175,178) | — | — | 174,456 (166,982–177,594) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 205,067 (200,176–212,249) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 243,873 (225,324–262,792) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 214,382 (208,942–222,874) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 357,451 (339,580–366,090) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 57,689 (56,926–58,091) | 57,069 (56,494–57,789) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 57,418 (56,751–58,576) | 56,677 (56,266–57,855) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 52,250 (51,107–52,855) | 53,785 (53,058–54,003) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 150,815 (148,492–151,507) | 151,108 (148,714–151,966) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 95,509 (93,605–97,128) | 98,873 (97,833–100,976) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 213,843 (207,506–222,418) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28,057 (27,691–28,954) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,617 (39,254–40,144) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,888 (41,933–43,110) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 124,646 (122,387–125,566) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 153,739 (151,950–156,201) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 150,476 (147,522–153,535) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 140,963 (138,821–148,435) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 227,742 (212,938–235,299) | — | — | 228,475 (223,589–239,381) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,788 (42,617–44,471) | — | — | 54,412 (54,263–55,024) | — |
| FrankenPHP worker (warm, embedded) | on | — | 72,623 (70,788–73,436) | 66,937 (65,654–67,062) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,537 (37,568–38,890) | 39,512 (38,600–39,779) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 145,595 (143,422–146,613) | 135,510 (130,871–137,406) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 137,547 (131,287–146,988) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 167,030 (163,537–170,367) | — | — | 171,147 (166,414–176,655) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 200,651 (194,378–223,593) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 244,118 (225,823–261,946) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 208,850 (206,202–221,667) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 371,877 (348,561–378,727) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 61,394 (60,836–62,272) | 60,829 (60,461–61,958) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 57,140 (56,542–58,064) | 57,228 (56,195–57,858) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 52,241 (51,583–53,004) | 53,401 (52,632–54,060) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 149,372 (146,752–151,836) | 147,257 (144,035–147,769) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 107,045 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 218,661 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 28,664 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 40,501 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 43,661 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 129,086 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 154,960 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 150,476 | 1 | 64 | on | 384 |
| volucer upstream -> Swoole BASE (warm origin) | 144,313 | 12 | — | on | 256 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 233,137 | 32 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 54,709 | 32 | — | on | 256 |
| FrankenPHP worker (warm, embedded) | 72,623 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 41,237 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 147,151 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 144,249 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 174,456 | 32 | — | on | 256 |
| volucer embedded PHP (no hop, lanes) | 205,067 | 12 | — | on | 256 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 244,118 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 214,382 | 10 | — | on | 256 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 371,877 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 61,394 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 57,585 | 12 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 53,785 | 24 | — | on | 256 |
| ePHPm worker (warm, one boot per worker) | 152,028 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 95,509 | 98,873 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 227,742 | — | — | 228,475 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 43,788 | — | — | 54,412 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 72,623 | 66,937 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 38,537 | 39,512 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 145,595 | 135,510 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 167,030 | — | — | 171,147 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 61,394 | 60,829 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 57,140 | 57,228 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 52,241 | 53,401 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 149,372 | 147,257 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.562 (0.557–0.569) | 0.573 (0.569–0.576) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.288 (0.281–0.299) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.050 (1.960–2.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.370 (1.340–1.390) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1.390 (1.380–1.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.296 (0.291–0.313) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.327 (0.312–0.338) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.330 (0.311–0.372) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.457 (0.439–0.461) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.278 (0.267–0.290) | — | — | 0.275 (0.264–0.294) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.330 (1.300–1.360) | — | — | 0.950 (0.940–0.980) | — |
| FrankenPHP worker (warm, embedded) | on | — | 0.779 (0.763–0.796) | 0.900 (0.890–0.920) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 1.410 (1.400–1.440) | 1.380 (1.380–1.430) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.344 (0.334–0.345) | 0.343 (0.334–0.363) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.424 (0.416–0.429) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.325 (0.312–0.328) | — | — | 0.323 (0.318–0.341) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.343 (0.336–0.359) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.270 (0.262–0.297) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.311 (0.309–0.341) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.245 (0.236–0.255) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 0.920 (0.910–0.940) | 0.900 (0.880–0.910) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.020 (0.990–1.050) | 0.880 (0.797–0.970) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.060 (1.040–1.070) | 1.010 (1.010–1.030) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.393 (0.390–0.399) | 0.406 (0.400–0.416) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.080 (1.070–1.130) | 1.040 (1.030–1.050) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.491 (0.484–0.514) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 4.230 (4.070–4.240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.810 (2.750–2.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.520 (2.470–2.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.410 (0.401–0.429) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.626 (0.611–0.637) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.618 (0.599–0.634) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.803 (0.789–0.805) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.453 (0.444–0.495) | — | — | 0.445 (0.410–0.467) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.680 (2.620–2.780) | — | — | 2.000 (1.980–2.030) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.510 (1.500–1.540) | 1.720 (1.710–1.750) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 2.940 (2.920–3.030) | 2.710 (2.690–2.780) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.693 (0.686–0.699) | 0.725 (0.717–0.760) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.819 (0.798–0.844) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.632 (0.584–0.638) | — | — | 0.624 (0.608–0.669) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.572 (0.535–0.595) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.474 (0.435–0.486) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.537 (0.513–0.552) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.345 (0.337–0.355) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.920 (1.910–1.950) | 1.890 (1.850–1.910) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.140 (1.960–2.200) | 1.730 (1.590–1.800) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 2.150 (2.130–2.180) | 1.960 (1.950–1.990) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.742 (0.732–0.751) | 0.760 (0.743–0.766) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.440 (2.440–2.470) | 2.210 (2.190–2.270) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.737 (0.718–0.787) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8.980 (8.840–9.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.190 (6.140–6.310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.490 (5.450–5.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.690 (0.669–0.699) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.350 (1.300–1.360) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.480 (1.410–1.520) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.740 (1.620–1.750) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.900 (0.880–1.020) | — | — | 0.880 (0.837–0.910) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.630 (5.490–5.820) | — | — | 4.300 (4.280–4.350) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.170 (3.150–3.260) | 3.530 (3.500–3.570) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.430 (6.310–6.500) | 6.080 (6.040–6.270) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.120 (1.100–1.140) | 1.710 (1.680–1.740) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.800 (1.710–1.830) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.340 (1.290–1.370) | — | — | 1.300 (1.260–1.370) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.170 (1.120–1.190) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.970 (0.900–1.080) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.110 (1.080–1.160) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.528 (0.514–0.558) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.140 (4.120–4.200) | 4.130 (4.080–4.170) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.180 (4.020–4.420) | 3.860 (3.780–4.180) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.660 (4.610–4.770) | 4.390 (4.380–4.460) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.570 (1.560–1.600) | 1.570 (1.560–1.590) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.930 (3.870–4.020) | 3.510 (3.460–3.520) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.910 (0.870–0.950) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.930 (13.450–14.130) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.680 (9.550–9.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.770 (8.710–8.960) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.970 (0.960–0.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.700 (1.650–1.740) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.260 (2.070–2.310) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.640 (2.510–2.660) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.400 (1.330–1.490) | — | — | 1.370 (1.330–1.460) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.630 (8.520–8.880) | — | — | 6.710 (6.640–6.720) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.930 (4.890–5.050) | 5.395 (5.380–5.520) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 9.900 (9.780–10.160) | 9.500 (9.460–9.720) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.410 (1.350–1.420) | 2.560 (2.540–2.650) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.790 (2.600–2.830) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.070 (2.040–2.120) | — | — | 2.030 (1.980–2.070) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.830 (1.570–1.950) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.490 (1.360–1.580) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.720 (1.600–1.880) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.642 (0.630–0.676) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.360 (5.300–5.400) | 5.480 (5.340–5.540) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.600 (6.420–7.020) | 5.810 (5.560–6.220) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.180 (7.080–7.280) | 6.900 (6.810–7.000) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.440 (2.410–2.480) | 2.440 (2.430–2.480) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.320 (1.200–1.400) | 1.340 (1.290–1.400) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.870 (0.822–0.960) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 7.490 (7.200–7.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.670 (3.640–3.680) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.920 (2.870–3.130) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 3.230 (3.110–3.570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.890 (1.810–1.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.870 (1.700–1.910) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.010 (0.950–1.090) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.900 (0.870–0.980) | — | — | 0.930 (0.870–1.210) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.410 (2.360–2.440) | — | — | 3.980 (3.950–4.060) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.370 (2.350–2.450) | 3.090 (3.040–3.110) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 3.240 (3.210–3.350) | 5.480 (5.360–5.780) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.850 (1.720–1.860) | 2.120 (1.910–2.200) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.850 (0.837–0.920) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.831 (0.800–0.860) | — | — | 0.819 (0.803–0.890) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.805 (0.766–0.920) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.757 (0.714–0.811) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.870 (0.790–0.940) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.728 (0.689–0.781) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.010 (4.000–4.070) | 4.860 (4.840–5.000) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.220 (1.980–3.110) | 4.330 (4.000–5.140) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.980 (3.930–3.990) | 4.400 (4.360–4.420) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.410 (1.360–1.450) | 1.490 (1.440–1.550) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.530 (3.490–3.670) | 2.600 (2.470–2.700) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.470 (1.410–1.530) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 17.230 (16.660–18.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.630 (12.310–12.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.190 (7.120–7.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 15.600 (15.340–15.850) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.400 (3.230–3.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.830 (3.620–3.970) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.780 (1.610–1.910) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.660 (1.570–1.840) | — | — | 1.680 (1.530–2.000) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.450 (4.380–4.580) | — | — | 5.700 (5.650–5.810) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.090 (4.030–4.160) | 4.880 (4.810–4.940) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.700 (4.680–4.820) | 6.660 (6.620–6.780) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.710 (2.620–2.800) | 2.980 (2.820–3.050) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.360 (1.320–1.530) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.480 (1.440–1.500) | — | — | 1.480 (1.460–1.580) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.320 (1.280–1.390) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.210 (1.080–1.310) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.250 (1.140–1.300) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.260 (1.190–1.700) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.050 (5.040–5.120) | 5.950 (5.890–6.260) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.530 (3.340–3.930) | 5.770 (5.200–6.500) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.280 (5.230–5.340) | 6.610 (6.570–6.660) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.830 (1.790–1.880) | 1.890 (1.800–1.970) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 12.070 (11.990–12.240) | 9.390 (8.770–9.630) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 18.810 (18.480–19.530) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 39.620 (37.920–40.230) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.040 (32.690–33.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 24.520 (24.480–25.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44.510 (43.170–44.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 11.700 (10.300–15.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.620 (5.500–6.060) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.030 (2.900–3.470) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.730 (3.330–4.310) | — | — | 3.790 (3.140–3.850) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.820 (7.640–8.030) | — | — | 7.990 (7.880–8.110) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.160 (7.140–7.380) | 8.120 (8.000–8.410) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.450 (8.250–8.480) | 10.350 (10.290–10.610) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 7.390 (7.270–7.730) | 4.930 (4.800–5.100) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.720 (2.700–2.790) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.190 (3.120–3.200) | — | — | 3.180 (3.020–3.220) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.350 (2.260–2.450) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.130 (1.800–2.330) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.150 (2.010–2.300) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.980 (3.710–4.530) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.640 (7.530–7.830) | 8.280 (8.180–8.410) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.310 (6.410–7.710) | 10.690 (10.030–11.380) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.050 (7.910–8.150) | 9.460 (9.340–9.640) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.780 (3.680–3.900) | 3.890 (3.660–4.170) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 21.130 (20.900–21.460) | 17.570 (17.010–18.220) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 44.180 (43.810–45.190) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 62.030 (60.110–63.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 53.900 (53.060–53.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 43.220 (42.670–43.740) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 72.170 (71.650–73.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 43.360 (42.690–45.170) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 10.340 (8.530–18.680) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.670 (4.350–4.820) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.280 (4.860–5.660) | — | — | 5.510 (5.030–5.790) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.320 (11.050–11.420) | — | — | 10.770 (10.680–10.810) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.770 (9.540–10.170) | 10.600 (10.370–11.020) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.060 (11.970–12.380) | 13.850 (13.530–14.230) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.610 (13.360–13.900) | 6.970 (6.820–7.510) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 4.270 (3.930–5.340) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.950 (4.830–5.040) | — | — | 4.960 (4.650–5.320) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.490 (3.280–3.690) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.120 (3.270–4.950) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.200 (2.900–3.580) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 7.690 (6.040–9.070) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.220 (14.500–15.530) | 15.060 (14.900–15.490) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.340 (9.100–11.120) | 15.150 (12.910–15.680) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.670 (10.590–10.830) | 12.200 (11.980–12.320) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.230 (4.950–5.270) | 6.050 (6.010–6.390) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 57,833 | 62,276 | 65,472 | 66,937 |
| volucer embedded PHP (no hop, lanes) (w=12) | 161,051 | 199,089 | 205,067 | 200,651 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 195,933 | 234,721 | 243,873 | 244,118 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 51,144 | 54,441 | 57,069 | 60,829 |
| ePHPm per_request (one PHP thread per request) (w=16) | 49,453 | 53,493 | 53,785 | 53,401 |
| ePHPm worker (warm, one boot per worker) (w=16) | 127,311 | 147,047 | 151,108 | 147,257 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 167,943 | 210,929 | 214,382 | 208,850 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 211,513 | 296,194 | 357,451 | 371,877 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 181,047 | 218,661 | 214,860 | 213,843 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 28,664 | 28,334 | 28,478 | 28,057 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 129,086 | 126,721 | 124,688 | 124,646 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 121,604 | 141,528 | 144,313 | 140,963 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 182,246 | 226,377 | 227,588 | 227,742 |
| volucer embedded NTS prefork, per_request mode (w=12) | 56,678 | 57,585 | 57,418 | 57,140 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 133,684 | 144,249 | 139,078 | 137,547 |
| volucer embedded NTS prefork, per_request mode (w=16) | 55,801 | 56,815 | 56,677 | 57,228 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 99,186 | 101,008 | 97,000 | 95,509 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 40,501 | 40,062 | 40,358 | 39,617 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 132,878 | 152,056 | 154,960 | 153,739 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 184,207 | 221,942 | 233,137 | 228,475 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 131,999 | 139,938 | 147,151 | 145,595 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 165,554 | 172,547 | 174,456 | 171,147 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 97,658 | 107,045 | 100,030 | 98,873 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 41,013 | 43,661 | 43,172 | 42,888 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 131,407 | 148,256 | 149,386 | 150,476 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.9 | 828.9 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.4 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 69.4 | 324.7 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.9 | 431.5 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 72.6 | 680.3 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.9 | 1,081.1 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.1 | 239.4 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 59.5 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.3 | 891.1 | 0.9 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.5 | 433.9 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 80.9 | 389.1 | 5.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 98.5 | 847.7 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.1 | 808.6 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.5 | 2,068.1 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.9 | 120.9 | 120.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.4 | 131.5 | 131.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.0 | 1,065.5 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 119.9 | 2,037.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.2 | 1,037.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,740.7 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 467.8 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.3 | 447.5 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 98.1 | 906.7 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.6 | 70.3 | 64.6 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 50.7 | 56.5 | 50.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 57.7 | 318.8 | 4.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 57.3 | 311.7 | 4.8 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.8 | 65.5 | 59.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 50.3 | 334.3 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.7 | 423.5 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.5 | 87.9 | 85.5 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 93.1 | 95.6 | 93.1 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.7 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.8 | 111.3 | 108.8 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.9 | 64: 118.4 | 23.5 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 80.9 | 32: 98.5 | 17.6 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.1 | 32: 844.5 | 472.4 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.9 | 8: 131.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.0 | 64: 119.9 | 31.9 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.2 | 64: 101.6 | 15.4 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.3 | 32: 98.1 | 17.8 | 20 | 0.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 59.8 | 5.1 | 4 | 1.3 |
| volucer embedded NTS prefork, per_request mode | on | 12: 50.3 | 16: 55.7 | 5.4 | 4 | 1.4 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.5 | 24: 93.1 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 108.8 | 12.6 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 117.5 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.2 | 1,917.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.3 | 440.2 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.6 | 447.4 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 105.6 | 1,040.5 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.8 | 1,995.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.1 | 445.8 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 104.9 | 1,041.4 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.5 | 1,990.8 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.6 | 498.4 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.3 | 487.5 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 137.2 | 1,051.3 | 4.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.3 | 829.9 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.8 | 2,091.3 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 151.1 | 151.2 | 151.1 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.0 | 159.0 | 159.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 92.9 | 1,071.7 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 125.6 | 2,045.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,072.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.2 | 2,054.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.5 | 483.3 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 83.8 | 476.8 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.2 | 1,076.0 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.3 | 88.0 | 82.3 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 66.8 | 72.8 | 66.8 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 70.0 | 333.6 | 5.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 70.6 | 335.0 | 5.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 68.6 | 74.5 | 68.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.3 | 80.1 | 74.3 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 62.6 | 352.1 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 68.8 | 451.4 | 3.8 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.3 | 105.8 | 103.3 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 119.7 | 122.2 | 119.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.1 | 118.7 | 116.1 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 133.7 | 136.3 | 133.7 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 117.5 | 64: 157.2 | 39.7 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.3 | 32: 137.2 | 25.9 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 395.3 | 32: 867.8 | 472.5 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 151.1 | 8: 159.0 | 7.9 | 4 | 2.0 |
| nginx + php-fpm (cold, unix) | on | 32: 92.9 | 64: 125.6 | 32.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 127.2 | 31.5 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 83.8 | 32: 113.2 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 68.6 | 16: 74.3 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 62.6 | 16: 68.8 | 6.2 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.3 | 24: 119.7 | 16.4 | 8 | 2.1 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.1 | 24: 133.7 | 17.6 | 8 | 2.2 |

## Integrity checks

**1 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 8 | on | 384 | 4 | FAIL | 0 |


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

Rows: `results/matrix-0.10.0-rc.3/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.3/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 77,951 (76,491–80,323) | 79,282 (78,359–79,387) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 152,343 (143,445–158,425) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,960 (19,224–20,531) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 28,100 (27,794–28,310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 28,981 (28,153–29,224) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 91,434 (89,344–91,593) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 100,361 (98,318–100,691) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 100,513 (97,019–101,478) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 99,428 (97,771–103,750) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 157,080 (147,494–161,846) | — | — | 160,188 (149,829–162,227) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,785 (33,853–35,026) | — | — | 41,744 (41,216–42,154) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,122 (25,818–26,922) | 22,947 (17,450–23,368) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,513 (25,153–25,874) | 25,494 (24,759–25,953) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 94,360 (92,638–95,654) | 90,196 (88,617–90,833) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 111,023 (107,854–113,059) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 137,685 (135,410–145,744) | — | — | 145,461 (136,914–149,634) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 130,292 (129,985–132,633) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 167,794 (154,231–169,818) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 140,455 (135,890–142,483) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 167,469 (165,129–174,776) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 33,664 (33,312–34,057) | 33,550 (33,200–34,169) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 34,963 (33,373–36,233) | 35,560 (34,993–36,443) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 35,013 (34,729–35,064) | 34,182 (33,881–34,842) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 111,609 (109,866–112,355) | 107,140 (105,436–110,155) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 78,524 (77,711–80,200) | 84,445 (83,532–85,237) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 184,314 (179,804–190,856) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,893 (19,659–20,395) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 28,174 (27,744–28,271) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 30,359 (29,771–30,534) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 89,400 (88,424–90,840) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 112,814 (111,102–114,207) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 109,780 (108,322–110,866) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 121,286 (120,195–122,455) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 193,613 (189,092–199,189) | — | — | 193,797 (186,333–201,996) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,732 (33,953–35,414) | — | — | 41,276 (40,593–41,664) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,392 (25,897–26,918) | 23,207 (22,378–23,500) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,680 (24,957–25,790) | 26,249 (25,763–26,497) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 102,883 (101,195–103,590) | 93,515 (93,052–94,268) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 117,697 (112,763–122,430) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 144,349 (139,888–152,480) | — | — | 150,877 (145,331–158,201) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 167,148 (162,083–169,480) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 198,555 (190,127–206,414) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 160,594 (157,170–166,390) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 233,268 (228,790–234,104) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 35,244 (34,959–35,902) | 34,756 (34,490–35,502) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 36,300 (35,646–36,994) | 35,749 (35,641–36,456) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 35,152 (34,802–35,484) | 35,849 (35,537–36,114) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 129,338 (127,466–129,643) | 126,898 (125,895–127,897) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 76,712 (76,280–77,613) | 78,931 (78,425–82,232) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 178,593 (173,955–184,368) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,771 (19,455–20,436) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,843 (27,670–28,175) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,986 (29,641–30,295) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 88,080 (87,020–88,900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 112,028 (110,055–113,852) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 111,154 (107,131–112,366) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 125,314 (124,687–127,330) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 197,726 (184,417–211,496) | — | — | 205,262 (190,562–209,124) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 35,004 (34,002–35,619) | — | — | 41,675 (40,584–42,045) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,541 (26,004–26,805) | 23,315 (22,297–23,690) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,263 (24,689–25,411) | 25,521 (25,419–25,614) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 102,572 (101,612–103,907) | 94,641 (90,075–95,593) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 114,613 (112,161–130,263) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 146,486 (138,829–153,141) | — | — | 151,748 (140,061–155,068) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 181,301 (177,014–183,256) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 203,642 (194,961–220,813) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 163,872 (158,253–167,549) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 279,235 (275,083–286,583) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 36,081 (35,464–36,160) | 35,577 (35,233–36,514) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 36,485 (35,785–37,044) | 35,896 (35,575–36,747) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,955 (34,581–35,468) | 35,561 (35,342–36,152) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 128,402 (126,777–129,750) | 126,678 (126,317–128,520) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 76,115 (75,850–77,147) | 79,332 (78,072–81,260) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 179,341 (176,881–191,962) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,519 (19,362–20,127) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,646 (27,179–28,065) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,641 (29,024–29,857) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 88,719 (86,399–89,264) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 111,028 (108,386–112,863) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110,515 (108,129–111,565) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 126,735 (126,528–127,907) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 201,031 (181,683–215,563) | — | — | 205,319 (191,160–216,073) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 35,130 (34,438–35,856) | — | — | 42,085 (41,394–42,411) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,553 (25,949–26,909) | 22,966 (21,129–23,623) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,057 (24,571–25,194) | 25,558 (25,290–25,832) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 101,888 (99,482–102,785) | 99,221 (97,634–99,522) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 116,814 (106,691–122,377) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 144,988 (143,518–153,160) | — | — | 152,704 (136,955–159,867) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 181,285 (178,498–182,514) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 206,007 (196,518–220,813) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 162,936 (156,089–166,166) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 293,523 (286,897–298,792) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 39,489 (38,701–39,637) | 38,798 (38,502–39,205) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 36,418 (35,820–37,206) | 35,784 (35,467–36,687) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,698 (34,399–35,107) | 35,447 (34,787–36,048) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 127,973 (127,535–128,145) | 124,524 (123,850–126,081) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 84,445 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 184,314 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 19,960 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 28,174 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 30,359 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 91,434 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 112,814 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 111,154 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 126,735 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 205,319 | 32 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 42,085 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 26,553 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 26,249 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 102,883 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 117,697 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 152,704 | 32 | — | on | 384 |
| volucer embedded PHP (no hop, lanes) | 181,301 | 12 | — | on | 256 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 206,007 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 163,872 | 10 | — | on | 256 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 293,523 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 39,489 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 36,485 | 12 | — | on | 256 |
| ePHPm per_request (one PHP thread per request) | 35,849 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 129,338 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 76,115 | 79,332 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 201,031 | — | — | 205,319 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 35,130 | — | — | 42,085 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 26,553 | 22,966 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 25,057 | 25,558 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 101,888 | 99,221 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 144,988 | — | — | 152,704 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 39,489 | 38,798 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 36,418 | 35,784 | — | — | — | w=12 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 34,698 | 35,447 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 127,973 | 124,524 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.716 (0.702–0.730) | 0.709 (0.704–0.715) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.335 (0.320–0.365) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.950 (2.860–3.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.960 (1.960–1.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1.980 (1.970–2.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.358 (0.345–0.377) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.414 (0.402–0.433) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.399 (0.389–0.435) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.546 (0.531–0.569) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.324 (0.313–0.346) | — | — | 0.313 (0.310–0.337) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.650 (1.640–1.700) | — | — | 1.250 (1.240–1.270) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.210 (2.150–2.250) | 2.450 (2.420–2.530) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 2.260 (2.210–2.290) | 2.170 (2.160–2.240) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.425 (0.423–0.439) | 0.421 (0.420–0.436) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.511 (0.489–0.516) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.387 (0.363–0.393) | — | — | 0.367 (0.351–0.389) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.426 (0.409–0.433) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.313 (0.310–0.339) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.392 (0.377–0.394) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.311 (0.296–0.316) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.570 (1.560–1.580) | 1.490 (1.460–1.510) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.540 (1.520–1.590) | 1.400 (1.390–1.480) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.540 (1.540–1.550) | 1.450 (1.410–1.460) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.466 (0.463–0.472) | 0.482 (0.471–0.489) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.380 (1.350–1.390) | 1.320 (1.310–1.340) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.575 (0.545–0.589) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.020 (5.880–6.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.050 (4.040–4.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.530 (3.500–3.600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.573 (0.541–0.579) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.777 (0.740–0.791) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.779 (0.748–0.799) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.900 (0.890–0.920) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.518 (0.492–0.537) | — | — | 0.517 (0.495–0.538) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.320 (3.250–3.400) | — | — | 2.630 (2.610–2.680) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.440 (4.350–4.520) | 4.990 (4.920–5.180) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.570 (4.550–4.710) | 4.280 (4.250–4.390) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.870 (0.870–0.910) | 1.030 (0.940–1.030) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.000 (0.950–1.040) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.743 (0.702–0.768) | — | — | 0.711 (0.673–0.736) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.670 (0.645–0.681) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.541 (0.521–0.587) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.697 (0.674–0.728) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.440 (0.437–0.450) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.190 (3.150–3.210) | 3.150 (3.070–3.170) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.220 (3.020–3.560) | 2.860 (2.630–2.960) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.220 (3.190–3.250) | 2.980 (2.960–3.010) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.870 (0.860–0.880) | 0.870 (0.870–0.880) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.140 (3.100–3.160) | 2.840 (2.730–2.840) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.910 (0.839–0.940) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 12.880 (12.430–13.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.970 (8.870–9.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.040 (7.980–8.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.970 (0.970–1.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.480 (1.410–1.570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.010 (1.970–2.080) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.890 (1.840–1.910) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.050 (1.010–1.120) | — | — | 1.010 (1.010–1.070) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.050 (6.920–7.240) | — | — | 5.660 (5.620–5.820) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.390 (9.300–9.570) | 10.650 (10.430–11.120) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 9.890 (9.830–10.090) | 9.510 (9.480–9.590) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.560 (1.540–1.600) | 2.400 (2.360–2.510) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.170 (1.900–2.170) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.550 (1.480–1.660) | — | — | 1.500 (1.450–1.640) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.280 (1.270–1.330) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.160 (1.060–1.220) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.500 (1.430–1.580) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.700 (0.690–0.725) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.760 (6.750–6.880) | 6.790 (6.610–6.870) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.790 (6.440–6.990) | 6.110 (5.820–6.330) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.030 (6.930–7.110) | 6.720 (6.620–6.770) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.860 (1.840–1.870) | 1.860 (1.840–1.870) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.960 (4.880–4.990) | 4.390 (4.310–4.550) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.040 (0.940–1.110) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19.890 (19.260–20.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 13.850 (13.660–14.110) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 12.770 (12.660–13.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.410 (1.400–1.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.050 (1.990–2.110) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.030 (2.920–3.160) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.880 (2.790–2.910) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.600 (1.480–1.740) | — | — | 1.510 (1.460–1.670) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.810 (10.570–10.990) | — | — | 8.710 (8.620–8.870) | — |
| FrankenPHP worker (warm, embedded) | on | — | 14.320 (14.140–14.670) | 16.510 (16.030–17.040) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 15.220 (15.170–15.560) | 14.730 (14.560–14.850) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.970 (1.890–2.150) | 3.490 (3.470–3.540) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.240 (3.160–3.470) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.390 (2.230–2.440) | — | — | 2.250 (2.170–2.570) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.020 (1.960–2.050) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.700 (1.610–1.830) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.310 (2.160–2.450) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.880 (0.870–0.910) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 8.950 (8.780–9.130) | 9.080 (8.940–9.140) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.310 (10.100–10.940) | 9.280 (9.030–9.990) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.910 (10.750–11.010) | 10.500 (10.320–10.690) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.880 (2.860–2.880) | 2.890 (2.880–2.900) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.740 (1.600–1.760) | 1.690 (1.680–1.700) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.040 (1.020–1.150) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10.220 (9.840–10.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 5.460 (5.390–5.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.060 (4.040–4.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 6.470 (5.810–6.630) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.750 (2.710–2.790) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.790 (2.750–2.810) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.390 (1.310–1.530) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.120 (1.040–1.250) | — | — | 1.100 (1.050–1.340) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.920 (2.900–2.970) | — | — | 4.620 (4.510–4.640) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.650 (3.550–3.700) | 4.670 (4.610–4.820) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.300 (4.270–4.370) | 6.610 (6.560–6.880) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.800 (2.750–2.820) | 3.400 (3.350–3.450) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.120 (1.050–1.270) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.030 (0.980–1.040) | — | — | 0.940 (0.930–1.000) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.030 (0.940–1.080) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.880 (0.838–1.010) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.010 (0.960–1.070) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.980 (0.890–0.980) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.630 (4.620–4.640) | 5.810 (5.660–5.900) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.810 (3.180–4.280) | 5.180 (4.890–6.140) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.400 (5.380–5.450) | 6.640 (6.580–6.750) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.630 (1.560–1.670) | 1.720 (1.640–1.830) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.760 (4.650–4.970) | 3.370 (3.230–3.520) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.800 (1.750–1.900) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 22.980 (22.330–23.110) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.620 (17.350–17.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11.900 (11.660–12.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 23.670 (23.080–24.050) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 7.030 (6.430–7.260) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.810 (5.710–5.910) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.090 (2.970–3.440) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.170 (1.820–2.570) | — | — | 2.040 (1.830–2.750) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.240 (5.130–5.330) | — | — | 7.090 (7.060–7.290) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.280 (6.180–6.500) | 7.650 (7.610–7.930) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.730 (6.650–6.810) | 9.240 (9.040–9.420) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.790 (4.700–4.940) | 4.960 (4.920–5.370) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.840 (1.740–2.000) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.850 (1.750–1.890) | — | — | 1.760 (1.700–1.850) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.000 (1.780–2.300) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.440 (1.340–1.490) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.570 (1.510–1.730) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.580 (1.500–1.940) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.390 (6.310–6.400) | 7.390 (7.320–7.460) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 5.690 (5.480–6.170) | 9.860 (8.650–10.360) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.050 (6.970–7.120) | 8.850 (8.780–8.910) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.210 (2.140–2.220) | 2.270 (2.230–2.350) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 15.230 (15.130–15.460) | 11.160 (10.470–11.710) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 23.370 (22.420–23.690) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 51.430 (49.530–51.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 46.090 (45.490–46.500) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 37.860 (37.540–38.310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 62.530 (62.060–63.350) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 40.410 (36.860–42.320) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 9.070 (8.780–9.420) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.100 (4.870–5.510) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.970 (3.900–4.920) | — | — | 4.070 (3.690–4.350) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 9.400 (9.190–9.740) | — | — | 9.830 (9.610–10.000) | — |
| FrankenPHP worker (warm, embedded) | on | — | 11.760 (11.690–11.940) | 13.880 (13.760–14.410) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.310 (12.170–12.830) | 15.440 (15.220–15.660) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 12.090 (11.990–12.470) | 7.730 (7.530–8.280) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.880 (3.240–4.490) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.740 (3.680–4.020) | — | — | 3.680 (3.520–4.070) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.090 (3.810–4.480) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.500 (2.340–2.670) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.840 (2.610–3.100) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 4.550 (4.280–6.420) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.110 (10.050–10.200) | 10.930 (10.840–11.070) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.650 (9.820–11.880) | 17.480 (15.710–18.970) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.870 (10.770–10.930) | 12.540 (12.460–12.620) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.200 (3.980–4.520) | 4.600 (4.460–4.740) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 26.040 (25.730–26.420) | 21.420 (21.100–22.290) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 51.500 (48.070–53.350) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 79.220 (76.340–79.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 75.380 (74.180–76.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 65.510 (64.720–67.310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 101.760 (98.770–103.490) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 81.910 (81.400–85.690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 18.290 (16.380–20.970) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 6.890 (6.480–7.550) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.590 (6.160–6.760) | — | — | 6.370 (5.370–6.600) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.490 (13.140–13.650) | — | — | 13.070 (12.940–13.170) | — |
| FrankenPHP worker (warm, embedded) | on | — | 17.330 (17.110–17.810) | 20.280 (19.960–20.780) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.080 (17.640–18.180) | 20.540 (20.150–20.850) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 20.800 (20.700–21.620) | 11.410 (10.720–12.400) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.530 (5.320–6.710) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.110 (5.730–6.450) | — | — | 5.520 (5.310–6.450) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.390 (5.130–5.560) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 5.790 (4.790–6.490) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.950 (3.650–4.080) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 8.590 (7.780–10.320) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.630 (19.410–22.690) | 20.500 (19.500–22.220) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15.460 (14.640–16.490) | 23.590 (21.580–28.780) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.820 (14.700–15.000) | 16.450 (16.170–16.670) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.550 (5.410–5.720) | 7.010 (6.370–7.180) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 22,947 | 23,207 | 23,315 | 22,966 |
| volucer embedded PHP (no hop, lanes) (w=12) | 130,292 | 167,148 | 181,301 | 181,285 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 167,794 | 198,555 | 203,642 | 206,007 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 33,550 | 34,756 | 35,577 | 38,798 |
| ePHPm per_request (one PHP thread per request) (w=16) | 34,182 | 35,849 | 35,561 | 35,447 |
| ePHPm worker (warm, one boot per worker) (w=16) | 107,140 | 126,898 | 126,678 | 124,524 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 140,455 | 160,594 | 163,872 | 162,936 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 167,469 | 233,268 | 279,235 | 293,523 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 152,343 | 184,314 | 178,593 | 179,341 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 19,960 | 19,893 | 19,771 | 19,519 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 91,434 | 89,400 | 88,080 | 88,719 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 99,428 | 121,286 | 125,314 | 126,735 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 157,080 | 193,613 | 197,726 | 201,031 |
| volucer embedded NTS prefork, per_request mode (w=12) | 34,963 | 36,300 | 36,485 | 36,418 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 111,023 | 117,697 | 114,613 | 116,814 |
| volucer embedded NTS prefork, per_request mode (w=16) | 35,560 | 35,749 | 35,896 | 35,784 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 77,951 | 78,524 | 76,712 | 76,115 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 28,100 | 28,174 | 27,843 | 27,646 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 100,361 | 112,814 | 112,028 | 111,028 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 160,188 | 193,797 | 205,262 | 205,319 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 94,360 | 102,883 | 102,572 | 101,888 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 145,461 | 150,877 | 151,748 | 152,704 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 79,282 | 84,445 | 78,931 | 79,332 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 28,981 | 30,359 | 29,986 | 29,641 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 100,513 | 109,780 | 111,154 | 110,515 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.9 | 828.9 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.4 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 69.4 | 324.7 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.9 | 431.5 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 72.6 | 680.3 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.9 | 1,081.1 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.1 | 239.4 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 59.5 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.3 | 891.1 | 0.9 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.5 | 433.9 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 80.9 | 389.1 | 5.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 98.5 | 847.7 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.1 | 808.6 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.5 | 2,068.1 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.9 | 120.9 | 120.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.4 | 131.5 | 131.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.0 | 1,065.5 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 119.9 | 2,037.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.2 | 1,037.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,740.7 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 467.8 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.3 | 447.5 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 98.1 | 906.7 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.6 | 70.3 | 64.6 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 50.7 | 56.5 | 50.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 57.7 | 318.8 | 4.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 57.3 | 311.7 | 4.8 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.8 | 65.5 | 59.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 50.3 | 334.3 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.7 | 423.5 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.5 | 87.9 | 85.5 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 93.1 | 95.6 | 93.1 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.7 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.8 | 111.3 | 108.8 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.9 | 64: 118.4 | 23.5 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 80.9 | 32: 98.5 | 17.6 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.1 | 32: 844.5 | 472.4 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.9 | 8: 131.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.0 | 64: 119.9 | 31.9 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.2 | 64: 101.6 | 15.4 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.3 | 32: 98.1 | 17.8 | 20 | 0.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 59.8 | 5.1 | 4 | 1.3 |
| volucer embedded NTS prefork, per_request mode | on | 12: 50.3 | 16: 55.7 | 5.4 | 4 | 1.4 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.5 | 24: 93.1 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 108.8 | 12.6 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 117.5 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.2 | 1,917.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.3 | 440.2 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.6 | 447.4 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 105.6 | 1,040.5 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.8 | 1,995.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.1 | 445.8 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 104.9 | 1,041.4 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.5 | 1,990.8 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.6 | 498.4 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.3 | 487.5 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 137.2 | 1,051.3 | 4.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.3 | 829.9 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.8 | 2,091.3 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 151.1 | 151.2 | 151.1 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.0 | 159.0 | 159.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 92.9 | 1,071.7 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 125.6 | 2,045.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,072.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.2 | 2,054.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.5 | 483.3 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 83.8 | 476.8 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.2 | 1,076.0 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.3 | 88.0 | 82.3 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 66.8 | 72.8 | 66.8 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 70.0 | 333.6 | 5.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 70.6 | 335.0 | 5.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 68.6 | 74.5 | 68.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.3 | 80.1 | 74.3 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 62.6 | 352.1 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 68.8 | 451.4 | 3.8 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.3 | 105.8 | 103.3 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 119.7 | 122.2 | 119.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.1 | 118.7 | 116.1 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 133.7 | 136.3 | 133.7 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 117.5 | 64: 157.2 | 39.7 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.3 | 32: 137.2 | 25.9 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 395.3 | 32: 867.8 | 472.5 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 151.1 | 8: 159.0 | 7.9 | 4 | 2.0 |
| nginx + php-fpm (cold, unix) | on | 32: 92.9 | 64: 125.6 | 32.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 127.2 | 31.5 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 83.8 | 32: 113.2 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 68.6 | 16: 74.3 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 62.6 | 16: 68.8 | 6.2 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.3 | 24: 119.7 | 16.4 | 8 | 2.1 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.1 | 24: 133.7 | 17.6 | 8 | 2.2 |

## Integrity checks

**1 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 8 | on | 64 | 4 | 17450.42 | 1 |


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

Rows: `results/matrix-0.10.0-rc.3/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.3/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 62,584 (62,312–63,770) | 62,178 (61,562–65,286) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 154,643 (146,988–159,343) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,636 (10,534–10,783) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,532 (14,505–14,684) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,767 (14,488–14,875) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,908 (52,544–53,853) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 65,941 (64,418–67,207) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 64,978 (63,611–65,447) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 74,798 (70,808–81,618) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 155,588 (151,818–162,879) | — | — | 153,716 (152,518–164,121) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,043 (30,108–31,703) | — | — | 35,704 (35,459–36,258) | — |
| FrankenPHP worker (warm, embedded) | on | — | 46,594 (46,294–47,598) | 49,941 (49,673–50,920) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,732 (13,532–13,878) | 13,943 (13,479–14,020) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,307 (65,138–66,498) | 60,704 (59,832–61,159) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 91,713 (88,323–93,676) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 142,315 (138,567–152,565) | — | — | 149,663 (138,419–150,861) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 109,602 (107,347–111,039) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 167,118 (158,785–167,613) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 98,201 (94,991–101,305) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 163,424 (155,212–167,354) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,235 (16,159–16,514) | 16,972 (16,878–16,994) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,606 (15,454–15,889) | 16,231 (16,106–16,598) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,886 (16,667–17,075) | 17,452 (17,285–17,645) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 89,150 (88,651–89,483) | 88,240 (85,164–89,967) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 62,168 (61,124–63,191) | 65,644 (64,618–67,781) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 176,910 (172,163–178,288) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,534 (10,380–10,725) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,635 (14,369–14,831) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,871 (14,706–14,958) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,570 (52,043–53,255) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,571 (66,922–68,887) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,732 (67,288–70,543) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 90,530 (88,161–93,053) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 198,413 (183,376–200,180) | — | — | 193,119 (187,877–210,519) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,062 (30,227–31,530) | — | — | 35,734 (35,499–36,405) | — |
| FrankenPHP worker (warm, embedded) | on | — | 47,664 (46,724–48,151) | 52,920 (24,822–53,601) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,723 (13,468–13,834) | 13,900 (13,427–13,957) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 66,193 (65,761–67,173) | 65,246 (63,265–65,697) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 103,392 (101,901–107,184) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 148,584 (147,590–166,509) | — | — | 159,516 (146,027–167,097) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 125,684 (124,452–126,165) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 210,381 (196,974–219,227) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 103,199 (99,916–104,925) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 212,302 (207,214–219,681) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,317 (16,197–16,702) | 17,110 (17,012–17,226) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,807 (15,678–15,883) | 16,331 (16,266–16,481) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 17,037 (16,954–17,266) | 17,963 (17,732–18,198) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,451 (100,295–104,210) | 104,081 (101,815–105,635) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,591 (59,654–62,653) | 64,403 (62,870–65,800) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 174,683 (169,918–179,048) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,401 (10,346–10,618) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,545 (14,389–14,711) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,819 (14,694–14,931) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,263 (51,495–52,933) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,623 (66,783–68,285) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 69,145 (67,911–69,790) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 97,660 (95,687–98,693) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 207,518 (199,684–220,771) | — | — | 201,689 (193,671–208,529) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,124 (30,163–31,692) | — | — | 35,975 (35,533–36,594) | — |
| FrankenPHP worker (warm, embedded) | on | — | 47,623 (46,480–49,468) | 55,156 (53,790–55,549) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,667 (13,509–13,847) | 13,812 (13,456–13,968) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,488 (64,862–66,021) | 66,448 (64,539–66,863) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 108,933 (107,147–112,016) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 152,511 (149,081–167,919) | — | — | 161,309 (147,541–166,414) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 132,646 (131,133–133,056) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 225,169 (203,823–226,542) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 103,323 (100,714–103,879) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 233,848 (233,002–240,849) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,322 (16,239–16,686) | 17,142 (16,883–17,188) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,730 (15,439–15,797) | 16,320 (16,106–16,452) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,973 (16,773–17,144) | 18,011 (17,758–18,042) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 104,932 (103,219–105,540) | 103,773 (103,011–104,443) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,193 (60,198–62,387) | 62,981 (61,190–64,569) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 173,509 (173,042–178,127) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,368 (10,345–10,710) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,361 (14,275–14,598) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,656 (14,472–14,775) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,150 (50,991–53,479) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,324 (66,532–68,271) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,572 (67,209–69,610) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 98,377 (96,047–99,976) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 206,992 (203,888–215,504) | — | — | 198,074 (192,057–202,679) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,011 (30,555–31,218) | — | — | 36,119 (35,630–36,642) | — |
| FrankenPHP worker (warm, embedded) | on | — | 47,302 (45,391–49,174) | 55,685 (54,474–56,370) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,674 (13,481–13,766) | 13,838 (13,407–13,860) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 64,589 (64,426–65,993) | 65,997 (64,902–66,530) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 110,546 (109,220–111,851) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 164,854 (155,177–173,691) | — | — | 160,103 (147,197–170,135) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 135,774 (134,817–136,801) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 216,779 (203,621–227,533) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 101,570 (99,229–104,057) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 237,663 (236,578–242,797) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 17,391 (17,153–17,679) | 18,511 (18,098–18,589) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,574 (15,534–15,903) | 16,235 (16,110–16,421) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 17,004 (16,825–17,043) | 17,792 (17,672–17,968) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,787 (103,290–104,572) | 103,479 (101,873–105,040) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 65,644 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 176,910 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 10,636 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 14,635 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 14,871 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 52,908 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 67,623 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 69,145 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 98,377 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 207,518 | 12 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 36,119 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 55,685 | 8 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 13,943 | 64 | — | on | 64 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 66,448 | 64 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 110,546 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 164,854 | 12 | — | on | 384 |
| volucer embedded PHP (no hop, lanes) | 135,774 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 225,169 | 8 | — | on | 256 |
| volucer embedded NTS prefork (no hop, forked workers) | 103,323 | 10 | — | on | 256 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 237,663 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 18,511 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 16,331 | 16 | — | on | 128 |
| ePHPm per_request (one PHP thread per request) | 18,011 | 24 | — | on | 256 |
| ePHPm worker (warm, one boot per worker) | 104,932 | 16 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 61,193 | 62,981 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 206,992 | — | — | 198,074 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 31,011 | — | — | 36,119 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 47,302 | 55,685 | — | — | — | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 13,674 | 13,838 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 64,589 | 65,997 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 164,854 | — | — | 160,103 | — | w=12 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 17,391 | 18,511 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 15,574 | 16,235 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 17,004 | 17,792 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 103,787 | 103,479 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.900 (0.880–0.900) | 0.910 (0.870–0.920) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.321 (0.308–0.349) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 5.560 (5.480–5.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.880 (3.820–3.910) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.980 (3.960–4.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.450 (0.422–0.468) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.679 (0.634–0.707) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.688 (0.643–0.712) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.664 (0.618–0.720) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.306 (0.291–0.324) | — | — | 0.317 (0.289–0.324) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.870 (1.830–1.920) | — | — | 1.530 (1.500–1.550) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.210 (1.180–1.240) | 1.040 (1.030–1.050) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.200 (4.150–4.290) | 4.060 (4.020–4.220) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.502 (0.474–0.548) | 0.548 (0.527–0.602) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.546 (0.531–0.573) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.369 (0.337–0.375) | — | — | 0.344 (0.336–0.376) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.467 (0.467–0.482) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.313 (0.311–0.331) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.550 (0.539–0.587) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.321 (0.311–0.337) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.520 (3.460–3.540) | 3.210 (3.200–3.220) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.580 (3.110–3.790) | 3.180 (2.970–3.320) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.320 (3.280–3.350) | 3.020 (2.990–3.050) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.578 (0.577–0.580) | 0.570 (0.559–0.595) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.730 (1.700–1.750) | 1.700 (1.630–1.720) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.544 (0.513–0.578) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 11.270 (11.100–11.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.010 (7.880–8.170) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.230 (7.150–7.320) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.010 (1.000–1.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.140 (1.120–1.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.230 (1.150–1.260) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.130 (1.120–1.160) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.496 (0.475–0.545) | — | — | 0.505 (0.451–0.523) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.760 (3.710–3.870) | — | — | 3.140 (3.090–3.170) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.400 (2.370–2.460) | 2.010 (1.970–2.060) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.590 (8.530–8.770) | 8.360 (8.340–8.700) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.130 (1.100–1.150) | 1.400 (1.310–1.470) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.870 (0.850–0.890) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.716 (0.633–0.719) | — | — | 0.659 (0.627–0.727) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.795 (0.774–0.798) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.508 (0.487–0.563) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.130 (1.060–1.210) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.482 (0.471–0.494) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.170 (7.030–7.240) | 6.700 (6.650–6.750) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.630 (6.680–7.770) | 6.820 (6.540–6.890) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 6.820 (6.740–6.840) | 6.250 (6.160–6.320) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.070 (1.060–1.100) | 1.040 (1.020–1.060) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.990 (3.930–4.140) | 3.530 (3.480–3.610) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.733 (0.702–0.789) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 24.210 (23.610–24.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.170 (17.020–17.410) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 16.630 (16.540–16.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.950 (1.890–2.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.140 (2.140–2.160) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.030 (2.980–3.150) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.240 (2.200–2.390) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.020 (0.890–1.070) | — | — | 1.000 (0.980–1.050) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.990 (7.840–8.260) | — | — | 6.710 (6.610–6.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.160 (4.950–5.300) | 4.220 (4.190–4.350) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.300 (18.080–18.520) | 17.970 (17.750–18.420) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.410 (2.300–2.480) | 3.560 (3.520–3.720) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.750 (1.740–1.790) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.490 (1.340–1.530) | — | — | 1.390 (1.340–1.530) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.620 (1.590–1.620) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.030 (1.000–1.150) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.390 (2.350–2.440) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.722 (0.710–0.732) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.260 (14.950–15.320) | 14.430 (14.360–14.660) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 16.390 (15.420–16.740) | 13.810 (13.080–14.240) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.640 (14.500–14.760) | 13.600 (13.530–13.750) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.290 (2.260–2.310) | 2.270 (2.250–2.280) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 6.250 (6.110–6.340) | 5.680 (5.510–5.870) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.880 (0.838–0.910) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 36.880 (36.030–37.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 26.620 (26.230–26.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.920 (25.810–26.290) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 7.590 (7.370–7.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.250 (3.200–3.290) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 4.590 (4.540–4.610) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.740 (3.690–3.870) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.550 (1.440–1.550) | — | — | 1.620 (1.550–1.730) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 12.280 (12.190–12.460) | — | — | 10.290 (10.160–10.460) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.980 (7.650–8.310) | 6.470 (6.400–6.620) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 27.940 (27.680–28.320) | 27.510 (27.450–28.300) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 3.340 (3.220–3.510) | 4.880 (4.760–4.910) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.810 (2.760–2.910) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.110 (1.980–2.220) | — | — | 2.130 (2.040–2.350) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.340 (2.310–2.420) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.640 (1.550–1.770) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.740 (3.400–3.830) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.811 (0.804–0.870) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 21.050 (20.650–21.200) | 19.550 (19.510–20.020) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 24.620 (23.840–24.860) | 20.290 (19.470–21.610) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 22.420 (22.330–22.600) | 21.160 (21.010–21.250) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.570 (3.550–3.580) | 3.520 (3.460–3.570) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.090 (2.060–2.140) | 2.080 (1.930–2.140) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.180 (1.170–1.220) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.080 (17.950–18.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.230 (10.200–10.930) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.060 (7.560–8.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 14.330 (14.040–14.630) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 5.340 (5.260–5.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.800 (5.670–5.920) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.380 (2.090–3.260) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.430 (1.360–1.530) | — | — | 1.290 (1.230–1.390) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.060 (2.990–3.160) | — | — | 4.630 (4.600–4.680) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.370 (2.350–2.380) | 3.510 (3.460–3.520) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.830 (6.740–7.360) | 9.490 (9.220–9.820) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 5.440 (5.200–5.470) | 6.590 (6.470–7.200) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.910 (2.790–3.030) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.100 (1.040–1.200) | — | — | 1.090 (1.040–1.140) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.760 (1.710–1.810) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.950 (0.920–1.020) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.330 (1.250–1.450) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.970 (0.950–1.580) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.620 (6.490–6.760) | 8.300 (8.090–8.680) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.630 (6.860–8.660) | 11.910 (10.430–13.060) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.960 (7.660–8.370) | 9.650 (9.110–10.070) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.130 (2.100–2.170) | 2.310 (2.210–2.330) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 7.290 (7.110–7.420) | 4.490 (4.420–4.720) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.460 (3.370–4.870) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.160 (40.330–42.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30.360 (29.770–31.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.220 (24.590–26.570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 38.490 (37.600–40.630) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 23.950 (23.850–25.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 12.390 (12.020–12.780) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.640 (4.260–4.930) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.150 (1.960–2.830) | — | — | 2.230 (2.070–2.230) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.620 (5.510–5.680) | — | — | 7.220 (7.110–7.370) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.130 (4.030–4.200) | 5.690 (5.630–5.850) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11.230 (11.220–11.550) | 13.980 (13.440–14.920) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 10.680 (10.610–11.820) | 10.770 (10.370–11.080) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.390 (5.220–5.530) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.790 (1.630–1.850) | — | — | 1.720 (1.670–1.860) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.730 (3.660–3.900) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.360 (1.310–1.440) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.280 (2.020–2.420) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 2.130 (1.640–3.510) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.350 (10.180–10.580) | 11.500 (11.400–11.620) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12.950 (12.400–14.800) | 17.990 (17.390–18.400) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.230 (11.030–11.660) | 12.730 (12.520–13.070) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.970 (2.860–3.060) | 3.230 (3.130–3.310) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 20.670 (20.600–21.620) | 14.430 (13.730–15.650) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 29.280 (28.700–29.740) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 92.560 (90.700–92.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 76.270 (75.100–76.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 82.650 (81.120–84.010) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 92.510 (91.240–93.470) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 82.320 (81.060–84.130) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 51.580 (48.680–54.700) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 8.380 (7.810–8.830) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.410 (3.990–4.610) | — | — | 4.630 (4.050–4.720) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.380 (10.100–10.580) | — | — | 10.640 (10.440–10.800) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.420 (7.290–7.520) | 9.730 (9.560–9.880) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 21.190 (20.890–21.420) | 24.410 (23.200–25.120) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 23.830 (23.610–23.940) | 16.130 (15.930–17.030) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 7.610 (7.170–7.680) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.670 (3.280–3.720) | — | — | 3.440 (3.310–3.810) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.790 (5.670–5.850) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.500 (2.250–2.610) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.910 (3.840–4.390) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 6.190 (5.700–7.300) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 18.790 (18.330–19.110) | 19.570 (19.170–19.740) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 24.500 (22.650–31.370) | 32.940 (30.970–35.080) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 19.290 (18.940–19.950) | 20.490 (20.230–20.830) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.820 (4.630–4.910) | 5.410 (5.220–5.610) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 34.840 (33.920–35.000) | 29.410 (28.300–30.390) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 55.870 (55.490–57.020) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 143.030 (139.940–144.840) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 123.250 (121.270–124.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 144.290 (139.180–148.690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 146.260 (142.140–149.040) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 144.160 (139.650–147.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 112.260 (109.910–115.400) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 12.160 (11.870–13.030) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.120 (5.950–6.830) | — | — | 6.490 (6.270–6.810) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 14.990 (14.900–15.150) | — | — | 14.430 (14.220–14.780) | — |
| FrankenPHP worker (warm, embedded) | on | — | 10.640 (10.350–10.990) | 13.070 (12.900–13.160) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 31.600 (30.790–32.040) | 33.600 (32.860–35.330) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 37.340 (36.700–37.960) | 28.240 (27.410–28.980) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.920 (10.540–11.380) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 5.140 (4.740–5.440) | — | — | 5.600 (4.810–5.920) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 7.950 (7.690–8.020) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.510 (3.990–5.390) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.550 (5.330–6.090) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 11.230 (10.630–13.660) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38.450 (38.140–40.990) | 38.500 (37.900–39.960) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 33.010 (32.680–35.600) | 49.540 (46.050–52.190) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 27.110 (27.030–27.380) | 27.890 (27.750–29.140) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.130 (6.120–6.500) | 7.090 (6.950–7.430) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 49,941 | 52,920 | 55,156 | 55,685 |
| volucer embedded PHP (no hop, lanes) (w=12) | 109,602 | 125,684 | 132,646 | 135,774 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 167,118 | 210,381 | 225,169 | 216,779 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 16,972 | 17,110 | 17,142 | 18,511 |
| ePHPm per_request (one PHP thread per request) (w=16) | 17,452 | 17,963 | 18,011 | 17,792 |
| ePHPm worker (warm, one boot per worker) (w=16) | 88,240 | 104,081 | 103,773 | 103,479 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 98,201 | 103,199 | 103,323 | 101,570 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 163,424 | 212,302 | 233,848 | 237,663 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 154,643 | 176,910 | 174,683 | 173,509 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 10,636 | 10,534 | 10,401 | 10,368 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 52,908 | 52,570 | 52,263 | 52,150 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 74,798 | 90,530 | 97,660 | 98,377 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 155,588 | 198,413 | 207,518 | 206,992 |
| volucer embedded NTS prefork, per_request mode (w=12) | 15,606 | 15,807 | 15,730 | 15,574 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 91,713 | 103,392 | 108,933 | 110,546 |
| volucer embedded NTS prefork, per_request mode (w=16) | 16,231 | 16,331 | 16,320 | 16,235 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 62,584 | 62,168 | 61,591 | 61,193 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 14,532 | 14,635 | 14,545 | 14,361 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 65,941 | 67,571 | 67,623 | 67,324 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 153,716 | 193,119 | 201,689 | 198,074 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 65,307 | 66,193 | 65,488 | 64,589 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 149,663 | 159,516 | 161,309 | 160,103 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 62,178 | 65,644 | 64,403 | 62,981 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 14,767 | 14,871 | 14,819 | 14,656 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 64,978 | 68,732 | 69,145 | 68,572 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.9 | 828.9 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.4 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 69.4 | 324.7 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.9 | 431.5 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 72.6 | 680.3 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.9 | 1,081.1 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.1 | 239.4 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 59.5 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.3 | 891.1 | 0.9 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.5 | 433.9 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 80.9 | 389.1 | 5.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 98.5 | 847.7 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.1 | 808.6 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.5 | 2,068.1 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.9 | 120.9 | 120.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.4 | 131.5 | 131.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.0 | 1,065.5 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 119.9 | 2,037.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.2 | 1,037.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,740.7 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 467.8 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.3 | 447.5 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 98.1 | 906.7 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.6 | 70.3 | 64.6 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 50.7 | 56.5 | 50.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 57.7 | 318.8 | 4.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 57.3 | 311.7 | 4.8 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.8 | 65.5 | 59.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 50.3 | 334.3 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.7 | 423.5 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.5 | 87.9 | 85.5 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 93.1 | 95.6 | 93.1 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.7 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.8 | 111.3 | 108.8 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.9 | 64: 118.4 | 23.5 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 80.9 | 32: 98.5 | 17.6 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.1 | 32: 844.5 | 472.4 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.9 | 8: 131.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.0 | 64: 119.9 | 31.9 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.2 | 64: 101.6 | 15.4 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.3 | 32: 98.1 | 17.8 | 20 | 0.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 59.8 | 5.1 | 4 | 1.3 |
| volucer embedded NTS prefork, per_request mode | on | 12: 50.3 | 16: 55.7 | 5.4 | 4 | 1.4 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.5 | 24: 93.1 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 108.8 | 12.6 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 117.5 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.2 | 1,917.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.3 | 440.2 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.6 | 447.4 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 105.6 | 1,040.5 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.8 | 1,995.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.1 | 445.8 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 104.9 | 1,041.4 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.5 | 1,990.8 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.6 | 498.4 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.3 | 487.5 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 137.2 | 1,051.3 | 4.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.3 | 829.9 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.8 | 2,091.3 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 151.1 | 151.2 | 151.1 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.0 | 159.0 | 159.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 92.9 | 1,071.7 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 125.6 | 2,045.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,072.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.2 | 2,054.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.5 | 483.3 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 83.8 | 476.8 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.2 | 1,076.0 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.3 | 88.0 | 82.3 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 66.8 | 72.8 | 66.8 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 70.0 | 333.6 | 5.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 70.6 | 335.0 | 5.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 68.6 | 74.5 | 68.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.3 | 80.1 | 74.3 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 62.6 | 352.1 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 68.8 | 451.4 | 3.8 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.3 | 105.8 | 103.3 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 119.7 | 122.2 | 119.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.1 | 118.7 | 116.1 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 133.7 | 136.3 | 133.7 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 117.5 | 64: 157.2 | 39.7 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.3 | 32: 137.2 | 25.9 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 395.3 | 32: 867.8 | 472.5 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 151.1 | 8: 159.0 | 7.9 | 4 | 2.0 |
| nginx + php-fpm (cold, unix) | on | 32: 92.9 | 64: 125.6 | 32.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 127.2 | 31.5 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 83.8 | 32: 113.2 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 68.6 | 16: 74.3 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 62.6 | 16: 68.8 | 6.2 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.3 | 24: 119.7 | 16.4 | 8 | 2.1 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.1 | 24: 133.7 | 17.6 | 8 | 2.2 |

## Integrity checks

**2 cell(s) reported failures or dropped responses.** A cell with `Non-2xx` responses is a pool shedding load, which is a
throughput number that looks like the fix working; it is listed here rather
than silently averaged in.

| arm | workers | opcache | conc | round | rps | errors |
|---|---|---|---|---|---|---|
| frankenphp | 8 | on | 64 | 2 | FAIL | 0 |
| frankenphp | 8 | on | 128 | 2 | 24822.41 | 1 |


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

Rows: `results/matrix-0.10.0-rc.3/full-20-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.3/full-20-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 43,813 (42,695–44,441) | 43,512 (42,866–44,782) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 128,096 (125,245–132,985) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,788 (8,718–8,900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,661 (11,450–11,770) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,677 (11,591–11,882) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45,011 (44,280–45,951) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,443 (54,990–56,563) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 54,180 (52,298–54,503) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 47,795 (35,943–55,162) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 129,611 (122,054–136,641) | — | — | 134,653 (127,217–135,955) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,705 (22,060–23,061) | — | — | 25,679 (25,175–26,126) | — |
| FrankenPHP worker (warm, embedded) | on | — | 19,074 (17,736–19,254) | 18,774 (18,238–19,127) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11,044 (10,707–11,110) | 11,081 (10,800–11,150) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,821 (53,299–55,641) | 51,046 (49,098–51,120) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 58,812 (57,872–59,650) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 131,932 (127,763–135,224) | — | — | 129,317 (121,817–131,535) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 75,335 (70,760–75,940) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 142,955 (137,829–145,438) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 64,366 (63,802–65,589) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 131,113 (130,617–134,545) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,074 (12,975–13,260) | 13,197 (13,071–13,281) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,894 (12,046–13,114) | 13,063 (12,941–13,174) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,181 (13,115–13,272) | 13,683 (13,440–13,746) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 64,843 (63,775–65,126) | 64,675 (64,136–65,173) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 43,383 (42,224–44,033) | 45,652 (44,621–46,029) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 136,023 (130,188–140,807) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,751 (8,623–8,879) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,723 (11,608–11,818) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,579 (11,540–11,676) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,671 (44,370–46,051) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,564 (55,140–56,537) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 56,826 (55,580–57,356) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 60,180 (57,610–61,088) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 163,688 (159,174–170,458) | — | — | 167,576 (163,446–169,520) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,765 (22,135–23,168) | — | — | 25,306 (24,729–25,474) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,899 (18,312–19,293) | 18,864 (18,462–19,171) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11,045 (10,729–11,296) | 11,135 (10,822–11,167) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 55,086 (54,068–55,620) | 54,145 (53,174–54,290) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 67,421 (66,554–68,564) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 148,367 (140,499–151,174) | — | — | 138,033 (130,945–143,216) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 82,519 (77,534–82,772) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 180,594 (178,089–182,645) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 66,452 (65,820–67,710) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 165,527 (158,232–168,588) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,103 (13,025–13,277) | 13,218 (13,179–13,403) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,963 (12,911–13,168) | 13,138 (13,086–13,277) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,255 (13,082–13,410) | 13,830 (13,574–13,974) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,241 (72,945–73,935) | 75,030 (74,023–76,416) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,665 (41,874–42,853) | 44,422 (44,201–46,226) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 132,703 (129,316–136,724) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,751 (8,642–8,839) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,623 (11,482–11,842) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,576 (11,456–11,723) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,584 (44,067–45,619) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,159 (54,911–56,057) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 56,298 (55,828–57,174) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 64,603 (63,374–65,507) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 182,392 (175,204–186,726) | — | — | 179,286 (175,831–181,994) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,976 (22,644–23,527) | — | — | 25,719 (25,305–25,771) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,942 (18,067–19,116) | 19,018 (18,529–19,137) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,999 (10,719–11,094) | 11,095 (10,755–11,123) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,538 (54,265–54,801) | 54,974 (54,120–55,337) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 69,914 (68,861–70,928) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 147,835 (144,053–152,145) | — | — | 140,373 (133,411–144,650) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 87,732 (86,016–88,831) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 200,088 (197,354–204,245) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 65,733 (65,397–67,324) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 179,680 (177,254–188,648) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,132 (13,036–13,345) | 13,314 (13,123–13,348) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,976 (12,844–13,180) | 13,152 (13,095–13,197) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,298 (13,119–13,378) | 13,808 (13,592–13,966) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,831 (73,616–74,348) | 75,156 (74,662–76,219) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,033 (41,465–42,671) | 44,051 (43,582–45,422) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 135,128 (129,293–139,567) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,651 (8,532–8,746) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,595 (11,469–11,762) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,551 (11,334–11,664) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,794 (44,084–45,383) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,652 (54,440–56,183) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 56,089 (55,130–56,961) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 66,393 (64,042–66,971) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 181,281 (177,479–183,041) | — | — | 174,432 (172,908–177,882) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 23,217 (22,524–23,497) | — | — | 25,973 (25,683–26,095) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,920 (18,168–19,673) | 19,101 (18,431–19,322) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,976 (10,837–11,139) | 11,012 (10,706–11,085) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 53,569 (53,424–54,160) | 54,486 (53,775–55,106) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 70,938 (69,257–72,256) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 139,631 (135,621–146,628) | — | — | 138,878 (137,885–145,029) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 89,278 (87,745–90,115) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 201,430 (199,365–210,131) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 65,335 (65,244–67,047) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 179,140 (177,626–188,702) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,983 (13,750–14,044) | 14,207 (13,907–14,262) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,969 (12,811–13,125) | 13,085 (12,927–13,165) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,287 (12,980–13,398) | 13,814 (13,596–13,889) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,486 (72,763–73,806) | 74,890 (74,272–76,188) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 45,652 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 136,023 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 8,788 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 11,723 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 11,677 | 1 | 64 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 45,011 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 55,652 | 1 | 32 | on | 384 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 56,826 | 1 | 64 | on | 128 |
| volucer upstream -> Swoole BASE (warm origin) | 66,393 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 182,392 | 12 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 25,973 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 19,101 | 8 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 11,135 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 55,086 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 70,938 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 148,367 | 12 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 89,278 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 201,430 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 66,452 | 10 | — | on | 128 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | 179,680 | 10 | — | on | 256 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 14,207 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 13,152 | 16 | — | on | 256 |
| ePHPm per_request (one PHP thread per request) | 13,830 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 75,156 | 24 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 42,033 | 44,051 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 181,281 | — | — | 174,432 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 23,217 | — | — | 25,973 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 18,920 | 19,101 | — | — | — | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 10,976 | 11,012 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 53,569 | 54,486 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 139,631 | — | — | 138,878 | — | w=12 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 13,983 | 14,207 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 12,969 | 13,085 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 13,287 | 13,814 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 73,486 | 74,890 | — | — | w=24 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.280 (1.260–1.320) | 1.320 (1.270–1.340) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.373 (0.352–0.386) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.720 (6.620–6.770) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.860 (4.830–4.970) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.090 (4.990–5.100) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.544 (0.514–0.550) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.787 (0.739–0.842) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.920 (0.835–0.950) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.110 (0.930–1.670) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.337 (0.319–0.364) | — | — | 0.352 (0.332–0.360) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.560 (2.530–2.620) | — | — | 2.150 (2.110–2.200) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.090 (3.060–3.320) | 3.080 (3.020–3.170) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 5.260 (5.230–5.370) | 5.180 (5.110–5.270) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.700 (0.552–0.764) | 0.683 (0.632–0.745) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.846 (0.842–0.860) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.375 (0.362–0.391) | — | — | 0.390 (0.380–0.414) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.681 (0.674–0.720) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.363 (0.354–0.380) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.930 (0.833–0.940) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.405 (0.393–0.407) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.430 (4.370–4.450) | 4.180 (4.140–4.200) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.430 (3.800–5.180) | 4.500 (4.350–4.780) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.290 (4.230–4.310) | 3.890 (3.880–3.960) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.810 (0.805–0.823) | 0.775 (0.771–0.788) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.530 (2.490–2.600) | 2.470 (2.410–2.500) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.521 (0.510–0.535) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.560 (13.420–13.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.050 (9.950–10.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.350 (9.310–9.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.240 (1.210–1.250) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.360 (1.350–1.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.450 (1.420–1.540) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.770 (1.660–1.800) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.540 (0.478–0.552) | — | — | 0.540 (0.527–0.575) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.150 (5.060–5.300) | — | — | 4.460 (4.430–4.580) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.270 (6.150–6.470) | 6.210 (6.110–6.350) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.710 (10.460–11.020) | 10.510 (10.400–10.740) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.370 (1.340–1.400) | 1.620 (1.570–1.680) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.380 (1.360–1.430) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.691 (0.676–0.731) | — | — | 0.754 (0.722–0.799) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.260 (1.250–1.330) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.599 (0.569–0.608) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.760 (1.720–1.820) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.617 (0.616–0.644) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.010 (8.850–9.050) | 8.740 (8.600–8.760) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 8.880 (7.960–9.070) | 8.390 (7.920–8.740) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.800 (8.690–8.880) | 8.160 (8.080–8.300) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.500 (1.490–1.500) | 1.400 (1.380–1.430) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.820 (5.780–5.930) | 5.190 (4.980–5.240) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.732 (0.701–0.753) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28.760 (28.460–29.050) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 21.520 (21.140–21.830) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 21.430 (21.110–21.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.290 (2.270–2.340) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.560 (2.490–2.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.730 (3.640–3.800) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.730 (3.610–3.810) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.020 (1.020–1.120) | — | — | 1.100 (1.040–1.130) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.880 (10.640–11.050) | — | — | 9.500 (9.490–9.670) | — |
| FrankenPHP worker (warm, embedded) | on | — | 13.250 (13.120–13.860) | 13.040 (12.980–13.430) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 22.720 (22.480–23.410) | 22.450 (22.290–23.070) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.880 (2.850–3.050) | 4.410 (4.340–4.460) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.260 (3.230–3.510) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.490 (1.450–1.540) | — | — | 1.590 (1.540–1.690) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.660 (2.610–2.710) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.170 (1.140–1.180) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.720 (3.670–3.770) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 0.900 (0.880–0.940) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.010 (18.760–19.200) | 18.600 (18.560–18.790) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 18.890 (17.230–19.910) | 17.060 (16.320–17.520) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 18.700 (18.590–18.970) | 17.720 (17.580–18.080) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.270 (3.250–3.280) | 3.120 (3.080–3.140) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 9.120 (8.970–9.240) | 8.350 (8.120–8.490) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.900 (0.890–0.940) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 44.460 (43.850–44.900) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 32.930 (32.490–33.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 33.000 (32.740–33.560) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 9.030 (8.850–9.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 4.040 (4.030–4.050) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.680 (5.480–5.730) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.710 (5.610–5.820) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.720 (1.660–1.750) | — | — | 1.740 (1.660–1.850) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 16.450 (16.280–16.990) | — | — | 14.530 (14.460–14.700) | — |
| FrankenPHP worker (warm, embedded) | on | — | 20.270 (19.420–21.070) | 19.870 (19.690–20.620) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 34.870 (34.430–35.290) | 34.510 (34.440–35.340) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.340 (4.150–4.580) | 6.080 (5.860–6.490) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.470 (5.410–5.530) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.430 (2.330–2.500) | — | — | 2.460 (2.350–2.500) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.930 (3.870–4.050) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.750 (1.680–1.800) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.760 (5.630–5.800) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.020 (1.010–1.060) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 26.220 (26.090–26.680) | 25.860 (25.410–26.120) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 29.240 (28.580–30.440) | 25.510 (23.620–26.760) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 28.670 (28.420–29.360) | 27.320 (27.230–27.590) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.070 (5.060–5.130) | 4.880 (4.800–4.920) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.150 (3.140–3.180) | 2.750 (2.690–2.880) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.710 (1.670–1.760) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 22.070 (21.950–22.330) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.800 (12.700–13.420) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.320 (9.290–9.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 16.990 (16.740–18.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.690 (6.460–6.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 7.060 (7.030–7.120) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.440 (3.540–4.470) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.240 (1.510–4.090) | — | — | 1.860 (1.500–2.540) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.050 (4.010–4.180) | — | — | 5.850 (5.820–6.020) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.460 (4.440–4.720) | 5.170 (5.040–5.280) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.240 (8.090–8.940) | 11.020 (10.430–11.480) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 6.380 (6.230–7.380) | 8.130 (7.870–8.840) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 4.010 (3.870–4.210) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.420 (1.330–1.530) | — | — | 1.360 (1.300–1.440) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.780 (2.710–2.970) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.140 (1.090–1.170) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.770 (1.650–2.320) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 1.260 (1.220–1.280) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.410 (7.290–7.610) | 9.290 (9.140–9.660) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.610 (8.230–11.510) | 13.090 (12.590–14.430) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 9.190 (9.090–9.390) | 10.840 (10.730–11.000) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.960 (2.920–3.040) | 3.230 (3.210–3.270) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 11.310 (10.970–11.880) | 6.410 (6.210–6.670) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 11.440 (10.760–12.540) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 50.510 (49.160–50.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 36.940 (36.400–38.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 31.690 (31.350–32.160) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45.210 (43.980–45.260) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 30.770 (30.200–31.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 14.760 (14.430–15.020) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 6.920 (6.190–7.190) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.620 (3.020–7.350) | — | — | 3.670 (3.070–5.500) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.090 (6.960–7.290) | — | — | 9.750 (9.710–9.890) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.030 (7.810–8.420) | 8.770 (8.680–8.930) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13.730 (13.640–14.210) | 17.330 (15.600–18.310) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.010 (12.880–13.660) | 12.990 (12.300–13.360) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 6.340 (6.280–6.410) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.050 (2.020–2.150) | — | — | 2.120 (2.090–2.200) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.310 (4.170–4.410) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.640 (1.600–1.750) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.080 (2.930–3.420) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 3.260 (2.780–4.100) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12.030 (11.980–12.230) | 13.770 (13.650–13.870) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 16.750 (14.950–19.120) | 22.650 (20.540–23.670) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.240 (13.670–14.460) | 15.480 (15.270–16.240) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.240 (4.190–4.290) | 4.810 (4.800–4.870) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 30.770 (30.530–31.170) | 21.280 (20.620–22.220) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 41.100 (40.170–42.620) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 111.320 (109.920–112.410) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 93.770 (91.850–94.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 103.080 (100.190–107.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 107.580 (105.600–108.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 100.420 (98.680–103.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 67.610 (66.030–69.750) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 12.580 (12.000–13.130) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 7.530 (6.490–11.830) | — | — | 7.070 (5.590–8.610) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.230 (12.900–13.380) | — | — | 13.760 (13.700–13.960) | — |
| FrankenPHP worker (warm, embedded) | on | — | 15.810 (15.570–16.350) | 16.410 (16.250–16.690) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 26.480 (25.820–26.780) | 29.310 (27.530–30.700) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 28.780 (28.460–29.190) | 19.630 (18.950–20.320) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.750 (10.420–10.980) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.100 (3.870–4.250) | — | — | 4.140 (4.050–4.480) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 6.180 (6.170–6.230) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.830 (2.630–2.920) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 6.000 (5.390–6.350) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 9.520 (7.550–10.490) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 22.500 (21.990–23.180) | 23.870 (23.700–24.720) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 29.000 (27.570–31.560) | 43.440 (42.240–51.690) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 23.940 (23.750–24.210) | 25.290 (24.980–25.730) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.290 (6.130–6.360) | 7.120 (7.010–7.200) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 50.280 (49.000–50.590) | 39.810 (38.200–40.810) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 70.850 (69.370–72.160) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 173.390 (171.770–175.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 150.700 (148.810–152.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 172.760 (171.340–188.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 166.980 (165.500–168.720) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 169.320 (167.480–176.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 145.860 (143.650–152.580) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 17.280 (16.740–17.580) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 8.750 (7.640–11.360) | — | — | 8.360 (7.960–11.480) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 19.130 (18.860–19.680) | — | — | 18.850 (18.720–19.340) | — |
| FrankenPHP worker (warm, embedded) | on | — | 23.350 (22.390–24.060) | 23.890 (23.550–24.780) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38.380 (37.760–39.790) | 40.560 (39.730–44.870) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 45.370 (45.200–45.490) | 34.940 (34.270–37.490) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 16.270 (15.450–16.680) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.750 (6.020–6.960) | — | — | 6.550 (5.980–6.680) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 9.310 (9.240–9.840) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 5.190 (4.790–5.830) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 8.520 (7.870–10.240) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | — | — | — | 15.140 (13.260–19.000) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 48.120 (46.740–49.170) | 49.300 (47.020–51.340) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 42.350 (40.670–43.370) | 61.220 (58.500–63.010) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34.020 (33.810–34.810) | 34.790 (34.680–37.770) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 8.220 (8.170–8.340) | 9.230 (9.130–9.400) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 18,774 | 18,864 | 19,018 | 19,101 |
| volucer embedded PHP (no hop, lanes) (w=12) | 75,335 | 82,519 | 87,732 | 89,278 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 142,955 | 180,594 | 200,088 | 201,430 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 13,197 | 13,218 | 13,314 | 14,207 |
| ePHPm per_request (one PHP thread per request) (w=16) | 13,683 | 13,830 | 13,808 | 13,814 |
| ePHPm worker (warm, one boot per worker) (w=16) | 64,675 | 75,030 | 75,156 | 74,890 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 64,366 | 66,452 | 65,733 | 65,335 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) (w=10) | 131,113 | 165,527 | 179,680 | 179,140 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 128,096 | 136,023 | 132,703 | 135,128 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 8,788 | 8,751 | 8,751 | 8,651 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 45,011 | 44,671 | 44,584 | 44,794 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 47,795 | 60,180 | 64,603 | 66,393 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 129,611 | 163,688 | 182,392 | 181,281 |
| volucer embedded NTS prefork, per_request mode (w=12) | 12,894 | 12,963 | 12,976 | 12,969 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 58,812 | 67,421 | 69,914 | 70,938 |
| volucer embedded NTS prefork, per_request mode (w=16) | 13,063 | 13,138 | 13,152 | 13,085 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 43,813 | 43,383 | 42,665 | 42,033 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 11,661 | 11,723 | 11,623 | 11,595 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 55,443 | 55,564 | 55,159 | 55,652 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 134,653 | 167,576 | 179,286 | 174,432 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 54,821 | 55,086 | 54,538 | 53,569 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 129,317 | 138,033 | 140,373 | 138,878 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 43,512 | 45,652 | 44,422 | 44,051 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 11,677 | 11,579 | 11,576 | 11,551 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 54,180 | 56,826 | 56,298 | 56,089 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 94.9 | 828.9 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 118.4 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 69.4 | 324.7 | 5.0 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 70.9 | 431.5 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 72.6 | 680.3 | 2.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 74.9 | 1,081.1 | 1.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 58.1 | 239.4 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 59.5 | 490.4 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 62.3 | 891.1 | 0.9 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 84.5 | 433.9 | 6.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 80.9 | 389.1 | 5.8 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 98.5 | 847.7 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.1 | 808.6 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 844.5 | 2,068.1 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 120.9 | 120.9 | 120.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 131.4 | 131.5 | 131.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.0 | 1,065.5 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 119.9 | 2,037.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.2 | 1,037.7 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,740.7 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.3 | 467.8 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.3 | 447.5 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 98.1 | 906.7 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 64.6 | 70.3 | 64.6 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 50.7 | 56.5 | 50.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 57.7 | 318.8 | 4.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 57.3 | 311.7 | 4.8 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 54.7 | 60.4 | 54.7 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 59.8 | 65.5 | 59.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 50.3 | 334.3 | 3.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 55.7 | 423.5 | 3.1 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.5 | 87.9 | 85.5 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 93.1 | 95.6 | 93.1 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 96.2 | 98.7 | 96.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.8 | 111.3 | 108.8 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 94.9 | 64: 118.4 | 23.5 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 80.9 | 32: 98.5 | 17.6 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.1 | 32: 844.5 | 472.4 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 120.9 | 8: 131.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.0 | 64: 119.9 | 31.9 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.2 | 64: 101.6 | 15.4 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.3 | 32: 98.1 | 17.8 | 20 | 0.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 54.7 | 16: 59.8 | 5.1 | 4 | 1.3 |
| volucer embedded NTS prefork, per_request mode | on | 12: 50.3 | 16: 55.7 | 5.4 | 4 | 1.4 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.5 | 24: 93.1 | 7.6 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 96.2 | 24: 108.8 | 12.6 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 117.5 | 1,008.6 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 157.2 | 1,917.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.3 | 440.2 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 85.6 | 447.4 | 6.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 105.6 | 1,040.5 | 3.1 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 135.8 | 1,995.1 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 85.1 | 445.8 | 6.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 104.9 | 1,041.4 | 3.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 135.5 | 1,990.8 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 124.6 | 498.4 | 8.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 111.3 | 487.5 | 8.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 137.2 | 1,051.3 | 4.0 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 395.3 | 829.9 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 867.8 | 2,091.3 | 26.3 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 151.1 | 151.2 | 151.1 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 159.0 | 159.0 | 159.0 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 92.9 | 1,071.7 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 125.6 | 2,045.5 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.7 | 1,072.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.2 | 2,054.2 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.5 | 483.3 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 83.8 | 476.8 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 113.2 | 1,076.0 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 82.3 | 88.0 | 82.3 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 66.8 | 72.8 | 66.8 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 70.0 | 333.6 | 5.8 |
| volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix) | on | 10 | 12 | 70.6 | 335.0 | 5.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 68.6 | 74.5 | 68.6 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 74.3 | 80.1 | 74.3 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 62.6 | 352.1 | 4.5 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 68.8 | 451.4 | 3.8 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 103.3 | 105.8 | 103.3 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 119.7 | 122.2 | 119.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.1 | 118.7 | 116.1 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 133.7 | 136.3 | 133.7 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 117.5 | 64: 157.2 | 39.7 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 111.3 | 32: 137.2 | 25.9 | 20 | 1.3 |
| RoadRunner worker (warm, pipe) | on | 12: 395.3 | 32: 867.8 | 472.5 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 151.1 | 8: 159.0 | 7.9 | 4 | 2.0 |
| nginx + php-fpm (cold, unix) | on | 32: 92.9 | 64: 125.6 | 32.7 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.7 | 64: 127.2 | 31.5 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 83.8 | 32: 113.2 | 29.4 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 68.6 | 16: 74.3 | 5.7 | 4 | 1.4 |
| volucer embedded NTS prefork, per_request mode | on | 12: 62.6 | 16: 68.8 | 6.2 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 103.3 | 24: 119.7 | 16.4 | 8 | 2.1 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.1 | 24: 133.7 | 17.6 | 8 | 2.2 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


