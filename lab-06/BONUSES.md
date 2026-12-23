# Lab 6 · bonuses, with what each one measured

All six were run on a laptop (Docker Desktop, 22 December 2026). The course
server refuses this account (`403 … not on the roster`), so none of this comes
from the course platform. Every figure below is **LOCAL** and says so. Raw
outputs are kept outside the repository. The three screenshots are in
`lab-06/evidence/`; I checked them, and they contain no credentials.

The local setup is the lab-5 stack (edge, integration and prod, two copies
each) with this branch's image, applied by the same Terraform roots. In front
of it are `lab-06/obs/` (VictoriaMetrics v1.157.0, Grafana 11.4.0, vmalert
v1.157.0) and, for bonus 5, a local Caddy 2.8.4. Traffic is `lab-06/obs/load.py`:
one visitor a second per environment.

---

## 1 · The whole platform, run myself

`lab-06/obs/compose.stack.yaml` is an overlay on the given `compose.yaml`. It
changes four things:

- the scrape config: four targets, the course's labels, `/<env>/metrics/<copy>`;
- every port bound to `127.0.0.1`;
- the Grafana dashboard provisioned from a file (`obs/dashboards/catshop.json`),
  like the datasource, so nobody has to click it together;
- vmalert, added for bonus 2.

The dashboard is built from my own metric names, and every panel sums over
`copy`:

| row | panels |
|---|---|
| top | targets delivering samples (want 4) · error ratio · p95 · requests/s |
| traffic and errors | requests/s by environment · 5xx and 4xx ratio by environment |
| latency and routes | p95 / p50 / mean · requests/s by route and status |
| copies | requests/s per copy (is the balancer even?) · resident memory per copy |
| my own question | `/cats` pages per visit, integration against prod |

Screenshots: `evidence/bonus1-grafana-dashboard-LOCAL.png` (steady traffic) and
`evidence/bonus1-grafana-dashboard-burst-LOCAL.png` (the error burst of bonus 2: the
integration error ratio tile is red at 9.95 %).

**What a dashboard is that vmui is not.** vmui answers the question I am holding
right now. The dashboard has to answer it next week, for someone who did not
write the queries. That forced three decisions I never make in vmui:

- probes are left out of every rate;
- 4xx and 5xx are separate lines, because only one of them is my fault;
- the top-left tile is `scrape_samples_scraped > 0` counted against 4, not
  `up`. It is the first thing to read, because every other panel is only true
  if it says 4.

## 2 · An alert that actually fires

`lab-06/alerts.yml`, evaluated by the local vmalert every 15 s:

| alert | expression, in words | `for` | who |
|---|---|---|---|
| `CatshopErrorRatioHigh` | 5xx ÷ non-probe requests over 5 min > 5 %, and the environment has real traffic | 2m | **page**: a human, now |
| `CatshopTargetDeliversNothing` | `scrape_samples_scraped == 0 or up == 0` | 2m | ticket |
| `CatshopSlow` | p95 > 250 ms | 10m | ticket |
| `CatshopTargetIsNotOneProcess` | `changes(process_start_time_seconds[5m]) > 2` (added after bonus 6) | 1m | ticket |

**Made to fire.** At 15:32:00 UTC the load generator switched integration to
one `/boom` (a 500 on purpose) every second visitor. The transitions, polled
from `vmalert /api/v1/rules`:

```
15:32:08  inactive
15:34:50  pending integration 0.0501      <- the 5-minute ratio crosses 5 %
15:36:36  pending integration 0.0810
15:36:47  firing  integration 0.0870      <- for: 2m elapsed
```

```json
{"state":"firing","name":"CatshopErrorRatioHigh","value":"0.09195402",
 "labels":{"alertname":"CatshopErrorRatioHigh","env":"integration","severity":"page","student":"ddanyliuk18"},
 "annotations":{"summary":"integration: 9.195% of requests answered 5xx over 5m"},
 "activeAt":"2026-12-22T15:34:15Z"}
```

