# 4 endpoints, 22 arms, PHP 8.5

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
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-per-request-cache` | volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `volucer-embedded-prefork-per-request-cache` | volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.8/full-22-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.8/full-22-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 99,280 (97,097–101,530) | 97,485 (93,472–100,167) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 175,497 (170,012–184,271) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28,374 (27,216–28,726) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,974 (39,380–40,704) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 40,401 (39,923–41,046) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 125,693 (123,785–129,580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 131,399 (129,839–133,267) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 129,238 (128,321–132,062) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 119,795 (118,064–123,373) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 180,665 (172,028–187,220) | — | — | 180,704 (172,605–188,077) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,292 (42,594–43,465) | — | — | 53,149 (53,073–53,645) | — |
| FrankenPHP worker (warm, embedded) | on | — | 66,942 (66,789–67,684) | 57,866 (57,515–58,423) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 39,702 (39,349–40,418) | 38,658 (38,348–39,454) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 130,746 (128,054–133,215) | 124,809 (123,134–127,375) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 134,474 (130,201–136,292) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 162,169 (153,441–170,397) | — | — | 167,113 (162,739–174,125) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 157,109 (150,922–161,567) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 191,958 (176,106–197,765) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 153,276 (147,196–155,145) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 205,532 (200,393–208,525) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 51,931 (51,092–52,158) | 51,552 (50,046–52,166) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 150,001 (146,866–152,234) | 146,133 (143,603–148,145) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 56,288 (55,422–56,914) | 56,028 (54,454–56,385) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 128,227 (124,575–130,949) | 128,683 (124,654–130,154) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 49,871 (49,260–50,639) | 49,267 (47,396–50,117) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 133,148 (130,977–135,951) | 128,148 (126,459–132,707) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 99,440 (98,299–102,810) | 105,945 (103,053–108,675) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 212,433 (203,948–236,132) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 28,205 (27,539–28,369) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 40,014 (39,417–40,415) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 43,290 (42,778–43,997) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 125,563 (122,910–125,706) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 150,735 (149,408–152,645) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 145,397 (144,036–148,864) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 139,200 (136,821–143,818) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 218,335 (214,189–223,526) | — | — | 219,411 (213,424–230,005) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,110 (42,384–43,385) | — | — | 53,689 (53,383–53,893) | — |
| FrankenPHP worker (warm, embedded) | on | — | 69,959 (69,298–70,077) | 62,747 (61,832–62,803) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 39,156 (39,033–40,010) | 41,024 (40,694–41,740) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 139,932 (136,079–142,026) | 130,046 (128,775–131,420) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 140,559 (135,157–145,296) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 169,071 (158,398–176,679) | — | — | 176,308 (168,738–183,513) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 192,288 (190,333–201,145) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 230,371 (224,189–238,597) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 206,639 (205,316–212,260) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 294,662 (282,545–306,863) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 53,908 (53,157–55,182) | 53,695 (52,549–55,123) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 184,655 (182,969–186,663) | 180,421 (178,827–181,884) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 56,869 (56,005–58,017) | 56,766 (56,049–57,395) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 165,865 (162,632–166,707) | 160,790 (157,226–162,082) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 52,040 (51,033–52,649) | 53,257 (51,264–53,449) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 151,435 (149,438–153,018) | 150,075 (146,899–151,827) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 97,137 (94,279–97,575) | 100,606 (98,597–101,843) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 210,305 (200,901–229,030) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,747 (27,575–28,649) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,810 (39,019–40,611) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,702 (42,428–43,406) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 123,331 (119,942–124,854) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 153,560 (152,779–154,791) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 148,880 (145,824–151,705) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 145,078 (137,747–147,905) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 223,361 (214,340–234,316) | — | — | 231,559 (213,158–233,586) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,594 (42,684–43,815) | — | — | 54,433 (53,860–54,620) | — |
| FrankenPHP worker (warm, embedded) | on | — | 72,587 (72,232–72,900) | 65,981 (65,240–66,283) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,499 (37,785–39,061) | 39,767 (39,418–40,202) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 147,074 (144,295–149,658) | 131,634 (129,216–133,638) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 139,428 (136,393–150,043) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 170,828 (156,791–177,107) | — | — | 175,709 (170,559–185,387) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 208,342 (189,742–210,885) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 231,081 (224,351–238,556) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 251,915 (246,425–255,611) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 375,933 (372,513–376,592) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 57,122 (55,523–57,321) | 56,515 (55,013–57,345) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 191,405 (190,355–192,853) | 186,519 (186,044–189,288) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 57,142 (56,528–57,528) | 56,881 (55,861–57,075) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 179,356 (177,020–180,017) | 174,944 (172,207–175,677) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 52,232 (51,059–52,731) | 53,051 (51,847–53,907) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 149,929 (147,931–150,807) | 150,038 (149,716–151,128) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 96,868 (94,359–97,779) | 97,189 (96,658–99,953) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 209,319 (201,265–223,279) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 27,589 (27,102–28,240) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 39,069 (38,757–40,028) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 42,214 (41,878–42,898) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 122,523 (120,398–124,564) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 153,149 (152,331–154,327) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 148,899 (146,315–151,817) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 144,047 (135,826–148,462) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 224,013 (213,902–235,342) | — | — | 228,289 (213,063–234,483) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 43,583 (42,680–44,261) | — | — | 54,445 (53,901–54,659) | — |
| FrankenPHP worker (warm, embedded) | on | — | 72,972 (72,331–73,295) | 66,705 (65,999–67,414) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38,583 (38,015–38,791) | 39,428 (39,044–40,121) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 144,971 (140,675–146,297) | 136,224 (132,819–137,711) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 139,714 (135,506–142,636) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 171,081 (159,721–185,002) | — | — | 174,348 (169,610–185,229) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 207,823 (198,633–219,343) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 234,137 (228,125–242,855) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 260,149 (257,546–262,605) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 396,229 (387,545–399,504) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 61,292 (59,680–61,538) | 61,264 (59,787–61,331) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 192,809 (189,274–194,872) | 187,101 (185,339–187,881) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 57,083 (56,351–58,090) | 56,668 (56,229–57,087) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 179,196 (177,933–180,406) | 176,202 (173,543–178,398) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 51,769 (50,970–52,769) | 53,030 (51,299–53,605) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 147,590 (147,001–150,901) | 146,901 (145,657–149,505) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 105,945 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 212,433 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 28,374 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 40,014 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 43,290 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 125,693 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 153,560 | 1 | 32 | on | 256 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 148,899 | 1 | 64 | on | 384 |
| volucer upstream -> Swoole BASE (warm origin) | 145,078 | 12 | — | on | 256 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 231,559 | 32 | — | on | 256 |
| RoadRunner worker (warm, pipe) | 54,445 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 72,972 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 41,024 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 147,074 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 140,559 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 176,308 | 32 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 208,342 | 12 | — | on | 256 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 234,137 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 260,149 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | 396,229 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 61,292 | 12 | — | on | 384 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | 192,809 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 57,142 | 12 | — | on | 256 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | 179,356 | 12 | — | on | 256 |
| ePHPm per_request (one PHP thread per request) | 53,257 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 151,435 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 96,868 | 97,189 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 224,013 | — | — | 228,289 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 43,583 | — | — | 54,445 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 72,972 | 66,705 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 38,583 | 39,428 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 144,971 | 136,224 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 171,081 | — | — | 174,348 | — | w=32 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 61,292 | 61,264 | — | — | — | w=12 | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | — | — | — | — | 192,809 | 187,101 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 57,083 | 56,668 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | — | — | — | — | 179,196 | 176,202 | — | — | — | w=12 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 51,769 | 53,030 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 147,590 | 146,901 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.563 (0.549–0.575) | 0.572 (0.557–0.601) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.303 (0.285–0.317) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.070 (2.040–2.140) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.390 (1.370–1.410) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1.410 (1.390–1.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.314 (0.284–0.327) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.329 (0.326–0.332) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.334 (0.324–0.345) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.463 (0.455–0.473) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.279 (0.269–0.302) | — | — | 0.276 (0.267–0.289) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.330 (1.320–1.350) | — | — | 0.970 (0.960–0.970) | — |
| FrankenPHP worker (warm, embedded) | on | — | 0.779 (0.767–0.782) | 0.910 (0.900–0.920) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 1.430 (1.400–1.440) | 1.400 (1.380–1.420) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.344 (0.335–0.348) | 0.344 (0.341–0.359) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.423 (0.417–0.439) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.329 (0.314–0.352) | — | — | 0.318 (0.305–0.329) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.348 (0.339–0.370) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.280 (0.269–0.306) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.356 (0.351–0.369) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.252 (0.246–0.258) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 0.930 (0.920–0.950) | 0.890 (0.880–0.920) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.300 (0.295–0.327) | 0.304 (0.286–0.312) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.010 (0.900–1.060) | 0.910 (0.860–0.970) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 0.427 (0.426–0.440) | 0.422 (0.418–0.433) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.070 (1.050–1.080) | 1.010 (1.000–1.070) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.390 (0.383–0.397) | 0.403 (0.389–0.409) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.090 (1.060–1.100) | 1.060 (1.040–1.100) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.516 (0.439–0.544) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 4.240 (4.220–4.340) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 2.800 (2.780–2.850) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.540 (2.500–2.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.423 (0.410–0.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.640 (0.611–0.669) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.623 (0.594–0.633) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.813 (0.774–0.817) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.458 (0.444–0.471) | — | — | 0.451 (0.432–0.477) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.690 (2.670–2.730) | — | — | 2.010 (2.000–2.020) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.500 (1.500–1.520) | 1.710 (1.700–1.740) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 2.970 (2.910–2.980) | 2.730 (2.680–2.760) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.692 (0.677–0.726) | 0.740 (0.716–0.752) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.838 (0.808–0.870) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.636 (0.610–0.682) | — | — | 0.609 (0.585–0.639) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.562 (0.548–0.614) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.466 (0.437–0.494) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.526 (0.514–0.531) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.351 (0.335–0.360) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.970 (1.900–1.990) | 1.910 (1.870–1.960) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.473 (0.455–0.497) | 0.477 (0.468–0.497) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.040 (1.840–2.230) | 1.810 (1.710–1.890) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 0.668 (0.657–0.677) | 0.655 (0.649–0.667) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 2.140 (2.110–2.180) | 1.970 (1.960–2.050) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.740 (0.735–0.749) | 0.745 (0.738–0.763) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.450 (2.440–2.540) | 2.210 (2.160–2.260) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.796 (0.676–0.832) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 9.160 (8.900–9.230) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 6.270 (6.140–6.390) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.570 (5.490–5.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.697 (0.676–0.726) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.350 (1.320–1.380) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.490 (1.460–1.500) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.650 (1.630–1.810) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.910 (0.880–0.990) | — | — | 0.890 (0.880–0.980) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.650 (5.630–5.780) | — | — | 4.330 (4.320–4.370) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.160 (3.140–3.170) | 3.520 (3.500–3.540) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.470 (6.380–6.590) | 6.110 (6.010–6.150) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.100 (1.050–1.210) | 1.710 (1.690–1.750) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.790 (1.660–1.810) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.320 (1.290–1.460) | — | — | 1.290 (1.230–1.330) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.140 (1.120–1.240) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.030 (0.990–1.060) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.920 (0.900–0.940) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.594 (0.580–0.605) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.180 (4.160–4.290) | 4.160 (4.120–4.270) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.970 (0.930–0.980) | 0.990 (0.960–1.030) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.360 (4.320–4.580) | 4.050 (3.610–4.510) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.330 (1.310–1.330) | 1.200 (1.190–1.250) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.660 (4.620–4.770) | 4.460 (4.380–4.560) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.580 (1.570–1.600) | 1.580 (1.570–1.580) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.870 (3.840–3.980) | 3.520 (3.460–3.560) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.950 (0.870–0.970) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 14.120 (13.800–14.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.810 (9.590–9.880) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.920 (8.750–8.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.970 (0.960–0.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.710 (1.680–1.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.240 (2.200–2.340) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.600 (2.530–2.690) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.430 (1.320–1.500) | — | — | 1.360 (1.340–1.480) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.660 (8.550–8.860) | — | — | 6.700 (6.670–6.780) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.890 (4.880–4.930) | 5.390 (5.360–5.470) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 9.890 (9.820–10.020) | 9.530 (9.340–9.600) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.390 (1.360–1.500) | 2.550 (2.510–2.630) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.740 (2.690–2.830) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.020 (1.870–2.210) | — | — | 1.990 (1.880–2.050) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.800 (1.680–1.900) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.520 (1.450–1.560) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.350 (1.340–1.380) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.870 (0.845–0.900) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.290 (5.220–5.460) | 5.480 (5.430–5.640) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.470 (1.460–1.520) | 1.550 (1.520–1.590) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.660 (6.430–6.720) | 6.110 (5.830–6.240) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 2.030 (1.990–2.040) | 1.860 (1.820–1.890) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.230 (7.120–7.360) | 6.950 (6.870–7.200) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.460 (2.420–2.470) | 2.440 (2.430–2.450) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.280 (1.270–1.330) | 1.340 (1.330–1.370) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.910 (0.870–0.930) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 7.580 (7.460–7.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.700 (3.660–3.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.950 (2.910–2.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 3.200 (3.080–3.570) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.890 (1.870–1.910) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.880 (1.830–1.930) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.060 (1.000–1.120) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.930 (0.880–1.100) | — | — | 0.940 (0.860–1.070) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.400 (2.380–2.470) | — | — | 4.090 (4.070–4.180) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.400 (2.360–2.420) | 3.050 (3.010–3.060) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 3.240 (3.180–3.280) | 5.380 (5.340–5.620) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.850 (1.820–1.860) | 2.070 (1.990–2.150) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.870 (0.860–0.890) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.831 (0.782–0.850) | — | — | 0.818 (0.777–0.841) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.807 (0.802–0.848) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.766 (0.718–0.830) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.870 (0.850–0.950) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.749 (0.740–0.815) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.030 (4.000–4.060) | 4.860 (4.840–5.020) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.880 (1.690–1.970) | 1.950 (1.910–2.040) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 2.240 (1.920–2.410) | 4.340 (4.180–4.720) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.280 (1.240–1.400) | 1.480 (1.450–1.570) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.000 (3.990–4.010) | 4.400 (4.370–4.460) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.350 (1.330–1.500) | 1.430 (1.390–1.500) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.560 (3.390–3.620) | 2.520 (2.390–2.630) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.450 (1.410–1.540) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 17.550 (17.280–18.470) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.690 (12.570–12.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.280 (7.110–7.350) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 15.930 (15.520–16.220) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.310 (3.100–3.490) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.810 (3.690–4.110) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.750 (1.670–2.050) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.880 (1.580–2.230) | — | — | 1.770 (1.600–1.990) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.490 (4.390–4.490) | — | — | 5.740 (5.600–5.760) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.100 (4.050–4.170) | 4.920 (4.790–5.040) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.770 (4.680–4.880) | 6.710 (6.570–6.850) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.680 (2.660–2.760) | 3.010 (2.930–3.080) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.380 (1.370–1.410) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.520 (1.450–1.600) | — | — | 1.460 (1.430–1.510) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.320 (1.270–1.490) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.210 (1.140–1.280) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.570 (1.500–1.730) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.150 (1.080–1.200) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 5.110 (5.090–5.170) | 6.010 (5.890–6.080) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.480 (4.310–4.570) | 4.480 (4.370–4.590) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.740 (3.320–4.170) | 5.630 (5.590–7.180) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 2.070 (1.850–2.130) | 3.370 (3.220–3.460) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.330 (5.290–5.350) | 6.640 (6.550–6.730) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.870 (1.820–1.930) | 1.870 (1.850–1.930) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 12.030 (11.960–12.310) | 8.920 (8.830–8.950) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 19.450 (18.450–20.140) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 39.260 (38.210–40.830) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.320 (32.650–33.610) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 24.640 (24.550–24.950) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44.610 (43.740–46.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 11.780 (11.220–14.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.640 (5.430–6.260) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.290 (2.910–3.420) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.810 (3.200–4.300) | — | — | 3.490 (3.230–3.850) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.910 (7.820–8.030) | — | — | 8.060 (7.930–8.090) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.220 (7.140–7.300) | 8.030 (7.960–8.370) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.500 (8.330–8.690) | 10.420 (10.330–10.520) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 7.520 (6.790–7.690) | 4.850 (4.770–5.010) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.770 (2.630–3.170) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.210 (2.980–3.540) | — | — | 3.010 (2.840–3.110) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.480 (2.400–2.630) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.110 (2.050–2.250) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.280 (2.850–3.290) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.780 (1.770–1.830) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.760 (7.690–7.840) | 8.350 (8.300–8.550) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.940 (6.830–7.280) | 6.970 (6.520–7.020) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.210 (6.570–8.090) | 11.450 (10.680–12.120) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 3.340 (3.160–3.620) | 5.750 (5.610–5.820) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.110 (8.020–8.210) | 9.510 (9.380–9.700) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.810 (3.760–4.010) | 3.990 (3.820–4.110) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 20.940 (20.580–21.390) | 18.040 (17.600–18.620) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 44.960 (43.730–46.790) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 62.010 (60.250–63.680) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 54.170 (53.070–54.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 43.460 (42.780–44.290) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 73.840 (72.540–74.710) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 44.320 (42.270–44.980) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 10.880 (8.400–13.860) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.870 (4.450–5.220) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.490 (4.980–5.680) | — | — | 5.530 (4.930–5.700) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 11.280 (11.100–11.550) | — | — | 10.800 (10.750–10.930) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.710 (9.580–10.160) | 10.360 (10.350–10.500) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.110 (11.930–12.210) | 13.750 (13.670–14.010) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 13.590 (13.230–14.120) | 6.870 (6.800–7.260) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 4.070 (3.970–4.490) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.740 (4.420–5.350) | — | — | 4.870 (4.530–5.020) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.390 (3.210–3.710) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.200 (3.750–5.030) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.340 (4.090–4.500) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 2.580 (2.510–2.770) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.570 (14.050–55.620) | 14.890 (14.530–15.290) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 10.000 (9.420–10.290) | 9.260 (8.860–9.420) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.190 (9.400–10.650) | 15.980 (14.350–16.980) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 4.630 (4.430–4.790) | 6.560 (6.220–7.230) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.800 (10.620–10.920) | 12.320 (12.090–12.540) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.380 (4.960–5.720) | 6.120 (5.370–6.520) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 57,866 | 62,747 | 65,981 | 66,705 |
| volucer embedded PHP (no hop, lanes) (w=12) | 157,109 | 192,288 | 208,342 | 207,823 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 191,958 | 230,371 | 231,081 | 234,137 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 51,552 | 53,695 | 56,515 | 61,264 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) (w=12) | 146,133 | 180,421 | 186,519 | 187,101 |
| ePHPm per_request (one PHP thread per request) (w=16) | 49,267 | 53,257 | 53,051 | 53,030 |
| ePHPm worker (warm, one boot per worker) (w=16) | 128,148 | 150,075 | 150,038 | 146,901 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 153,276 | 206,639 | 251,915 | 260,149 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) (w=10) | 205,532 | 294,662 | 375,933 | 396,229 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 175,497 | 212,433 | 210,305 | 209,319 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 28,374 | 28,205 | 27,747 | 27,589 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 125,693 | 125,563 | 123,331 | 122,523 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 119,795 | 139,200 | 145,078 | 144,047 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 180,665 | 218,335 | 223,361 | 224,013 |
| volucer embedded NTS prefork, per_request mode (w=12) | 56,288 | 56,869 | 57,142 | 57,083 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=12) | 128,227 | 165,865 | 179,356 | 179,196 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 134,474 | 140,559 | 139,428 | 139,714 |
| volucer embedded NTS prefork, per_request mode (w=16) | 56,028 | 56,766 | 56,881 | 56,668 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=16) | 128,683 | 160,790 | 174,944 | 176,202 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 99,280 | 99,440 | 97,137 | 96,868 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 39,974 | 40,014 | 39,810 | 39,069 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 131,399 | 150,735 | 153,560 | 153,149 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 180,704 | 219,411 | 231,559 | 228,289 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 130,746 | 139,932 | 147,074 | 144,971 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 167,113 | 176,308 | 175,709 | 174,348 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 97,485 | 105,945 | 100,606 | 97,189 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 40,401 | 43,290 | 42,702 | 42,214 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 129,238 | 145,397 | 148,880 | 148,899 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.9 | 828.2 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.5 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.9 | 325.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.9 | 432.2 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.2 | 679.4 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 76.4 | 1,084.1 | 1.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.3 | 241.0 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.7 | 490.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.5 | 890.5 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.0 | 427.7 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 393.7 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 99.7 | 852.9 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.2 | 808.7 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.8 | 2,066.9 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.9 | 119.0 | 118.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 129.4 | 129.4 | 129.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.2 | 1,061.3 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.0 | 2,040.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,037.1 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,734.9 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.2 | 455.4 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.6 | 448.7 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.7 | 917.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 65.1 | 70.7 | 65.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.6 | 57.3 | 51.6 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.6 | 332.2 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 62.2 | 326.2 | 5.2 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.1 | 60.7 | 55.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.8 | 66.4 | 60.8 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 46.6 | 52.5 | 46.6 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 48.8 | 54.5 | 48.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.4 | 343.1 | 3.7 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 56.3 | 433.1 | 3.1 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 56.3 | 352.2 | 4.0 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 62.3 | 443.4 | 3.5 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.2 | 97.7 | 95.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.1 | 110.6 | 108.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.9 | 64: 119.5 | 23.6 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 99.7 | 17.7 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.2 | 32: 843.8 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.9 | 8: 129.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.2 | 64: 120.0 | 31.8 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.6 | 15.2 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.6 | 32: 99.7 | 19.1 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.1 | 16: 60.8 | 5.7 | 4 | 1.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 46.6 | 16: 48.8 | 2.2 | 4 | 0.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.4 | 16: 56.3 | 4.9 | 4 | 1.2 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 56.3 | 16: 62.3 | 6.0 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.2 | 24: 108.1 | 12.9 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 119.2 | 1,008.0 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 159.1 | 1,916.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.9 | 438.5 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.6 | 447.8 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 107.3 | 1,038.6 | 3.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.5 | 1,996.9 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 87.4 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 107.2 | 1,043.2 | 3.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.6 | 1,995.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 125.9 | 498.4 | 9.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 117.1 | 493.4 | 8.4 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 139.2 | 1,063.8 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 394.9 | 829.3 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.5 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 147.9 | 147.9 | 147.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 157.6 | 157.6 | 157.6 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.3 | 1,067.2 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,049.1 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.9 | 1,075.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.6 | 2,046.7 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.8 | 482.8 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.5 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 114.2 | 1,076.6 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 83.2 | 88.8 | 83.2 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 68.7 | 74.5 | 68.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.2 | 350.4 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 83.3 | 358.7 | 6.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 70.0 | 75.8 | 70.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 76.1 | 81.8 | 76.1 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 70.4 | 76.3 | 70.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 76.6 | 82.3 | 76.6 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 64.2 | 356.9 | 4.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 70.3 | 455.3 | 3.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 68.3 | 366.6 | 4.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 75.6 | 470.8 | 4.2 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 105.2 | 107.7 | 105.2 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 117.7 | 120.1 | 117.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.7 | 119.3 | 116.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.0 | 133.5 | 131.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 119.2 | 64: 159.1 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 117.1 | 32: 139.2 | 22.1 | 20 | 1.1 |
| RoadRunner worker (warm, pipe) | on | 12: 394.9 | 32: 862.8 | 467.9 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 147.9 | 8: 157.6 | 9.7 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 93.3 | 64: 126.5 | 33.2 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.9 | 64: 127.6 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.5 | 32: 114.2 | 29.7 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 70.0 | 16: 76.1 | 6.1 | 4 | 1.5 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 70.4 | 16: 76.6 | 6.2 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 64.2 | 16: 70.3 | 6.1 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 68.3 | 16: 75.6 | 7.3 | 4 | 1.8 |
| ePHPm per_request (one PHP thread per request) | on | 16: 105.2 | 24: 117.7 | 12.5 | 8 | 1.6 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.7 | 24: 131.0 | 14.3 | 8 | 1.8 |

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
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-per-request-cache` | volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `volucer-embedded-prefork-per-request-cache` | volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.8/full-22-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.8/full-22-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 78,680 (76,817–80,241) | 77,950 (75,627–78,877) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 150,070 (148,479–159,466) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,661 (19,481–20,061) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,847 (27,539–28,237) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 28,361 (28,190–28,638) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 90,165 (88,316–91,446) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 99,487 (98,231–100,168) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 98,852 (97,649–101,193) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 99,530 (98,409–102,789) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 155,847 (151,014–158,739) | — | — | 155,037 (151,726–157,341) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,394 (34,142–35,395) | — | — | 41,221 (41,128–41,673) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,362 (25,977–27,102) | 23,063 (22,564–23,211) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,417 (25,134–25,737) | 25,189 (25,045–25,543) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 93,589 (92,791–95,799) | 90,647 (88,471–91,218) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 110,151 (109,877–112,936) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 144,613 (139,503–149,766) | — | — | 148,963 (142,390–151,888) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 129,218 (126,328–136,158) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 163,233 (159,656–169,009) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 123,709 (122,443–125,067) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 170,125 (164,770–172,935) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 33,652 (33,374–34,112) | 33,362 (33,163–33,950) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 114,378 (112,654–115,971) | 110,947 (105,502–112,931) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 35,688 (34,265–36,232) | 35,372 (34,757–35,728) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 96,898 (95,540–99,046) | 96,603 (94,289–97,312) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,798 (34,062–35,227) | 34,262 (32,942–34,477) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 109,652 (107,519–113,732) | 107,837 (105,219–110,274) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 80,273 (77,150–80,376) | 84,733 (83,060–86,169) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 183,808 (176,068–189,308) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,596 (19,317–20,030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,713 (27,532–28,021) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,963 (29,616–30,294) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 88,216 (87,795–89,717) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 112,734 (112,366–112,901) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 109,299 (108,113–111,323) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 120,513 (117,990–121,365) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 184,212 (182,849–195,118) | — | — | 191,212 (185,946–194,761) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,521 (33,968–34,899) | — | — | 40,887 (40,669–41,486) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,424 (26,086–26,671) | 23,079 (22,839–23,639) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,312 (25,206–25,862) | 26,136 (25,582–26,379) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 102,473 (101,268–104,506) | 93,899 (92,908–94,884) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 123,470 (115,204–126,053) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 153,874 (144,976–164,446) | — | — | 156,060 (147,680–164,827) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 169,759 (162,330–170,878) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 198,500 (193,172–208,832) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 160,539 (159,680–164,103) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 233,905 (228,620–240,534) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 34,946 (34,722–35,411) | 34,424 (34,145–35,447) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 131,044 (130,601–131,971) | 129,999 (129,230–131,143) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 36,246 (35,994–36,361) | 35,536 (35,433–35,944) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 116,993 (115,825–119,052) | 114,882 (112,940–115,602) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 35,128 (34,458–35,354) | 35,595 (34,329–36,020) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 128,689 (127,262–130,021) | 128,124 (125,675–128,995) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 76,276 (75,908–78,857) | 79,914 (78,148–80,259) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 184,110 (181,480–188,158) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,581 (19,466–19,984) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,734 (27,498–27,960) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,624 (29,567–29,986) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 87,463 (86,055–87,508) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 111,760 (111,500–112,232) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 109,754 (108,247–110,878) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 125,931 (122,053–127,427) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 200,490 (189,438–212,530) | — | — | 204,332 (191,660–211,281) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 34,633 (34,567–35,500) | — | — | 41,289 (41,095–41,568) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,555 (26,291–26,590) | 23,157 (22,791–23,320) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,194 (24,864–25,327) | 25,562 (25,209–25,724) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 102,937 (102,580–103,862) | 95,679 (94,222–97,317) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 119,063 (116,499–122,904) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 153,585 (139,440–160,418) | — | — | 159,107 (146,704–162,808) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 176,227 (172,743–181,331) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 213,080 (204,527–222,915) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 185,884 (183,577–188,945) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 293,101 (280,253–298,167) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 35,523 (35,297–36,249) | 35,097 (34,626–36,255) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 135,266 (134,052–136,686) | 134,021 (133,252–134,840) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 36,165 (35,672–36,416) | 35,850 (35,558–36,056) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 124,335 (123,627–125,428) | 122,523 (119,703–124,254) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,857 (33,934–35,090) | 35,287 (34,467–35,753) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 127,350 (123,519–128,281) | 125,591 (124,730–129,372) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 75,273 (73,498–77,558) | 79,117 (78,855–80,450) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 181,572 (178,442–191,261) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19,504 (19,115–19,585) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 27,318 (27,077–27,623) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 29,385 (28,964–29,646) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 87,454 (86,154–88,878) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 111,205 (109,487–112,322) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 110,319 (106,568–111,441) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 126,069 (123,606–129,426) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 198,268 (183,411–206,903) | — | — | 208,585 (189,858–219,615) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 35,006 (34,759–35,462) | — | — | 41,575 (41,524–42,080) | — |
| FrankenPHP worker (warm, embedded) | on | — | 26,406 (26,305–26,766) | 23,055 (22,700–23,183) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 25,106 (24,686–25,215) | 25,624 (25,232–25,775) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 102,161 (100,398–102,810) | 99,514 (97,979–101,072) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 108,370 (102,901–119,112) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 151,503 (139,662–158,609) | — | — | 145,775 (143,281–158,557) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 181,430 (178,041–183,417) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 206,770 (204,236–219,122) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 193,793 (193,358–196,689) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 316,403 (309,007–325,172) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38,893 (38,547–39,818) | 38,840 (34,977–39,700) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 135,982 (134,969–136,124) | 134,093 (132,740–134,830) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 36,051 (35,730–36,275) | 35,813 (35,556–36,163) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 125,142 (122,728–126,189) | 123,467 (120,449–124,758) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34,645 (33,693–34,990) | 35,202 (34,547–35,550) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 127,419 (125,872–128,749) | 125,503 (123,383–127,171) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 84,733 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 184,110 | 12 | — | on | 256 |
| volucer spawn_cgi children (cold, unix) | 19,661 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 27,847 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 29,963 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 90,165 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 112,734 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 110,319 | 1 | 64 | on | 384 |
| volucer upstream -> Swoole BASE (warm origin) | 126,069 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 208,585 | 32 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 41,575 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 26,555 | 4 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 26,136 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 102,937 | 32 | — | on | 256 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 123,470 | 12 | — | on | 128 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 159,107 | 32 | — | on | 256 |
| volucer embedded PHP (no hop, lanes) | 181,430 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 213,080 | 8 | — | on | 256 |
| volucer embedded NTS prefork (no hop, forked workers) | 193,793 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | 316,403 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 38,893 | 12 | — | on | 384 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | 135,982 | 12 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 36,246 | 12 | — | on | 128 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | 125,142 | 12 | — | on | 384 |
| ePHPm per_request (one PHP thread per request) | 35,595 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 128,689 | 16 | — | on | 128 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 75,273 | 79,117 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 198,268 | — | — | 208,585 | — | w=32 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 35,006 | — | — | 41,575 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 26,406 | 23,055 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 25,106 | 25,624 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 102,161 | 99,514 | w=32 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 151,503 | — | — | 145,775 | — | w=12 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 38,893 | 38,840 | — | — | — | w=12 | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | — | — | — | — | 135,982 | 134,093 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 36,051 | 35,813 | — | — | — | w=12 | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | — | — | — | — | 125,142 | 123,467 | — | — | — | w=12 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 34,645 | 35,202 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 127,419 | 125,503 | — | — | w=16 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.712 (0.699–0.727) | 0.718 (0.709–0.739) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.344 (0.324–0.350) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 2.980 (2.940–3.020) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1.990 (1.960–2.010) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 2.020 (2.000–2.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.372 (0.356–0.379) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.412 (0.410–0.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.419 (0.404–0.436) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.557 (0.539–0.561) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.328 (0.316–0.335) | — | — | 0.325 (0.320–0.334) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.670 (1.620–1.680) | — | — | 1.260 (1.250–1.270) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.200 (2.130–2.230) | 2.460 (2.440–2.510) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 2.260 (2.230–2.290) | 2.210 (2.170–2.230) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.433 (0.416–0.439) | 0.427 (0.419–0.433) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.507 (0.491–0.517) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.368 (0.352–0.383) | — | — | 0.354 (0.344–0.372) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.428 (0.401–0.438) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.325 (0.312–0.335) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.443 (0.440–0.447) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.303 (0.297–0.317) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 1.570 (1.550–1.590) | 1.500 (1.480–1.500) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.347 (0.331–0.358) | 0.361 (0.348–0.367) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 1.550 (1.450–1.850) | 1.470 (1.380–1.610) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 0.602 (0.589–0.605) | 0.591 (0.584–0.603) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 1.550 (1.530–1.580) | 1.440 (1.430–1.510) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.473 (0.456–0.483) | 0.481 (0.468–0.492) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.350 (1.350–1.410) | 1.330 (1.300–1.360) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.583 (0.555–0.596) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.110 (5.980–6.200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.130 (4.080–4.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 3.580 (3.540–3.630) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.586 (0.564–0.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.769 (0.766–0.809) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.782 (0.770–0.831) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.910 (0.890–0.940) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.543 (0.518–0.554) | — | — | 0.528 (0.518–0.534) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.340 (3.300–3.390) | — | — | 2.660 (2.630–2.680) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.430 (4.390–4.490) | 5.020 (4.890–5.080) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.650 (4.530–4.650) | 4.310 (4.280–4.380) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.880 (0.847–0.940) | 1.010 (0.970–1.020) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.940 (0.920–1.020) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.695 (0.651–0.741) | — | — | 0.683 (0.643–0.725) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.653 (0.641–0.673) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.537 (0.509–0.574) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.683 (0.664–0.686) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.440 (0.431–0.452) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.210 (3.160–3.230) | 3.170 (3.080–3.200) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.499 (0.496–0.534) | 0.539 (0.506–0.545) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.150 (3.040–3.380) | 2.850 (2.730–2.960) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 0.950 (0.940–0.960) | 0.920 (0.910–0.950) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.220 (3.200–3.290) | 3.000 (2.970–3.120) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.870 (0.860–0.880) | 0.870 (0.860–0.880) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.150 (3.050–3.200) | 2.800 (2.780–2.870) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.833 (0.805–0.860) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 12.990 (12.750–13.020) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 9.000 (8.940–9.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 8.100 (8.020–8.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.980 (0.980–1.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.490 (1.440–1.530) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.030 (2.000–2.050) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.870 (1.810–1.950) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.040 (0.980–1.090) | — | — | 1.020 (0.990–1.150) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.120 (6.940–7.140) | — | — | 5.730 (5.700–5.750) | — |
| FrankenPHP worker (warm, embedded) | on | — | 9.380 (9.350–9.460) | 10.690 (10.620–10.850) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 9.920 (9.860–10.060) | 9.590 (9.440–9.730) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.560 (1.550–1.590) | 2.380 (2.330–2.420) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.070 (2.000–2.130) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.480 (1.400–1.620) | — | — | 1.420 (1.380–1.550) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.340 (1.260–1.360) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.100 (1.050–1.180) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.190 (1.170–1.220) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.748 (0.733–0.783) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.870 (6.710–6.930) | 6.900 (6.670–7.010) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.050 (1.040–1.090) | 1.210 (1.130–1.260) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 6.700 (6.460–7.170) | 6.350 (5.790–6.360) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.910 (1.900–1.930) | 1.800 (1.770–1.800) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.050 (7.000–7.240) | 6.790 (6.700–6.950) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.870 (1.850–1.910) | 1.880 (1.820–1.890) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.030 (4.840–5.160) | 4.410 (4.370–4.450) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.030 (0.930–1.140) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 19.920 (19.850–20.320) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14.030 (13.880–14.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 12.880 (12.770–13.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.410 (1.390–1.440) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.010 (2.000–2.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.040 (2.980–3.200) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.850 (2.800–2.950) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.640 (1.540–1.720) | — | — | 1.540 (1.480–1.660) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.810 (10.710–10.900) | — | — | 8.820 (8.730–8.840) | — |
| FrankenPHP worker (warm, embedded) | on | — | 14.450 (14.240–14.490) | 16.490 (16.310–16.710) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 15.230 (15.150–15.490) | 14.690 (14.600–14.890) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.000 (1.820–2.080) | 3.450 (3.420–3.540) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.340 (3.220–3.560) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.260 (2.180–2.490) | — | — | 2.380 (2.210–2.440) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.030 (1.940–2.060) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.700 (1.600–1.770) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.740 (1.700–1.760) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.060 (1.030–1.080) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.030 (8.920–9.150) | 9.040 (8.930–9.340) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.880 (1.860–1.970) | 2.160 (2.030–2.300) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.460 (10.390–10.860) | 9.700 (8.930–9.970) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 2.970 (2.950–2.990) | 2.730 (2.650–2.760) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.870 (10.800–11.200) | 10.550 (10.470–10.780) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.870 (2.850–2.920) | 2.880 (2.860–2.930) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.690 (1.600–1.720) | 1.730 (1.690–1.780) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.070 (1.000–1.090) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10.190 (10.070–10.510) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 5.490 (5.420–5.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.070 (4.040–4.180) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 6.480 (6.300–6.580) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.730 (2.690–2.770) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 2.770 (2.750–2.830) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.370 (1.300–1.490) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.100 (1.030–1.140) | — | — | 1.140 (1.080–1.140) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.970 (2.860–2.980) | — | — | 4.640 (4.610–4.660) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.620 (3.450–3.710) | 4.670 (4.630–4.770) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.310 (4.270–4.350) | 6.530 (6.520–6.750) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.820 (2.780–2.850) | 3.330 (3.310–3.470) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.180 (1.090–1.200) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.970 (0.950–0.990) | — | — | 0.990 (0.960–1.010) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.020 (1.010–1.110) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.890 (0.860–0.930) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.090 (1.040–1.110) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.940 (0.900–1.000) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.630 (4.620–4.650) | 5.830 (5.660–6.090) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.330 (3.260–3.530) | 3.400 (3.330–3.480) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.210 (3.170–3.750) | 5.310 (5.040–6.070) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.850 (1.790–1.990) | 2.150 (1.930–2.270) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 5.430 (5.410–5.500) | 6.740 (6.590–6.810) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.650 (1.640–1.690) | 1.740 (1.670–1.770) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 4.610 (4.530–4.870) | 3.240 (3.130–3.490) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.880 (1.760–2.010) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 23.400 (23.050–23.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.790 (17.460–17.930) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11.940 (11.610–12.430) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 23.450 (22.800–23.830) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.710 (6.170–6.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.790 (5.610–6.030) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.990 (2.590–3.250) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.110 (1.800–2.320) | — | — | 2.100 (1.900–2.410) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.250 (5.220–5.320) | — | — | 7.200 (7.090–7.340) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.390 (6.180–6.410) | 7.640 (7.560–7.770) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.720 (6.590–6.900) | 9.290 (9.050–9.570) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.630 (4.560–4.680) | 4.990 (4.810–5.090) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.890 (1.750–1.950) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.760 (1.580–1.900) | — | — | 1.770 (1.680–1.790) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.130 (2.070–2.560) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.490 (1.380–1.540) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.930 (1.890–2.000) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.380 (1.330–1.420) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.400 (6.390–6.410) | 7.310 (7.100–7.620) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.730 (5.510–5.880) | 6.120 (5.930–6.170) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 5.570 (5.090–7.290) | 9.840 (8.770–10.140) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 2.770 (2.630–2.860) | 4.470 (4.300–4.700) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.040 (6.930–7.160) | 8.830 (8.790–9.030) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.180 (2.120–2.260) | 2.260 (2.180–2.320) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 15.220 (14.800–15.280) | 11.370 (10.640–11.480) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 23.300 (23.150–25.320) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 51.090 (50.310–52.920) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 46.260 (45.820–46.920) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 37.650 (37.470–38.370) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 63.330 (62.880–64.020) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 40.380 (38.270–41.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 9.200 (8.750–9.480) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.610 (5.130–5.900) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.920 (3.600–4.760) | — | — | 4.420 (3.620–4.840) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 9.390 (9.190–9.480) | — | — | 9.900 (9.770–9.970) | — |
| FrankenPHP worker (warm, embedded) | on | — | 11.850 (11.670–11.950) | 13.960 (13.800–14.210) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 12.190 (12.120–12.430) | 15.190 (14.990–15.620) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 12.110 (12.040–12.160) | 7.740 (7.420–8.070) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.870 (3.770–3.920) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.550 (3.410–4.010) | — | — | 3.460 (3.340–3.630) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.470 (3.130–4.260) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.450 (2.330–2.550) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.250 (4.050–4.330) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 2.420 (2.280–2.670) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.230 (10.090–10.260) | 11.110 (10.980–11.360) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 10.570 (10.510–10.730) | 9.970 (9.880–10.210) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 10.500 (10.230–13.720) | 16.560 (16.460–17.700) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 4.720 (4.630–5.250) | 7.070 (6.880–8.160) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 10.940 (10.870–11.160) | 12.610 (12.530–12.780) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.340 (4.250–4.720) | 4.670 (4.570–4.970) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 26.210 (25.580–27.130) | 21.600 (20.850–22.580) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 50.380 (49.530–52.970) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 79.090 (78.400–81.230) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 75.970 (75.480–76.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 65.890 (64.640–66.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 101.830 (100.880–103.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 81.120 (80.740–82.500) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 20.830 (13.670–23.860) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 7.080 (6.830–7.280) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.220 (5.750–6.520) | — | — | 6.290 (5.360–6.710) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.430 (13.250–13.550) | — | — | 13.160 (13.030–13.270) | — |
| FrankenPHP worker (warm, embedded) | on | — | 17.380 (17.150–17.510) | 20.230 (20.080–20.610) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 17.770 (17.640–18.140) | 20.410 (20.360–20.790) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 20.700 (20.410–20.860) | 11.250 (10.970–12.510) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 6.820 (5.710–7.610) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.120 (5.110–6.470) | — | — | 5.690 (5.230–5.910) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.490 (4.870–5.950) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 5.050 (4.420–5.450) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.870 (5.670–6.050) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 3.320 (3.060–3.810) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.530 (18.980–19.890) | 21.080 (20.320–43.470) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 15.300 (15.140–15.540) | 14.070 (13.670–15.080) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 16.150 (15.200–16.960) | 23.280 (22.720–25.950) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 6.210 (5.950–6.650) | 10.210 (9.110–10.890) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.910 (14.660–15.220) | 16.470 (16.390–16.710) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.630 (5.540–6.010) | 6.840 (6.160–7.090) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 23,063 | 23,079 | 23,157 | 23,055 |
| volucer embedded PHP (no hop, lanes) (w=12) | 129,218 | 169,759 | 176,227 | 181,430 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 163,233 | 198,500 | 213,080 | 206,770 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 33,362 | 34,424 | 35,097 | 38,840 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) (w=12) | 110,947 | 129,999 | 134,021 | 134,093 |
| ePHPm per_request (one PHP thread per request) (w=16) | 34,262 | 35,595 | 35,287 | 35,202 |
| ePHPm worker (warm, one boot per worker) (w=16) | 107,837 | 128,124 | 125,591 | 125,503 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 123,709 | 160,539 | 185,884 | 193,793 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) (w=10) | 170,125 | 233,905 | 293,101 | 316,403 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 150,070 | 183,808 | 184,110 | 181,572 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 19,661 | 19,596 | 19,581 | 19,504 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 90,165 | 88,216 | 87,463 | 87,454 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 99,530 | 120,513 | 125,931 | 126,069 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 155,847 | 184,212 | 200,490 | 198,268 |
| volucer embedded NTS prefork, per_request mode (w=12) | 35,688 | 36,246 | 36,165 | 36,051 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=12) | 96,898 | 116,993 | 124,335 | 125,142 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 110,151 | 123,470 | 119,063 | 108,370 |
| volucer embedded NTS prefork, per_request mode (w=16) | 35,372 | 35,536 | 35,850 | 35,813 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=16) | 96,603 | 114,882 | 122,523 | 123,467 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 78,680 | 80,273 | 76,276 | 75,273 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 27,847 | 27,713 | 27,734 | 27,318 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 99,487 | 112,734 | 111,760 | 111,205 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 155,037 | 191,212 | 204,332 | 208,585 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 93,589 | 102,473 | 102,937 | 102,161 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 148,963 | 156,060 | 159,107 | 145,775 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 77,950 | 84,733 | 79,914 | 79,117 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 28,361 | 29,963 | 29,624 | 29,385 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 98,852 | 109,299 | 109,754 | 110,319 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.9 | 828.2 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.5 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.9 | 325.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.9 | 432.2 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.2 | 679.4 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 76.4 | 1,084.1 | 1.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.3 | 241.0 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.7 | 490.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.5 | 890.5 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.0 | 427.7 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 393.7 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 99.7 | 852.9 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.2 | 808.7 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.8 | 2,066.9 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.9 | 119.0 | 118.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 129.4 | 129.4 | 129.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.2 | 1,061.3 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.0 | 2,040.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,037.1 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,734.9 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.2 | 455.4 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.6 | 448.7 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.7 | 917.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 65.1 | 70.7 | 65.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.6 | 57.3 | 51.6 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.6 | 332.2 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 62.2 | 326.2 | 5.2 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.1 | 60.7 | 55.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.8 | 66.4 | 60.8 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 46.6 | 52.5 | 46.6 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 48.8 | 54.5 | 48.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.4 | 343.1 | 3.7 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 56.3 | 433.1 | 3.1 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 56.3 | 352.2 | 4.0 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 62.3 | 443.4 | 3.5 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.2 | 97.7 | 95.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.1 | 110.6 | 108.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.9 | 64: 119.5 | 23.6 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 99.7 | 17.7 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.2 | 32: 843.8 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.9 | 8: 129.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.2 | 64: 120.0 | 31.8 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.6 | 15.2 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.6 | 32: 99.7 | 19.1 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.1 | 16: 60.8 | 5.7 | 4 | 1.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 46.6 | 16: 48.8 | 2.2 | 4 | 0.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.4 | 16: 56.3 | 4.9 | 4 | 1.2 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 56.3 | 16: 62.3 | 6.0 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.2 | 24: 108.1 | 12.9 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 119.2 | 1,008.0 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 159.1 | 1,916.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.9 | 438.5 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.6 | 447.8 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 107.3 | 1,038.6 | 3.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.5 | 1,996.9 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 87.4 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 107.2 | 1,043.2 | 3.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.6 | 1,995.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 125.9 | 498.4 | 9.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 117.1 | 493.4 | 8.4 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 139.2 | 1,063.8 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 394.9 | 829.3 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.5 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 147.9 | 147.9 | 147.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 157.6 | 157.6 | 157.6 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.3 | 1,067.2 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,049.1 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.9 | 1,075.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.6 | 2,046.7 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.8 | 482.8 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.5 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 114.2 | 1,076.6 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 83.2 | 88.8 | 83.2 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 68.7 | 74.5 | 68.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.2 | 350.4 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 83.3 | 358.7 | 6.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 70.0 | 75.8 | 70.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 76.1 | 81.8 | 76.1 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 70.4 | 76.3 | 70.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 76.6 | 82.3 | 76.6 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 64.2 | 356.9 | 4.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 70.3 | 455.3 | 3.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 68.3 | 366.6 | 4.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 75.6 | 470.8 | 4.2 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 105.2 | 107.7 | 105.2 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 117.7 | 120.1 | 117.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.7 | 119.3 | 116.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.0 | 133.5 | 131.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 119.2 | 64: 159.1 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 117.1 | 32: 139.2 | 22.1 | 20 | 1.1 |
| RoadRunner worker (warm, pipe) | on | 12: 394.9 | 32: 862.8 | 467.9 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 147.9 | 8: 157.6 | 9.7 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 93.3 | 64: 126.5 | 33.2 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.9 | 64: 127.6 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.5 | 32: 114.2 | 29.7 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 70.0 | 16: 76.1 | 6.1 | 4 | 1.5 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 70.4 | 16: 76.6 | 6.2 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 64.2 | 16: 70.3 | 6.1 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 68.3 | 16: 75.6 | 7.3 | 4 | 1.8 |
| ePHPm per_request (one PHP thread per request) | on | 16: 105.2 | 24: 117.7 | 12.5 | 8 | 1.6 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.7 | 24: 131.0 | 14.3 | 8 | 1.8 |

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
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-per-request-cache` | volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `volucer-embedded-prefork-per-request-cache` | volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.8/full-22-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.8/full-22-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 62,026 (60,972–64,159) | 61,402 (60,391–63,566) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 155,049 (149,073–155,722) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,531 (10,435–10,695) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,599 (14,520–14,739) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,561 (14,523–14,650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,531 (52,129–53,362) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 66,514 (65,059–67,001) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 64,208 (64,097–65,192) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 79,884 (78,686–81,538) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 153,385 (144,565–163,663) | — | — | 154,036 (144,758–157,254) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,005 (30,693–31,096) | — | — | 35,958 (35,704–36,198) | — |
| FrankenPHP worker (warm, embedded) | on | — | 46,917 (46,047–47,740) | 50,411 (49,957–51,063) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,679 (13,507–13,873) | 13,732 (13,675–13,972) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 66,094 (65,228–66,548) | 60,783 (60,411–61,135) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 91,352 (90,188–91,662) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 148,051 (136,979–149,700) | — | — | 143,612 (136,627–147,091) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 109,292 (105,027–110,151) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 163,681 (158,579–173,098) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 97,054 (94,449–97,515) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 167,345 (162,198–172,527) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,301 (16,093–16,374) | 16,872 (16,615–17,008) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 74,126 (73,425–74,904) | 75,358 (74,301–75,591) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,475 (15,328–15,569) | 16,067 (15,537–16,296) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 61,671 (60,679–62,865) | 63,280 (61,684–63,356) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,770 (16,648–17,101) | 17,409 (17,136–17,602) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 89,561 (86,995–91,404) | 86,316 (84,562–91,168) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 62,736 (60,777–63,913) | 65,900 (64,645–67,295) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 176,752 (173,841–181,323) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,520 (10,412–10,555) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,638 (14,587–14,775) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,623 (14,467–14,879) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,491 (52,237–53,387) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,654 (67,200–68,869) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,956 (68,300–69,958) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 90,814 (85,042–93,619) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 190,541 (185,348–206,407) | — | — | 194,536 (191,130–198,026) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,254 (30,853–31,397) | — | — | 35,954 (35,455–36,169) | — |
| FrankenPHP worker (warm, embedded) | on | — | 47,902 (46,796–49,027) | 53,215 (52,564–53,582) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,714 (13,671–13,868) | 13,807 (13,637–13,882) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 66,728 (66,159–66,895) | 64,745 (64,641–64,965) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 105,009 (103,917–106,601) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 159,393 (142,365–163,240) | — | — | 154,806 (147,371–164,549) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 125,499 (123,625–125,726) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 202,142 (188,724–207,041) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 114,318 (111,384–115,048) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 228,959 (223,828–236,679) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,379 (16,249–16,607) | 17,031 (16,943–17,232) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 74,514 (74,038–75,431) | 76,051 (75,400–76,939) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,674 (15,503–15,710) | 16,341 (15,898–16,399) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 70,051 (68,924–70,565) | 70,001 (69,092–70,488) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,911 (16,525–17,050) | 17,848 (17,541–18,022) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,864 (102,166–104,274) | 103,965 (102,478–104,140) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 62,141 (60,364–62,988) | 63,931 (63,059–65,559) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 175,132 (169,610–175,995) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,441 (10,314–10,530) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,556 (14,470–14,692) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,466 (14,427–14,651) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 52,091 (51,810–52,600) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,439 (67,147–67,509) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,391 (67,582–69,646) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 96,768 (95,365–97,159) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 205,727 (190,549–213,758) | — | — | 201,367 (189,887–208,845) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,071 (30,751–31,579) | — | — | 35,917 (35,575–36,268) | — |
| FrankenPHP worker (warm, embedded) | on | — | 48,004 (47,325–49,134) | 55,597 (54,625–55,780) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,670 (13,516–13,701) | 13,724 (13,683–13,980) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,466 (65,034–66,007) | 66,305 (65,512–66,347) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 110,160 (108,459–111,265) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 155,075 (141,699–156,532) | — | — | 150,689 (148,212–163,379) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 131,329 (129,241–132,796) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 211,996 (202,589–230,147) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 121,586 (117,518–122,504) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 277,408 (275,727–279,767) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 16,392 (16,369–16,521) | 17,061 (16,884–17,160) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 74,834 (74,065–75,225) | 76,114 (75,187–77,666) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,620 (15,460–15,725) | 16,108 (15,977–16,441) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 72,381 (71,455–72,640) | 73,097 (72,487–73,736) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,927 (16,553–16,978) | 17,669 (17,467–17,773) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 104,975 (104,506–105,327) | 104,256 (101,744–104,849) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 61,257 (60,543–62,350) | 63,169 (62,741–64,256) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 173,195 (171,522–177,299) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 10,471 (10,260–10,540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 14,381 (14,332–14,562) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 14,386 (13,992–14,696) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 51,738 (51,419–52,050) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 67,502 (67,163–67,681) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 68,306 (67,767–68,777) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 99,207 (97,099–100,731) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 212,225 (196,312–214,550) | — | — | 205,119 (204,613–210,845) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 31,081 (30,466–31,594) | — | — | 36,246 (35,978–36,543) | — |
| FrankenPHP worker (warm, embedded) | on | — | 47,028 (46,759–48,028) | 55,578 (54,855–55,914) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13,654 (13,360–13,788) | 13,674 (13,638–13,908) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 65,316 (64,883–65,636) | 66,139 (65,348–66,176) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 110,766 (108,717–111,577) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 153,487 (153,227–165,511) | — | — | 153,456 (146,566–166,570) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 135,655 (135,546–136,428) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 214,690 (202,715–222,283) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 120,695 (117,435–122,839) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 292,600 (290,277–295,880) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 17,388 (17,201–17,541) | 18,280 (18,037–18,628) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 79,130 (78,413–79,419) | 81,502 (80,769–82,092) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15,650 (15,458–15,742) | 16,221 (16,106–16,345) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 72,378 (70,873–72,657) | 73,166 (71,724–73,689) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 16,904 (16,592–17,085) | 17,720 (17,515–17,819) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 103,840 (102,192–106,205) | 104,102 (102,617–105,395) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 65,900 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 176,752 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 10,531 | 1 | 12 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 14,638 | 1 | 32 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 14,623 | 1 | 64 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 52,531 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 67,654 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 68,956 | 1 | 64 | on | 128 |
| volucer upstream -> Swoole BASE (warm origin) | 99,207 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 212,225 | 12 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 36,246 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 55,597 | 8 | — | on | 256 |
| nginx + php-fpm (cold, unix) | 13,807 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 66,728 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 110,766 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 159,393 | 12 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 135,655 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 214,690 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 121,586 | 10 | — | on | 256 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | 292,600 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 18,280 | 16 | — | on | 384 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | 81,502 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 16,341 | 16 | — | on | 128 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | 73,166 | 16 | — | on | 384 |
| ePHPm per_request (one PHP thread per request) | 17,848 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 104,975 | 16 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 61,257 | 63,169 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 212,225 | — | — | 205,119 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 31,081 | — | — | 36,246 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 47,028 | 55,578 | — | — | — | — | — | — | w=8 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 13,654 | 13,674 | w=64 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 65,316 | 66,139 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 153,487 | — | — | 153,456 | — | w=12 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 17,388 | 18,280 | — | — | — | w=16 | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | — | — | — | — | 79,130 | 81,502 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 15,650 | 16,221 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | — | — | — | — | 72,378 | 73,166 | — | — | — | w=16 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 16,904 | 17,720 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 103,840 | 104,102 | — | — | w=24 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 0.910 (0.880–0.920) | 0.920 (0.890–0.930) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.326 (0.318–0.334) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 5.600 (5.490–5.620) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 3.880 (3.840–3.890) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 4.040 (3.990–4.060) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.476 (0.442–0.486) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.704 (0.657–0.751) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.718 (0.566–0.729) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.685 (0.671–0.694) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.309 (0.294–0.339) | — | — | 0.312 (0.306–0.324) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 1.870 (1.860–1.890) | — | — | 1.520 (1.500–1.530) | — |
| FrankenPHP worker (warm, embedded) | on | — | 1.200 (1.180–1.220) | 1.030 (1.020–1.040) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 4.240 (4.160–4.270) | 4.150 (4.080–4.160) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.507 (0.477–0.559) | 0.537 (0.523–0.608) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.548 (0.544–0.561) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.347 (0.343–0.384) | — | — | 0.362 (0.344–0.379) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.477 (0.467–0.498) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.323 (0.301–0.332) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.570 (0.555–0.587) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.295 (0.285–0.305) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 3.500 (3.470–3.550) | 3.220 (3.210–3.280) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.339 (0.319–0.348) | 0.334 (0.318–0.358) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 3.620 (3.420–3.780) | 3.400 (3.250–3.690) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.050 (1.020–1.060) | 1.030 (1.030–1.050) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 3.350 (3.290–3.370) | 3.030 (3.000–3.090) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.576 (0.562–0.594) | 0.588 (0.550–0.600) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.710 (1.670–1.770) | 1.690 (1.660–1.700) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.546 (0.518–0.579) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 11.300 (11.270–11.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 8.020 (7.940–8.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.320 (7.210–7.390) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.010 (1.000–1.030) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.140 (1.120–1.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.210 (1.180–1.240) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.130 (1.100–1.270) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.512 (0.458–0.534) | — | — | 0.485 (0.479–0.519) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.740 (3.720–3.790) | — | — | 3.130 (3.100–3.170) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.380 (2.330–2.460) | 2.010 (1.990–2.030) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.600 (8.510–8.630) | 8.430 (8.360–8.520) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.140 (1.110–1.150) | 1.380 (1.350–1.440) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.860 (0.844–0.870) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.659 (0.643–0.750) | — | — | 0.682 (0.634–0.720) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.799 (0.793–0.806) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.522 (0.513–0.573) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.930 (0.900–0.980) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.431 (0.414–0.437) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.160 (7.070–7.170) | 6.730 (6.650–6.780) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.480 (0.465–0.507) | 0.477 (0.471–0.507) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 7.380 (7.310–7.680) | 6.560 (6.390–7.650) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.570 (1.540–1.630) | 1.440 (1.430–1.470) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 6.880 (6.820–7.020) | 6.270 (6.220–6.400) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.060 (1.060–1.080) | 1.040 (1.030–1.050) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.960 (3.910–4.090) | 3.550 (3.470–3.600) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.759 (0.709–0.800) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 24.080 (23.920–24.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 17.210 (17.030–17.290) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 17.060 (16.820–17.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.970 (1.930–2.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.140 (2.110–2.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.090 (3.040–3.110) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.300 (2.130–2.430) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.000 (0.930–1.090) | — | — | 1.030 (0.960–1.110) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 8.000 (7.860–8.090) | — | — | 6.730 (6.660–6.790) | — |
| FrankenPHP worker (warm, embedded) | on | — | 5.120 (4.970–5.180) | 4.200 (4.180–4.280) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 18.310 (18.260–18.530) | 18.080 (17.720–18.180) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.400 (2.370–2.480) | 3.530 (3.520–3.620) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.760 (1.730–1.770) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.450 (1.430–1.600) | — | — | 1.500 (1.360–1.540) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.610 (1.590–1.660) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.110 (1.030–1.170) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.870 (1.810–1.950) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.750 (0.724–0.762) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 15.190 (15.100–15.260) | 14.430 (14.370–14.610) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.540 (2.380–2.580) | 2.490 (2.360–2.720) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 16.020 (15.880–16.110) | 13.450 (12.600–13.550) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 3.340 (3.330–3.390) | 3.150 (3.110–3.170) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 14.670 (14.590–15.020) | 13.810 (13.770–13.990) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.280 (2.270–2.290) | 2.260 (2.240–2.310) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 6.240 (6.130–6.320) | 5.660 (5.560–5.730) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.900 (0.870–0.920) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 36.760 (36.470–37.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 26.620 (26.270–26.690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 26.460 (25.900–27.120) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 7.570 (7.510–7.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 3.230 (3.170–3.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 4.590 (4.530–4.630) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.750 (3.680–3.840) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.560 (1.340–1.610) | — | — | 1.500 (1.480–1.550) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 12.260 (12.030–12.480) | — | — | 10.260 (10.190–10.330) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.030 (7.850–8.090) | 6.500 (6.480–6.630) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 28.020 (27.680–28.400) | 27.850 (27.330–27.920) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 3.380 (3.150–3.440) | 4.850 (4.770–4.880) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.800 (2.780–2.950) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.220 (2.090–2.280) | — | — | 2.250 (2.080–2.370) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.330 (2.300–2.410) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.620 (1.610–1.780) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.940 (2.870–3.030) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.100 (1.070–1.110) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 20.980 (20.870–21.310) | 19.550 (19.340–19.920) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.140 (4.050–4.220) | 3.980 (3.970–4.040) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 24.390 (23.790–24.910) | 20.170 (19.820–20.770) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 5.150 (5.110–5.240) | 4.940 (4.880–4.990) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 22.510 (22.260–22.960) | 21.280 (21.130–21.520) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.580 (3.490–3.630) | 3.510 (3.450–3.540) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.160 (2.020–2.180) | 2.080 (2.020–2.270) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.220 (1.140–1.310) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 18.120 (18.090–19.230) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.300 (10.210–10.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 7.740 (7.640–8.170) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 14.610 (14.320–15.850) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 5.320 (5.250–5.450) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.770 (5.700–6.050) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 2.000 (1.850–2.250) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.390 (1.160–2.060) | — | — | 1.360 (1.290–2.150) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 3.080 (3.050–3.100) | — | — | 4.680 (4.590–4.770) | — |
| FrankenPHP worker (warm, embedded) | on | — | 2.360 (2.350–2.400) | 3.440 (3.420–3.490) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 6.940 (6.880–7.140) | 9.590 (9.190–9.710) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 5.300 (5.290–5.650) | 6.650 (6.480–7.670) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 2.910 (2.730–3.010) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.080 (1.030–1.150) | — | — | 1.090 (1.050–1.340) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.750 (1.670–1.810) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.960 (0.890–1.040) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.610 (1.600–1.820) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.150 (1.120–1.200) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 6.660 (6.540–6.750) | 8.160 (8.100–8.600) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 5.670 (5.620–5.730) | 6.530 (6.380–6.920) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 8.740 (8.120–10.210) | 11.280 (9.660–13.150) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 3.570 (3.560–3.710) | 3.960 (3.840–4.530) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 7.760 (7.600–7.820) | 9.190 (9.070–9.320) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.140 (2.080–2.200) | 2.370 (2.220–2.400) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 7.210 (7.100–7.470) | 4.540 (4.400–5.070) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.800 (3.440–5.020) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 41.210 (40.800–41.800) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 30.120 (29.840–30.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 25.560 (24.980–26.920) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 38.490 (38.060–38.670) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 23.920 (23.500–24.340) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 11.810 (11.570–12.300) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 4.460 (3.860–5.370) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 2.580 (2.160–4.070) | — | — | 2.140 (1.890–3.370) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.580 (5.510–5.600) | — | — | 7.250 (7.090–7.450) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.050 (4.020–4.140) | 5.790 (5.570–5.830) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11.270 (11.190–11.340) | 13.860 (13.140–14.540) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 10.710 (10.620–10.740) | 10.410 (10.180–11.460) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.470 (5.330–5.520) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.780 (1.710–1.880) | — | — | 1.820 (1.750–1.850) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.730 (3.540–3.760) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.520 (1.370–1.620) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.610 (3.020–3.980) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.940 (1.910–2.030) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 10.350 (10.280–10.970) | 11.540 (11.400–11.610) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 10.710 (10.590–10.760) | 11.240 (11.090–11.460) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 14.690 (11.980–16.360) | 21.740 (19.060–22.310) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 5.120 (4.990–5.420) | 7.150 (6.940–7.520) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 11.310 (11.160–11.920) | 12.880 (12.700–12.960) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 2.930 (2.880–3.010) | 3.170 (3.140–3.320) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 20.500 (20.090–21.430) | 14.480 (14.170–14.720) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 28.980 (28.460–30.360) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 92.480 (91.480–93.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 75.950 (75.590–76.610) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 83.760 (83.600–86.730) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 91.920 (90.520–92.990) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 82.130 (81.260–84.490) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 51.560 (51.030–55.590) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 8.650 (7.930–8.730) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.570 (4.180–6.800) | — | — | 4.330 (4.120–4.600) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.340 (10.100–10.360) | — | — | 10.600 (10.480–10.730) | — |
| FrankenPHP worker (warm, embedded) | on | — | 7.400 (7.290–7.560) | 9.610 (9.420–9.710) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 21.330 (21.100–21.500) | 24.030 (23.110–25.120) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 23.710 (23.590–24.340) | 16.950 (16.020–18.540) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 7.380 (7.200–7.690) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 3.760 (3.560–3.970) | — | — | 3.670 (3.560–3.790) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 5.790 (5.570–5.920) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.460 (2.410–2.520) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 5.100 (4.780–5.520) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 3.820 (3.550–4.260) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 18.670 (18.610–18.950) | 19.660 (19.290–19.730) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 22.350 (22.250–22.540) | 22.400 (22.000–22.590) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 23.950 (23.140–25.240) | 33.600 (32.880–39.080) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 8.270 (8.100–8.810) | 12.100 (11.500–12.400) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 19.640 (19.180–19.870) | 20.640 (20.430–21.820) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.790 (4.690–4.890) | 5.350 (5.080–5.460) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 34.270 (33.780–34.740) | 28.270 (28.230–29.150) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 56.390 (55.600–58.280) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 142.720 (141.790–145.300) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 123.580 (121.200–123.820) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 144.630 (139.040–155.340) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 146.790 (145.010–149.650) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 144.180 (139.580–146.400) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 112.190 (110.510–114.500) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 11.760 (11.350–12.520) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.530 (6.380–7.960) | — | — | 6.290 (5.790–6.380) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 14.950 (14.720–15.140) | — | — | 14.520 (14.150–14.630) | — |
| FrankenPHP worker (warm, embedded) | on | — | 10.670 (10.400–10.740) | 13.020 (12.690–13.180) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 31.210 (30.680–34.450) | 33.280 (32.690–33.760) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 37.000 (36.940–37.570) | 28.520 (27.740–29.900) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.720 (10.360–10.780) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 5.780 (5.140–5.830) | — | — | 5.640 (5.310–5.910) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 7.960 (7.790–7.980) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 4.600 (3.780–5.800) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 7.180 (7.010–7.660) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 5.410 (5.200–5.780) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 38.560 (37.970–40.190) | 38.750 (38.010–138.410) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 30.130 (29.090–31.250) | 28.650 (28.220–28.860) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 33.940 (32.260–36.210) | 48.620 (45.350–50.630) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 11.050 (10.870–11.780) | 16.380 (14.930–16.600) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 27.390 (27.080–27.910) | 28.250 (28.090–28.390) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.160 (6.050–6.450) | 7.230 (6.870–7.490) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 50,411 | 53,215 | 55,597 | 55,578 |
| volucer embedded PHP (no hop, lanes) (w=12) | 109,292 | 125,499 | 131,329 | 135,655 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 163,681 | 202,142 | 211,996 | 214,690 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 16,872 | 17,031 | 17,061 | 18,280 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) (w=12) | 75,358 | 76,051 | 76,114 | 81,502 |
| ePHPm per_request (one PHP thread per request) (w=16) | 17,409 | 17,848 | 17,669 | 17,720 |
| ePHPm worker (warm, one boot per worker) (w=16) | 86,316 | 103,965 | 104,256 | 104,102 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 97,054 | 114,318 | 121,586 | 120,695 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) (w=10) | 167,345 | 228,959 | 277,408 | 292,600 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 155,049 | 176,752 | 175,132 | 173,195 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 10,531 | 10,520 | 10,441 | 10,471 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 52,531 | 52,491 | 52,091 | 51,738 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 79,884 | 90,814 | 96,768 | 99,207 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 153,385 | 190,541 | 205,727 | 212,225 |
| volucer embedded NTS prefork, per_request mode (w=12) | 15,475 | 15,674 | 15,620 | 15,650 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=12) | 61,671 | 70,051 | 72,381 | 72,378 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 91,352 | 105,009 | 110,160 | 110,766 |
| volucer embedded NTS prefork, per_request mode (w=16) | 16,067 | 16,341 | 16,108 | 16,221 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=16) | 63,280 | 70,001 | 73,097 | 73,166 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 62,026 | 62,736 | 62,141 | 61,257 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 14,599 | 14,638 | 14,556 | 14,381 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 66,514 | 67,654 | 67,439 | 67,502 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 154,036 | 194,536 | 201,367 | 205,119 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 66,094 | 66,728 | 65,466 | 65,316 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 143,612 | 154,806 | 150,689 | 153,456 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 61,402 | 65,900 | 63,931 | 63,169 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 14,561 | 14,623 | 14,466 | 14,386 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 64,208 | 68,956 | 68,391 | 68,306 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.9 | 828.2 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.5 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.9 | 325.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.9 | 432.2 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.2 | 679.4 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 76.4 | 1,084.1 | 1.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.3 | 241.0 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.7 | 490.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.5 | 890.5 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.0 | 427.7 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 393.7 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 99.7 | 852.9 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.2 | 808.7 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.8 | 2,066.9 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.9 | 119.0 | 118.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 129.4 | 129.4 | 129.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.2 | 1,061.3 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.0 | 2,040.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,037.1 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,734.9 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.2 | 455.4 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.6 | 448.7 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.7 | 917.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 65.1 | 70.7 | 65.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.6 | 57.3 | 51.6 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.6 | 332.2 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 62.2 | 326.2 | 5.2 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.1 | 60.7 | 55.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.8 | 66.4 | 60.8 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 46.6 | 52.5 | 46.6 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 48.8 | 54.5 | 48.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.4 | 343.1 | 3.7 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 56.3 | 433.1 | 3.1 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 56.3 | 352.2 | 4.0 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 62.3 | 443.4 | 3.5 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.2 | 97.7 | 95.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.1 | 110.6 | 108.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.9 | 64: 119.5 | 23.6 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 99.7 | 17.7 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.2 | 32: 843.8 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.9 | 8: 129.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.2 | 64: 120.0 | 31.8 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.6 | 15.2 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.6 | 32: 99.7 | 19.1 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.1 | 16: 60.8 | 5.7 | 4 | 1.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 46.6 | 16: 48.8 | 2.2 | 4 | 0.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.4 | 16: 56.3 | 4.9 | 4 | 1.2 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 56.3 | 16: 62.3 | 6.0 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.2 | 24: 108.1 | 12.9 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 119.2 | 1,008.0 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 159.1 | 1,916.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.9 | 438.5 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.6 | 447.8 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 107.3 | 1,038.6 | 3.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.5 | 1,996.9 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 87.4 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 107.2 | 1,043.2 | 3.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.6 | 1,995.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 125.9 | 498.4 | 9.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 117.1 | 493.4 | 8.4 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 139.2 | 1,063.8 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 394.9 | 829.3 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.5 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 147.9 | 147.9 | 147.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 157.6 | 157.6 | 157.6 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.3 | 1,067.2 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,049.1 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.9 | 1,075.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.6 | 2,046.7 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.8 | 482.8 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.5 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 114.2 | 1,076.6 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 83.2 | 88.8 | 83.2 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 68.7 | 74.5 | 68.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.2 | 350.4 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 83.3 | 358.7 | 6.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 70.0 | 75.8 | 70.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 76.1 | 81.8 | 76.1 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 70.4 | 76.3 | 70.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 76.6 | 82.3 | 76.6 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 64.2 | 356.9 | 4.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 70.3 | 455.3 | 3.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 68.3 | 366.6 | 4.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 75.6 | 470.8 | 4.2 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 105.2 | 107.7 | 105.2 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 117.7 | 120.1 | 117.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.7 | 119.3 | 116.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.0 | 133.5 | 131.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 119.2 | 64: 159.1 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 117.1 | 32: 139.2 | 22.1 | 20 | 1.1 |
| RoadRunner worker (warm, pipe) | on | 12: 394.9 | 32: 862.8 | 467.9 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 147.9 | 8: 157.6 | 9.7 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 93.3 | 64: 126.5 | 33.2 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.9 | 64: 127.6 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.5 | 32: 114.2 | 29.7 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 70.0 | 16: 76.1 | 6.1 | 4 | 1.5 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 70.4 | 16: 76.6 | 6.2 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 64.2 | 16: 70.3 | 6.1 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 68.3 | 16: 75.6 | 7.3 | 4 | 1.8 |
| ePHPm per_request (one PHP thread per request) | on | 16: 105.2 | 24: 117.7 | 12.5 | 8 | 1.6 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.7 | 24: 131.0 | 14.3 | 8 | 1.8 |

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
| `volucer-embedded-prefork-cache` | volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) |
| `volucer-embedded-per-request` | volucer embedded PHP, per_request mode (full lifecycle per request) |
| `volucer-embedded-per-request-cache` | volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) |
| `volucer-embedded-prefork-per-request` | volucer embedded NTS prefork, per_request mode |
| `volucer-embedded-prefork-per-request-cache` | volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) |
| `ephpm-per-request` | ePHPm per_request (one PHP thread per request) |
| `ephpm-worker` | ePHPm worker (warm, one boot per worker) |

Rows: `results/matrix-0.10.0-rc.8/full-22-arms/matrix.tsv`. Memory: `results/matrix-0.10.0-rc.8/full-22-arms/memory.tsv`.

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
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 44,350 (43,324–44,778) | 43,553 (42,861–43,844) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 127,204 (122,432–128,637) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,722 (8,591–8,790) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,670 (11,606–11,837) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,601 (11,495–11,751) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45,013 (44,662–45,564) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 54,959 (54,774–55,505) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 53,520 (52,745–54,104) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 56,160 (56,038–57,099) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 124,493 (115,876–129,999) | — | — | 133,330 (129,021–137,344) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,458 (22,442–22,881) | — | — | 25,879 (25,537–26,121) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,725 (18,503–19,048) | 18,800 (18,436–19,116) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11,017 (10,900–11,050) | 10,974 (10,924–11,117) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,604 (54,301–55,465) | 50,110 (49,932–50,518) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 59,440 (54,818–59,679) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 129,825 (127,942–131,135) | — | — | 125,665 (123,566–126,822) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 74,233 (73,438–74,620) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 144,606 (140,973–145,125) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 68,693 (67,602–69,902) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 137,475 (136,034–144,439) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,020 (12,958–13,111) | 13,252 (12,934–13,334) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 61,345 (60,526–61,505) | 60,787 (60,624–61,847) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,802 (12,199–13,088) | 12,934 (12,875–13,231) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 53,662 (53,357–54,056) | 53,455 (52,825–54,690) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,162 (13,043–13,220) | 13,504 (13,418–13,596) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 64,475 (64,169–65,875) | 64,301 (62,740–65,599) | — | — |

### rps at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 43,217 (43,088–44,123) | 45,239 (44,929–46,033) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 133,896 (129,760–136,687) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,777 (8,639–8,839) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,649 (11,633–11,723) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,503 (11,367–11,828) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,717 (44,304–45,258) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 56,194 (55,803–56,364) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,993 (55,775–56,885) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 61,483 (51,018–62,481) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 164,026 (156,271–166,161) | — | — | 165,990 (160,205–171,245) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,708 (22,539–22,780) | — | — | 25,255 (25,097–25,332) | — |
| FrankenPHP worker (warm, embedded) | on | — | 18,841 (18,768–18,964) | 19,017 (18,637–19,302) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11,015 (10,913–11,179) | 11,024 (11,005–11,093) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 55,330 (55,086–55,612) | 53,569 (53,177–53,795) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 67,782 (65,195–68,212) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 143,525 (139,008–148,869) | — | — | 136,624 (132,877–140,923) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 81,263 (80,273–82,040) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 180,373 (175,787–188,084) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 74,319 (72,977–75,164) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 182,765 (179,044–187,946) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,118 (13,030–13,242) | 13,181 (12,998–13,358) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 61,253 (59,985–61,454) | 61,312 (60,538–61,825) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,952 (12,852–13,047) | 13,039 (12,976–13,231) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 59,397 (58,186–59,905) | 59,190 (57,569–59,290) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,215 (13,007–13,417) | 13,775 (13,558–13,799) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,566 (72,535–74,388) | 74,571 (73,618–75,487) | — | — |

### rps at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,795 (41,963–43,174) | 44,428 (43,968–44,979) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 133,362 (129,779–134,262) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,675 (8,661–8,692) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,528 (11,481–11,602) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,465 (11,218–11,612) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,743 (44,305–45,200) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,336 (55,294–56,321) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 56,264 (55,743–56,767) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 64,009 (63,743–66,146) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 179,885 (172,412–185,127) | — | — | 178,127 (176,555–180,186) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 22,927 (22,798–23,336) | — | — | 25,658 (25,416–25,905) | — |
| FrankenPHP worker (warm, embedded) | on | — | 19,212 (18,594–19,583) | 18,780 (18,675–19,061) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10,930 (10,784–11,074) | 11,024 (10,885–11,080) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 54,747 (53,962–55,247) | 54,967 (54,116–55,277) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 70,905 (68,947–71,788) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 142,893 (138,542–148,146) | — | — | 137,830 (136,255–143,418) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 86,441 (85,705–87,571) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 201,448 (187,553–206,669) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 74,552 (73,756–77,067) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 215,418 (213,051–219,088) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,169 (13,054–13,250) | 13,236 (13,027–13,284) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 61,047 (60,180–61,327) | 61,639 (61,357–62,453) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,953 (12,797–13,001) | 13,015 (12,848–13,177) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 60,792 (59,754–61,547) | 61,098 (59,938–61,465) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,209 (12,922–13,352) | 13,654 (13,542–13,765) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 74,150 (73,175–74,756) | 75,380 (75,053–76,827) | — | — |

### rps at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 42,823 (41,712–43,650) | 43,823 (43,789–44,741) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 132,476 (130,564–134,663) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 8,580 (8,492–8,711) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 11,553 (11,357–11,673) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 11,356 (11,292–11,426) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 44,563 (44,041–45,034) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 55,190 (54,937–55,704) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 55,770 (55,520–56,263) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 66,694 (66,203–66,876) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 182,008 (173,973–185,477) | — | — | 173,410 (169,657–175,602) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 23,180 (23,072–23,430) | — | — | 25,969 (25,449–26,321) | — |
| FrankenPHP worker (warm, embedded) | on | — | 19,233 (18,815–19,567) | 18,909 (18,448–19,179) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 11,011 (10,770–11,100) | 10,951 (10,918–11,097) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 53,640 (53,313–54,048) | 54,338 (53,927–55,036) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 71,050 (70,397–71,471) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 141,942 (137,057–146,578) | — | — | 141,622 (131,073–145,573) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 88,771 (88,051–89,027) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 208,602 (191,423–220,244) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 77,067 (75,946–77,735) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 226,896 (224,397–231,508) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 13,902 (13,668–14,149) | 14,088 (14,019–14,284) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 65,488 (64,503–66,081) | 66,054 (65,581–66,638) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 12,860 (12,800–12,956) | 13,029 (12,799–13,125) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 61,153 (59,905–61,518) | 60,982 (60,427–61,827) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13,221 (12,873–13,305) | 13,657 (13,602–13,751) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 73,916 (72,459–74,763) | 75,046 (74,143–75,907) | — | — |

## Headline readings

### Best configuration per arm

| arm | rps | workers | children | opcache | concurrency |
|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | 45,239 | 64 | — | on | 128 |
| volucer attach + HTTP cache (disk, hit/origin mix) | 133,896 | 12 | — | on | 128 |
| volucer spawn_cgi children (cold, unix) | 8,777 | 1 | 12 | on | 128 |
| volucer spawn_cgi children (cold, unix) | 11,670 | 1 | 32 | on | 64 |
| volucer spawn_cgi children (cold, unix) | 11,601 | 1 | 64 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 45,013 | 1 | 12 | on | 64 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 56,194 | 1 | 32 | on | 128 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) | 56,264 | 1 | 64 | on | 256 |
| volucer upstream -> Swoole BASE (warm origin) | 66,694 | 12 | — | on | 384 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | 182,008 | 12 | — | on | 384 |
| RoadRunner worker (warm, pipe) | 25,969 | 32 | — | on | 384 |
| FrankenPHP worker (warm, embedded) | 19,233 | 4 | — | on | 384 |
| nginx + php-fpm (cold, unix) | 11,024 | 64 | — | on | 128 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | 55,330 | 32 | — | on | 128 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | 71,050 | 12 | — | on | 384 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | 143,525 | 12 | — | on | 128 |
| volucer embedded PHP (no hop, lanes) | 88,771 | 12 | — | on | 384 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | 208,602 | 8 | — | on | 384 |
| volucer embedded NTS prefork (no hop, forked workers) | 77,067 | 10 | — | on | 384 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | 226,896 | 10 | — | on | 384 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | 14,088 | 16 | — | on | 384 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | 66,054 | 16 | — | on | 384 |
| volucer embedded NTS prefork, per_request mode | 13,039 | 16 | — | on | 128 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | 61,153 | 12 | — | on | 384 |
| ePHPm per_request (one PHP thread per request) | 13,775 | 24 | — | on | 128 |
| ePHPm worker (warm, one boot per worker) | 75,380 | 24 | — | on | 256 |

### Does another worker help? (concurrency 384, opcache on)

| arm | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 | peak | change from w=1 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | — | — | — | — | — | — | — | 42,823 | 43,823 | w=64 | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | — | — | — | — | 182,008 | — | — | 173,410 | — | w=12 | — |
| RoadRunner worker (warm, pipe) | — | — | — | — | 23,180 | — | — | 25,969 | — | w=32 | — |
| FrankenPHP worker (warm, embedded) | — | 19,233 | 18,909 | — | — | — | — | — | — | w=4 | — |
| nginx + php-fpm (cold, unix) | — | — | — | — | — | — | — | 11,011 | 10,951 | w=32 | — |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | — | — | — | — | — | — | — | 53,640 | 54,338 | w=64 | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | — | — | — | — | 141,942 | — | — | 141,622 | — | w=12 | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | — | — | — | — | 13,902 | 14,088 | — | — | — | w=16 | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | — | — | — | — | 65,488 | 66,054 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request mode | — | — | — | — | 12,860 | 13,029 | — | — | — | w=16 | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | — | — | — | — | 61,153 | 60,982 | — | — | — | w=12 | — |
| ePHPm per_request (one PHP thread per request) | — | — | — | — | — | 13,221 | 13,657 | — | — | w=24 | — |
| ePHPm worker (warm, one boot per worker) | — | — | — | — | — | 73,916 | 75,046 | — | — | w=24 | — |

## Latency, p50 (ms)

### p50 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 1.260 (1.250–1.290) | 1.300 (1.300–1.330) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.381 (0.363–0.403) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 6.750 (6.730–6.870) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 4.880 (4.810–4.910) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 5.120 (5.050–5.160) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 0.520 (0.497–0.543) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 0.890 (0.723–1.000) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 0.940 (0.860–0.960) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 0.950 (0.940–0.970) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.338 (0.312–0.383) | — | — | 0.341 (0.334–0.358) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 2.580 (2.530–2.590) | — | — | 2.140 (2.110–2.170) | — |
| FrankenPHP worker (warm, embedded) | on | — | 3.150 (3.090–3.170) | 3.080 (3.020–3.140) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 5.260 (5.250–5.340) | 5.180 (5.110–5.230) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 0.626 (0.579–0.760) | 0.746 (0.682–0.814) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 0.836 (0.823–0.890) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.381 (0.378–0.392) | — | — | 0.398 (0.395–0.411) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 0.690 (0.683–0.695) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.355 (0.354–0.365) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 0.813 (0.784–0.829) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.342 (0.329–0.351) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 4.420 (4.420–4.450) | 4.170 (4.150–4.270) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.364 (0.335–0.396) | 0.356 (0.349–0.365) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 4.650 (4.290–4.830) | 4.030 (3.860–4.540) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.250 (1.240–1.260) | 1.240 (1.220–1.270) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 4.290 (4.260–4.340) | 3.930 (3.910–3.970) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 0.817 (0.796–0.819) | 0.787 (0.764–0.811) | — | — |

### p50 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 2.540 (2.490–2.550) | 2.480 (2.420–2.510) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.528 (0.484–0.541) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 13.610 (13.520–13.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 10.100 (10.020–10.130) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.480 (9.220–9.530) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1.230 (1.220–1.250) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1.370 (1.340–1.370) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1.500 (1.430–1.600) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 1.740 (1.620–2.350) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.510 (0.485–0.568) | — | — | 0.548 (0.514–0.587) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 5.160 (5.150–5.210) | — | — | 4.480 (4.460–4.490) | — |
| FrankenPHP worker (warm, embedded) | on | — | 6.290 (6.260–6.320) | 6.160 (6.050–6.280) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 10.690 (10.570–10.840) | 10.590 (10.480–10.630) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 1.380 (1.350–1.410) | 1.670 (1.620–1.750) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 1.400 (1.350–1.430) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 0.719 (0.691–0.748) | — | — | 0.763 (0.733–0.787) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 1.290 (1.270–1.300) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 0.595 (0.564–0.620) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 1.470 (1.440–1.500) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.507 (0.485–0.524) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 9.000 (8.910–9.030) | 8.750 (8.630–8.880) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.542 (0.494–0.565) | 0.587 (0.566–0.603) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 9.350 (8.780–9.860) | 7.980 (7.840–8.330) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 1.780 (1.770–2.050) | 1.700 (1.680–1.730) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 8.810 (8.690–8.980) | 8.220 (8.170–8.340) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 1.500 (1.480–1.510) | 1.410 (1.400–1.430) | — | — |

### p50 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 5.810 (5.750–5.920) | 5.180 (5.120–5.240) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.741 (0.712–0.780) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 29.000 (28.820–29.150) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 21.700 (21.550–21.770) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 21.640 (21.290–22.070) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 2.350 (2.250–2.470) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 2.510 (2.470–2.540) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 3.720 (3.700–3.800) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.650 (3.360–3.880) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.090 (0.930–1.110) | — | — | 1.110 (1.080–1.130) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 10.900 (10.680–10.960) | — | — | 9.530 (9.430–9.620) | — |
| FrankenPHP worker (warm, embedded) | on | — | 13.050 (12.770–13.510) | 13.210 (13.050–13.310) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 22.940 (22.560–23.160) | 22.580 (22.410–22.850) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 2.830 (2.780–3.190) | 4.390 (4.340–4.480) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.250 (3.050–3.440) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.550 (1.490–1.610) | — | — | 1.620 (1.550–1.640) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.680 (2.640–2.710) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.160 (1.100–1.260) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 3.160 (3.080–3.190) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 0.836 (0.823–0.860) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 19.020 (18.820–19.190) | 18.720 (18.670–19.010) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.060 (2.970–3.110) | 2.960 (2.850–3.010) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 19.910 (19.040–20.050) | 17.620 (16.500–18.220) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 3.990 (3.970–4.020) | 3.880 (3.830–3.950) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 18.840 (18.630–19.250) | 17.930 (17.810–18.130) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.250 (3.230–3.290) | 3.110 (3.060–3.120) | — | — |

### p50 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 8.930 (8.790–9.190) | 8.420 (8.240–8.430) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 0.920 (0.890–0.950) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 44.660 (44.240–45.310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 33.150 (32.790–33.590) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 33.550 (33.170–33.670) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 9.010 (8.860–9.190) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 4.010 (3.990–4.090) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 5.640 (5.590–5.800) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 5.490 (5.360–5.770) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.640 (1.620–1.830) | — | — | 1.800 (1.760–1.870) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 16.500 (16.320–16.570) | — | — | 14.530 (14.370–14.850) | — |
| FrankenPHP worker (warm, embedded) | on | — | 19.950 (19.530–20.350) | 20.150 (19.820–20.550) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 34.680 (34.480–35.500) | 34.710 (34.340–34.850) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 4.340 (4.260–4.530) | 5.950 (5.880–6.020) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 5.460 (5.410–5.510) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.390 (2.320–2.490) | — | — | 2.410 (2.330–2.620) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 3.960 (3.900–4.040) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.700 (1.570–1.870) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.630 (4.540–4.710) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.220 (1.190–1.270) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 26.250 (25.930–26.660) | 25.980 (25.590–26.090) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 4.400 (4.320–4.450) | 4.320 (4.300–4.330) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 29.540 (28.990–29.920) | 24.990 (24.190–26.630) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 6.050 (6.030–6.240) | 5.760 (5.680–5.820) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 28.730 (28.610–29.630) | 27.630 (27.440–27.720) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 5.050 (5.000–5.130) | 4.870 (4.820–4.930) | — | — |

## Latency, p99 (ms)

### p99 at concurrency 64

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 3.090 (3.000–3.250) | 2.840 (2.750–2.920) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 1.760 (1.620–1.810) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 22.600 (22.320–23.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 12.700 (12.600–13.310) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 9.430 (9.360–10.320) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 17.220 (16.980–18.690) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 6.550 (6.510–6.750) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 7.060 (6.950–7.200) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 3.210 (2.880–3.380) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 3.250 (1.730–5.630) | — | — | 1.890 (1.680–2.400) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 4.080 (4.000–4.100) | — | — | 5.780 (5.740–5.900) | — |
| FrankenPHP worker (warm, embedded) | on | — | 4.530 (4.460–4.560) | 5.160 (5.030–5.240) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 8.350 (8.180–8.490) | 10.610 (10.560–10.770) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 6.300 (6.080–6.740) | 7.930 (7.790–8.680) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 3.910 (3.850–4.200) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 1.330 (1.320–1.500) | — | — | 1.340 (1.300–1.420) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 2.730 (2.620–2.920) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.140 (1.110–1.190) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 2.320 (2.200–2.580) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 1.630 (1.530–1.670) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 7.430 (7.350–7.620) | 9.360 (9.260–9.620) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.520 (6.470–6.590) | 7.610 (7.550–7.800) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 8.670 (8.220–10.330) | 12.620 (11.560–14.830) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 3.970 (3.910–4.110) | 4.750 (4.590–5.170) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 9.260 (9.150–9.470) | 10.870 (10.800–11.020) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 3.010 (2.920–3.020) | 3.240 (3.200–3.270) | — | — |

### p99 at concurrency 128

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 11.320 (10.870–11.550) | 6.300 (6.210–6.660) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 11.750 (11.280–11.880) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 49.690 (49.670–50.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 37.300 (36.710–37.940) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 32.140 (31.030–32.460) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 45.480 (44.840–46.520) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 30.330 (30.050–30.660) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 14.340 (13.910–14.980) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 7.070 (5.490–10.260) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 6.110 (3.120–8.840) | — | — | 4.200 (3.660–5.780) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 7.160 (7.070–7.210) | — | — | 9.730 (9.680–9.840) | — |
| FrankenPHP worker (warm, embedded) | on | — | 8.110 (8.000–8.180) | 8.820 (8.630–8.900) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 13.980 (13.600–15.020) | 17.730 (16.280–19.200) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 12.890 (12.800–12.960) | 12.400 (11.680–12.480) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 6.270 (6.260–6.380) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 2.060 (2.030–2.130) | — | — | 2.140 (2.100–2.210) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 4.220 (4.200–4.290) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 1.690 (1.570–1.750) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 4.350 (4.090–4.520) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 3.140 (2.940–3.270) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 12.100 (11.930–12.380) | 13.840 (13.640–14.010) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 12.840 (12.820–13.230) | 13.530 (13.490–13.660) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 15.440 (13.800–16.730) | 25.060 (22.140–25.120) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 5.910 (5.720–6.120) | 8.440 (8.200–8.820) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 13.840 (13.710–14.220) | 15.670 (15.470–15.880) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 4.250 (4.120–4.250) | 4.850 (4.760–4.920) | — | — |

### p99 at concurrency 256

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 30.380 (30.070–30.620) | 21.660 (21.270–22.400) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 41.370 (40.870–41.690) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 112.110 (110.930–112.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 94.520 (93.980–96.280) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 102.140 (99.900–106.640) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 106.700 (104.930–108.210) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 100.550 (99.260–105.270) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 67.020 (66.060–71.000) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 13.260 (11.850–15.660) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 7.660 (6.180–14.330) | — | — | 7.090 (6.460–7.440) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 13.200 (13.070–13.250) | — | — | 13.720 (13.630–13.930) | — |
| FrankenPHP worker (warm, embedded) | on | — | 15.490 (15.190–15.780) | 16.570 (16.220–16.760) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 26.380 (25.860–27.020) | 28.910 (28.410–30.070) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 28.600 (28.490–28.820) | 19.710 (18.710–20.640) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 10.960 (10.380–12.040) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 4.120 (4.030–4.660) | — | — | 4.260 (4.130–4.340) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 6.380 (6.270–6.390) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 2.990 (2.700–3.050) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 7.700 (7.620–7.820) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 7.710 (7.110–8.900) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 22.320 (22.220–22.610) | 24.080 (23.740–24.270) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 27.260 (27.180–27.720) | 27.510 (27.190–27.610) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 28.840 (26.750–29.550) | 44.860 (40.450–47.370) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 9.740 (9.230–11.350) | 13.830 (13.130–16.300) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 24.240 (23.640–24.400) | 25.770 (25.060–26.150) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 6.240 (6.110–6.380) | 7.110 (7.040–7.300) | — | — |

### p99 at concurrency 384

| arm | opcache | w=1 | w=4 | w=8 | w=10 | w=12 | w=16 | w=24 | w=32 | w=64 |
|---|---|---|---|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | — | — | — | — | — | — | — | 48.900 (48.090–50.500) | 39.850 (39.050–40.580) |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 71.310 (69.510–73.450) | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 174.730 (172.400–176.760) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 152.040 (150.040–153.360) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 178.550 (175.500–184.810) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 167.790 (166.980–168.080) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 172.510 (169.600–174.510) | — | — | — | — | — | — | — | — |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 142.500 (136.030–151.370) | — | — | — | — | — | — | — | — |
| volucer upstream -> Swoole BASE (warm origin) | on | — | — | — | — | 18.560 (14.990–20.770) | — | — | — | — |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 9.350 (8.640–11.470) | — | — | 8.560 (8.180–9.270) | — |
| RoadRunner worker (warm, pipe) | on | — | — | — | — | 19.160 (18.840–19.230) | — | — | 18.950 (18.800–19.470) | — |
| FrankenPHP worker (warm, embedded) | on | — | 22.600 (22.420–23.380) | 24.120 (23.960–24.900) | — | — | — | — | — | — |
| nginx + php-fpm (cold, unix) | on | — | — | — | — | — | — | — | 38.410 (38.050–39.170) | 41.110 (39.680–41.690) |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | — | — | — | — | — | — | — | 45.500 (45.340–45.610) | 34.030 (33.630–35.710) |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | — | — | — | — | 15.790 (14.790–16.960) | — | — | — | — |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | — | — | — | — | 6.380 (6.090–6.990) | — | — | 6.280 (5.910–6.990) | — |
| volucer embedded PHP (no hop, lanes) | on | — | — | — | — | 9.350 (9.140–10.040) | — | — | — | — |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | — | — | 5.700 (5.070–6.370) | — | — | — | — | — | — |
| volucer embedded NTS prefork (no hop, forked workers) | on | — | — | — | 10.550 (10.360–10.900) | — | — | — | — | — |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | 10.520 (10.200–10.890) | — | — | — | — | — |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | — | — | — | — | 48.440 (47.370–55.920) | 47.530 (46.670–49.470) | — | — | — |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | — | — | — | — | 34.390 (33.850–35.080) | 34.420 (34.090–34.560) | — | — | — |
| volucer embedded NTS prefork, per_request mode | on | — | — | — | — | 40.740 (39.700–43.880) | 61.030 (54.950–67.330) | — | — | — |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | — | — | — | — | 13.190 (12.420–14.410) | 18.430 (18.260–19.380) | — | — | — |
| ePHPm per_request (one PHP thread per request) | on | — | — | — | — | — | 34.130 (33.950–35.060) | 35.290 (34.970–36.810) | — | — |
| ePHPm worker (warm, one boot per worker) | on | — | — | — | — | — | 8.260 (7.930–8.680) | 9.270 (9.110–9.490) | — | — |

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
| FrankenPHP worker (warm, embedded) (w=4) | 18,800 | 19,017 | 18,780 | 18,909 |
| volucer embedded PHP (no hop, lanes) (w=12) | 74,233 | 81,263 | 86,441 | 88,771 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) (w=8) | 144,606 | 180,373 | 201,448 | 208,602 |
| volucer embedded PHP, per_request mode (full lifecycle per request) (w=12) | 13,252 | 13,181 | 13,236 | 14,088 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) (w=12) | 60,787 | 61,312 | 61,639 | 66,054 |
| ePHPm per_request (one PHP thread per request) (w=16) | 13,504 | 13,775 | 13,654 | 13,657 |
| ePHPm worker (warm, one boot per worker) (w=16) | 64,301 | 74,571 | 75,380 | 75,046 |

**12 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer embedded NTS prefork (no hop, forked workers) (w=10) | 68,693 | 74,319 | 74,552 | 77,067 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) (w=10) | 137,475 | 182,765 | 215,418 | 226,896 |

**14 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach + HTTP cache (disk, hit/origin mix) (w=12) | 127,204 | 133,896 | 133,362 | 132,476 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=12) | 8,722 | 8,777 | 8,675 | 8,580 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=12) | 45,013 | 44,717 | 44,743 | 44,563 |
| volucer upstream -> Swoole BASE (warm origin) (w=12) | 56,160 | 61,483 | 64,009 | 66,694 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=12) | 124,493 | 164,026 | 179,885 | 182,008 |
| volucer embedded NTS prefork, per_request mode (w=12) | 12,802 | 12,952 | 12,953 | 12,860 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=12) | 53,662 | 59,397 | 60,792 | 61,153 |

**18 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx -> Swoole BASE (warm origin, HTTP proxy) (w=12) | 59,440 | 67,782 | 70,905 | 71,050 |
| volucer embedded NTS prefork, per_request mode (w=16) | 12,934 | 13,039 | 13,015 | 13,029 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) (w=16) | 53,455 | 59,190 | 61,098 | 60,982 |

**34 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=32) | 44,350 | 43,217 | 42,795 | 42,823 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=32) | 11,670 | 11,649 | 11,528 | 11,553 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=32) | 54,959 | 56,194 | 55,336 | 55,190 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) (w=32) | 133,330 | 165,990 | 178,127 | 173,410 |

**39 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| nginx fastcgi_cache + php-fpm (hit/origin mix) (w=32) | 54,604 | 55,330 | 54,747 | 53,640 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) (w=32) | 125,665 | 136,624 | 137,830 | 141,622 |

**66 PHP processes**

| arm (config) | c=64 | c=128 | c=256 | c=384 |
|---|---|---|---|---|
| volucer attach (warm, unix relay) (w=64) | 43,553 | 45,239 | 44,428 | 43,823 |
| volucer spawn_cgi children (cold, unix) (w=1 ch=64) | 11,601 | 11,503 | 11,465 | 11,356 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix) (w=1 ch=64) | 53,520 | 55,993 | 56,264 | 55,770 |

## Memory

### Memory, boot (before any request)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 95.9 | 828.2 | 2.8 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 119.5 | 1,466.9 | 1.8 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 70.9 | 325.9 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 71.9 | 432.2 | 5.1 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 73.2 | 679.4 | 2.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 76.4 | 1,084.1 | 1.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 59.3 | 241.0 | 4.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 60.7 | 490.0 | 1.8 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 63.5 | 890.5 | 1.0 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 85.0 | 427.7 | 6.1 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 82.0 | 393.7 | 5.9 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 99.7 | 852.9 | 2.9 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 372.2 | 808.7 | 28.6 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 843.8 | 2,066.9 | 25.6 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 118.9 | 119.0 | 118.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 129.4 | 129.4 | 129.4 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 88.2 | 1,061.3 | 2.3 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 120.0 | 2,040.9 | 1.7 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 40 | 86.4 | 1,037.1 | 2.2 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 72 | 101.6 | 1,734.9 | 1.4 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 81.2 | 455.4 | 4.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 20 | 80.6 | 448.7 | 4.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 40 | 99.7 | 917.1 | 2.5 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 65.1 | 70.7 | 65.1 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 51.6 | 57.3 | 51.6 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 63.6 | 332.2 | 5.3 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 62.2 | 326.2 | 5.2 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 55.1 | 60.7 | 55.1 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 60.8 | 66.4 | 60.8 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 46.6 | 52.5 | 46.6 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 48.8 | 54.5 | 48.8 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 51.4 | 343.1 | 3.7 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 56.3 | 433.1 | 3.1 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 56.3 | 352.2 | 4.0 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 62.3 | 443.4 | 3.5 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 85.4 | 87.9 | 85.4 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 92.7 | 95.2 | 92.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 95.2 | 97.7 | 95.2 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 108.1 | 110.6 | 108.1 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 95.9 | 64: 119.5 | 23.6 | 32 | 0.7 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 82.0 | 32: 99.7 | 17.7 | 20 | 0.9 |
| RoadRunner worker (warm, pipe) | on | 12: 372.2 | 32: 843.8 | 471.6 | 20 | 23.6 |
| FrankenPHP worker (warm, embedded) | on | 4: 118.9 | 8: 129.4 | 10.5 | 4 | 2.6 |
| nginx + php-fpm (cold, unix) | on | 32: 88.2 | 64: 120.0 | 31.8 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 86.4 | 64: 101.6 | 15.2 | 32 | 0.5 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 80.6 | 32: 99.7 | 19.1 | 20 | 1.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 55.1 | 16: 60.8 | 5.7 | 4 | 1.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 46.6 | 16: 48.8 | 2.2 | 4 | 0.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 51.4 | 16: 56.3 | 4.9 | 4 | 1.2 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 56.3 | 16: 62.3 | 6.0 | 4 | 1.5 |
| ePHPm per_request (one PHP thread per request) | on | 16: 85.4 | 24: 92.7 | 7.3 | 8 | 0.9 |
| ePHPm worker (warm, one boot per worker) | on | 16: 95.2 | 24: 108.1 | 12.9 | 8 | 1.6 |

### Memory, after load (peak concurrency)

| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32 | 34 | 119.2 | 1,008.0 | 3.5 |
| volucer attach (warm, unix relay) | on | 64 | 66 | 159.1 | 1,916.1 | 2.4 |
| volucer attach + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 93.9 | 438.5 | 6.7 |
| volucer spawn_cgi children (cold, unix), ch=12 | on | 1 | 14 | 86.6 | 447.8 | 6.2 |
| volucer spawn_cgi children (cold, unix), ch=32 | on | 1 | 34 | 107.3 | 1,038.6 | 3.2 |
| volucer spawn_cgi children (cold, unix), ch=64 | on | 1 | 66 | 138.5 | 1,996.9 | 2.1 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=12 | on | 1 | 14 | 87.4 | 446.8 | 6.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=32 | on | 1 | 34 | 107.2 | 1,043.2 | 3.2 |
| volucer spawn_cgi children + HTTP cache (disk, hit/origin mix), ch=64 | on | 1 | 66 | 137.6 | 1,995.5 | 2.1 |
| volucer upstream -> Swoole BASE (warm origin) | on | 12 | 14 | 125.9 | 498.4 | 9.0 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12 | 14 | 117.1 | 493.4 | 8.4 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 32 | 34 | 139.2 | 1,063.8 | 4.1 |
| RoadRunner worker (warm, pipe) | on | 12 | 13 | 394.9 | 829.3 | 30.4 |
| RoadRunner worker (warm, pipe) | on | 32 | 33 | 862.8 | 2,085.5 | 26.1 |
| FrankenPHP worker (warm, embedded) | on | 4 | 1 | 147.9 | 147.9 | 147.9 |
| FrankenPHP worker (warm, embedded) | on | 8 | 1 | 157.6 | 157.6 | 157.6 |
| nginx + php-fpm (cold, unix) | on | 32 | 38 | 93.3 | 1,067.2 | 2.5 |
| nginx + php-fpm (cold, unix) | on | 64 | 70 | 126.5 | 2,049.1 | 1.8 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32 | 39 | 95.9 | 1,075.6 | 2.5 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 64 | 71 | 127.6 | 2,046.7 | 1.8 |
| nginx -> Swoole BASE (warm origin, HTTP proxy) | on | 12 | 18 | 88.8 | 482.8 | 4.9 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12 | 19 | 84.5 | 478.2 | 4.4 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 32 | 39 | 114.2 | 1,076.6 | 2.9 |
| volucer embedded PHP (no hop, lanes) | on | 12 | 1 | 83.2 | 88.8 | 83.2 |
| volucer embedded PHP + HTTP cache (disk, hit/origin mix) | on | 8 | 1 | 68.7 | 74.5 | 68.7 |
| volucer embedded NTS prefork (no hop, forked workers) | on | 10 | 12 | 80.2 | 350.4 | 6.7 |
| volucer embedded NTS prefork + HTTP cache (per worker, disk, hit/origin mix) | on | 10 | 12 | 83.3 | 358.7 | 6.9 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12 | 1 | 70.0 | 75.8 | 70.0 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 16 | 1 | 76.1 | 81.8 | 76.1 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12 | 1 | 70.4 | 76.3 | 70.4 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 16 | 1 | 76.6 | 82.3 | 76.6 |
| volucer embedded NTS prefork, per_request mode | on | 12 | 14 | 64.2 | 356.9 | 4.6 |
| volucer embedded NTS prefork, per_request mode | on | 16 | 18 | 70.3 | 455.3 | 3.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12 | 14 | 68.3 | 366.6 | 4.9 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 16 | 18 | 75.6 | 470.8 | 4.2 |
| ePHPm per_request (one PHP thread per request) | on | 16 | 1 | 105.2 | 107.7 | 105.2 |
| ePHPm per_request (one PHP thread per request) | on | 24 | 1 | 117.7 | 120.1 | 117.7 |
| ePHPm worker (warm, one boot per worker) | on | 16 | 1 | 116.7 | 119.3 | 116.7 |
| ePHPm worker (warm, one boot per worker) | on | 24 | 1 | 131.0 | 133.5 | 131.0 |

### Marginal PSS per worker

| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |
|---|---|---|---|---|---|---|
| volucer attach (warm, unix relay) | on | 32: 119.2 | 64: 159.1 | 39.9 | 32 | 1.2 |
| volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix) | on | 12: 117.1 | 32: 139.2 | 22.1 | 20 | 1.1 |
| RoadRunner worker (warm, pipe) | on | 12: 394.9 | 32: 862.8 | 467.9 | 20 | 23.4 |
| FrankenPHP worker (warm, embedded) | on | 4: 147.9 | 8: 157.6 | 9.7 | 4 | 2.4 |
| nginx + php-fpm (cold, unix) | on | 32: 93.3 | 64: 126.5 | 33.2 | 32 | 1.0 |
| nginx fastcgi_cache + php-fpm (hit/origin mix) | on | 32: 95.9 | 64: 127.6 | 31.7 | 32 | 1.0 |
| nginx proxy_cache -> Swoole BASE (hit/origin mix) | on | 12: 84.5 | 32: 114.2 | 29.7 | 20 | 1.5 |
| volucer embedded PHP, per_request mode (full lifecycle per request) | on | 12: 70.0 | 16: 76.1 | 6.1 | 4 | 1.5 |
| volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix) | on | 12: 70.4 | 16: 76.6 | 6.2 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request mode | on | 12: 64.2 | 16: 70.3 | 6.1 | 4 | 1.5 |
| volucer embedded NTS prefork, per_request + HTTP cache (per worker, disk, hit/origin mix) | on | 12: 68.3 | 16: 75.6 | 7.3 | 4 | 1.8 |
| ePHPm per_request (one PHP thread per request) | on | 16: 105.2 | 24: 117.7 | 12.5 | 8 | 1.6 |
| ePHPm worker (warm, one boot per worker) | on | 16: 116.7 | 24: 131.0 | 14.3 | 8 | 1.8 |

## Integrity checks

No failed cells and no dropped responses in any measured cell.