vmalert writes the state back as a series. At 15:37:44, `ALERTS{alertname=
"CatshopErrorRatioHigh", alertstate="firing", env="integration", severity="page"} 1`.
Prod never left `inactive`: same load generator, no `/boom` route there.

**What I would page a human for, and what I would not.**

- **Page:** a sustained share of 5xx that users actually see. That means a ratio,
  not a count, with probes left out of the denominator and real traffic
  present. That is the only one of the three where somebody outside is failing
  right now.
- **Ticket, not a page:**
  - **Blindness.** A target delivering nothing means I cannot see, not that
    users are failing; the error alert covers users. At night it can wait.
  - **Slowness under 10 minutes.** Measured locally, p95 sits at 50 to 100 ms
    because of one database write. 250 ms for ten minutes is worth a look
    tomorrow, not a phone call.
- **Never alerting:**
  - **404s.** They are visitors guessing URLs: 31 in five minutes in the
    steady run, with `app_errors_total` unmoved.
  - **A single 500.** `/boom` at one in 25 visitors gives about 0.9 % and
    stays `inactive`, which is the threshold doing its job.
  - **`up == 0` on its own.** That is a deploy restarting a copy. `for: 2m`
    absorbs it.

## 3 · The cardinality mistake, on purpose and measured

**Isolated.** A separate container ran a patched copy of `app.py` (three lines
added, shown below) from the same image, on its own Docker network, scraped by
its own VictoriaMetrics every **30 s**, like the course. The patch never touched
this repository. The container, its VM and the network were deleted after the
measurement. The final `app.py` has no such label: the grader's AST check
passes, and the platform query `count({request_id!=""})` returns nothing.

```diff
+BAD = Counter("app_bad_cardinality_total", "THE MISTAKE: one series per request id", ["request_id"])
 ...
     REQUESTS.labels(route=route, method=method, status=str(status)).inc()
+    BAD.labels(request_id=g.request_id).inc()
```

Traffic was a fixed 2 requests/s to `/cats`, plus the docker healthcheck (one
`/health` every 5 s).

`/api/v1/status/tsdb`, `seriesCountByMetricName`, three readings five minutes apart:

| UTC | `app_bad_cardinality_total` | all series | requests counted | the app's `/metrics` body | app memory |
|---|---|---|---|---|---|
| 15:24:07 | **101** | 142 | 37 | 13.4 KB | 27.8 MiB |
| 15:29:11 | **745** | 786 | 681 | 63.7 KB | 28.4 MiB |
| 15:34:16 | **1 385** | 1 426 | 1 321 | 114.0 KB | 29.4 MiB |

- **One new series per request, in a straight line:** +644 and then +640 in each
  five minutes, which is exactly the +644 and +640 requests counted. That is
  2.1 series a second.
- Everything else stayed flat: 41 series.
- VictoriaMetrics' index on disk was 285 KB for 1 555 series (about 183 bytes
  each). The bounded platform's was 17.6 KB for 189 series.

**At my traffic, per day and per term.** Assumptions, stated so they can be
argued with:

1. The label is on every request, as `request_id` on `app_requests_total` would be.
2. On the course box my real traffic is almost all **probes**. Docker's
   healthcheck asks `/health` every 5 s in each of 4 copies, which is
   0.8 requests/s whether or not anyone visits. Course traffic (QA, the grader,
   me) adds a few hundred requests a day. Course Caddy's own health checks are
   **not known**: PENDING.
3. A "term" from here is about 4 weeks, 28 days, with no restart. A deploy
   restarts the copies, which empties the app's memory, but the series already
   in the platform stay until retention.

| | series a day | over 28 days | index on the platform (183 B/series) |
|---|---|---|---|
| idle, probes only (0.8 req/s) | **69 120** | **1.94 million** | 12.6 MB/day, 355 MB |
| the local load (≈ 8.5 req/s, both envs) | ≈ 734 000 | ≈ 20.6 million | 134 MB/day, 3.8 GB |
| 34 students, idle | 2.35 million | 66 million | 12 GB |

Disk is not where it breaks. Three things break first:

- **My own space breaks first.** Every request id stays in the app's registry
  and is exposed again on every scrape. Measured: about 79 bytes of `/metrics`
  per series and about 1.3 KB of Python memory (+1.6 MiB for ≈ 1 300 series).
  After one idle day that is 17 280 series per copy: a 1.4 MB body every 30 s,
  and about 22 MB more memory per copy, 88 MB a day across four copies, in a
  512 MB space. The application runs out of memory in days, not the platform.
- **Ingestion grows every day without more users.** The bounded app sends 187
  series; at 2 scrapes a minute that is 374 samples a minute. At the end of an
  idle day the same student sends about 138 000 samples a minute, 370 times
  more, for the same traffic.
- **It cannot be undone.** Removing the label does not remove the series
  already in the index; they leave only when retention does.
  `examples/observability/4-cardinality` makes the same point.

## 4 · What a push would have cost

Measured on a throwaway local VM with `-httpAuth`, the `2-pushed` arrangement:

```
1) a stranger writes, no credential                 POST /api/v1/import/prometheus -> 401
2) the same write with the sender's credential      -> 204
3) the same credential, writing as somebody else    -> 204
4) what the platform now believes:
   app_requests_total{student="a-classmate", env="prod", copy="0", route="/cats", status="500"} 999999
   app_requests_total{student="ddanyliuk18", env="prod", copy="0", route="/cats", status="500"} 999999
5) a read without the credential                    -> 401
6) up for a sender: the platform asked nobody       -> 0 series
```

(The password was random and lived only in a shell variable; the VM was
deleted afterwards.)

**Every secret that would exist, where it would live, and what rotating it involves:**

| secret | where it would live | rotation |
|---|---|---|
| a write credential per student, or per environment if `env` is to mean anything | GitHub Environment secrets `integration` and `prod`. From there it goes into `TF_VAR_…`, then **into Terraform state in plain text** (lab 4 measured this for the DB password), then into the sender container's environment, readable by anyone with this space's Docker API | the course issues a new one; I update two Environment secrets; a pipeline run recreates the sender; the platform accepts old and new until the run is green, then the old one is revoked. Every step is mine to forget |
| the platform's list of 34+ credentials and which student each one maps to (vmauth or `-httpAuth`) | the instructor's secret store and the platform's config | the instructor, for every student, every time anyone leaks one |
| a second credential for logs, if logs were shipped too | the same three places again | the same, separately |
| a disk buffer (`-remoteWrite.tmpDataPath`) | inside my 512 MB space | not a secret, but a new thing to size and to lose |

**The one thing that becomes impossible to verify.** *That a series came from
where its labels say.* Line 3 above is the whole problem: anyone holding a valid
credential can write `student="a-classmate"` or `env="prod", copy="0"`. Once
written, it cannot be told apart from real data. A gateway can stamp `student`
from the credential. Nothing can check `env` and `copy`, because only the
sender knows which process it is. With pull, the scraper chose the address and
attached all three labels from the roster, so there was nothing to believe.
Line 6 is the second loss: with no `up`, a crashed sender, a misconfigured one
and one that was never deployed all look the same, namely no data.

## 5 · The scrape you cannot see

A local Caddy 2.8.4 stood in for the course's: `tls internal`,
`handle_path /ddanyliuk18/*`, `reverse_proxy` to the edge with
`health_uri /health`. The edge logs every request as JSON (`log_format
catshop_json`). Here is the same path, `/prod/metrics/0`, from both sides:

```json
{"uri":"/prod/metrics/0","status":200,"remote_addr":"172.19.0.5","x_forwarded_for":"","via":"","x_forwarded_proto":"","user_agent":"vm_promscrape","request_id":"776599f56e1a6ae5c13381c1935c2926"}
{"uri":"/prod/metrics/0","status":403,"remote_addr":"172.19.0.7","x_forwarded_for":"172.19.0.1","via":"","x_forwarded_proto":"https","user_agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) … Edg/131.0","request_id":"b5-browser-1"}
```

The first is the scrape: no `X-Forwarded-For`, answered 200. The second is a
browser through Caddy: `X-Forwarded-For` present, refused 403.

Attempts to make a browser hit look like the scrape, all through Caddy, all 403:

| request | what nginx saw | answer |
|---|---|---|
| `X-Forwarded-For:` (empty) | `x_forwarded_for: 172.19.0.1` | 403 |
| `X-Forwarded-For: 127.0.0.1` | `x_forwarded_for: 172.19.0.1`. Caddy **replaced** it | 403 |
| `Connection: X-Forwarded-For` (hop-by-hop trick) | still `172.19.0.1` | 403 |
| `Via: 1.1 platform` | `via: 1.1 platform`, **passed through as sent** | 403 |
| `/prod/metrics/0/`, `/prod/%6Detrics/0`, `//prod//metrics/0` | | 403 |

**Which field, and why it cannot be forged from outside.** `X-Forwarded-For`.
Caddy writes it on every request it proxies and does not trust a client's value
unless the client is a configured trusted proxy: the forged `127.0.0.1` came out
as the real peer, and an empty one came out filled in. The rule only needs its
*absence*, and absence is the one thing a client cannot send through Caddy.

The other two candidates are weaker for different reasons:

- **`Via`** is a header a client can set, and a proxy only appends to it. Here
  the client's `Via: 1.1 platform` arrived untouched. Worse, Caddy 2.8.4 adds
  no `Via` of its own: the browser line above has `via: ""`. A rule keyed on
  `Via` would have served `/metrics` to the whole internet through this Caddy.
  The course box does add one: its responses carry `Via: 1.1 Caddy` (curl over
  HTTP/1.1, 23 Dec). So the course runs a Caddy that adds it, which makes the
  rule depend on a version and a setting I do not control.
- **`X-Forwarded-Proto`** behaves like `X-Forwarded-For` here: always set, never
  passed through. But it describes the scheme, not the hop. A future
  plain-HTTP front door would set `http`, and anything that sets it for its own
  reasons would close the metrics to the scraper.

The grader's `live` section, run against `https://l6t-caddy:18643/ddanyliuk18`
from a Linux container that trusted the local CA:

```
PASS  live:integration:health  /integration/health answers 200 to anybody, as it should
PASS  live:prod:health  /prod/health answers 200 to anybody, as it should
PASS  live:integration:closed  metrics refused from the internet: /integration/metrics=403 xff/integration/metrics=403 /integration/metrics/0=403 xff/integration/metrics/0=403
PASS  live:prod:closed  metrics refused from the internet: /prod/metrics=403 xff/prod/metrics=403 /prod/metrics/0=403 xff/prod/metrics/0=403
section live  4 pass  0 fail  0 warn
```

**What still leaks.** Three things:

- Anything on the course box that can reach `127.0.0.1:<my port>` is "the
  scraper" as far as nginx can tell. That includes other tenants' processes, if
  the box lets them.
- The platform's own vmui is open with no login, so anyone can read every
  number I expose there anyway.
- Through Caddy, `/ready` (the configuration hash), `/whoami` (container
  hostnames) and `/version` (the digest) are public by design.

## 6 · One target per copy, undone

**Isolated to integration, and undone afterwards.** A patch applied only to a
scratch copy of the Terraform tree changed the environment proxy to
`proxy_pass http://app/metrics` (the balanced pool) for
`env == "integration"`. Prod kept its per-copy routes. Applied at 15:39:30 UTC.
To make the counters uneven, as they are after any restart or a deploy of one
copy, integration's app-1 was restarted at 15:39:34. Traffic was unchanged:
one visitor a second per environment. Scraped every 5 s for **10 minutes 30
seconds**.

**The truth**, read inside each copy with `docker exec`, through no route at all:

```
15:39:44  integration/0  app_requests_total = 3904        15:50:01  = 5394   (+1490 in 617 s = 2.41/s)
15:39:46  integration/1  app_requests_total =   25        15:50:03  = 1531   (+1506 in 617 s = 2.44/s)
                                                                    integration, real: ≈ 4.86 requests/s
```

**What the platform said at 15:50:05:**

```promql
sum by (env) (rate(app_requests_total{student="ddanyliuk18"}[5m]))
```

| | integration (through the balancer) | prod (one target per copy) |
|---|---|---|
| `sum by (env) (rate(app_requests_total[5m]))` | **482.16 /s** (real ≈ 4.86: **≈ 99× too high**) | **3.69 /s** (correct) |
| per copy | copy 0: 247.92 · copy 1: 234.24 | copy 0: 1.847 · copy 1: 1.843 |
| `increase(app_requests_total[10m])` | **267 053** (real ≈ 2 996) | 2 219 |
| `resets(app_requests_total{route="/cats",status="200"}[5m])` | **14** and **14** | 0 and 0 |
| `rate(app_errors_total[5m])` | **11.58 errors/s** (real ≈ 0.04) | 0 |
| `scrape_samples_scraped` / `up` | > 0 / 1, "healthy" | > 0 / 1 |

**The shape of the wrong one.** It is a sawtooth. One target's `/cats` counter,
every 5 s over the last minute:

```
integration/0:  3013  847  857  3040  876  883  3064  3069  3073  3083  914  3099  3099
prod/0:         1965 1970 1976  1978 1980 1981  1983  1991  1998  2000 2003  2010  2010
```

Every scrape is a coin toss between two processes. Each drop from about 3 000
to about 850 is read as a restart. `rate()` then treats the next value as if it
had been counted up from zero, and adds all of it. Fourteen "restarts" in five
minutes, each adding a whole counter value, is how 4.9 requests a second
becomes 482. The bigger the gap between the copies (one was restarted 10
minutes earlier), the bigger the lie. Two copies with equal counters would hide
it almost completely, which is why it was made uneven. The dashboard
screenshot `evidence/bonus6-pooled-scrape-LOCAL.png` shows integration at 462 req/s
next to prod's 3.19. The "targets delivering samples" tile still shows a calm
**4**, and the memory gauge flickers between two lines.

**Why a counter that goes down is worse than a counter that is missing.**

- **Missing is loud.** No samples means `scrape_samples_scraped == 0` or
  `up == 0`, `CatshopTargetDeliversNothing` fires, panels show a gap, and
  `absent()` can page. Everybody knows they do not know.
- **Going down is silent and confident.** The scrape succeeds, `up` is 1,
  samples arrive, and every alert on target health stays quiet. `rate()` does
  exactly what it was designed to do with a reset, and produces numbers that
  have the shape of real traffic and are wrong by two orders of magnitude.
- **It spreads.** The error rate turned into 11.6 errors a second, and
  `CatshopErrorRatioHigh` would page on nonsense the day the ratio drifts.
  The ratio itself came out at 2.6 % against a real 0.9 %. Every decision
  built on those numbers is built on noise that looks like a signal.

One ratio survived, by luck: "pages per visit" stayed near 3, because its
numerator and denominator were inflated by the same toss.

**The guard, added afterwards** as `CatshopTargetIsNotOneProcess` in
`alerts.yml`. A real copy does not restart 14 times in five minutes:

```promql
changes(process_start_time_seconds{job="catshop"}[5m]) > 2
```

It was not loaded in vmalert while the experiment ran, so it never fired live.
Evaluated afterwards against the stored data, it separates the two states
cleanly:

| time (UTC) | integration/0 | integration/1 | prod/0 | prod/1 |
|---|---|---|---|---|
| 15:30:05, before | 0 | 0 | 0 | 0 |
| 15:45:00, pooled | **25** | **32** | 0 | 0 |
| 15:50:05, pooled | **30** | **28** | 0 | 0 |

A real deploy moves it to 1 per copy.

**Restored.** At 15:50:55 integration was applied again from the worktree with
no patch (`1 added, 1 destroyed`), and the second `plan` returned exit 0. The
full route check passed again: `/integration/metrics/0` is
`l6t-integration-app-0-…` and only it (+37 / +0), the same for `/1`, and
`ALL ROUTE CHECKS PASS`. The patch never existed in the repository.
