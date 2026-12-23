# Lab 6 · three queries, and what they returned

Every query sums over `copy`. Each copy counts in its own memory, so a rate that
is not summed over `copy` gives two answers and neither one is the environment's.

**Where the numbers come from.** Two places, and every table keeps them apart.

**COURSE**: the course platform, `https://grizik.tech/obs`, scraping my real stack on the course box.
That stack is lab 6's image `sha256:da79f1f1d8ce…`, put in integration and prod by run 51417948462.
The same visitors as below come from `lab-06/obs/load.py`, run on my laptop against
`https://grizik.tech/ddanyliuk18` through Caddy, with `SESSIONS_PER_S=1` and `BOOM_EVERY=25`, from
19:42:52 to 19:49:55 UTC on 2026-12-23. Every course query is evaluated at **2026-12-23T19:49:50Z**,
over the five minutes before it, so the whole window is under load. The raw answers are in
`lab-06-evidence/server/11-course-promql-2026-12-23T19-49-50Z.txt`, outside the repository.

**LOCAL**, the rehearsal from before I had access:

- the lab-5 stack with this branch's image, applied by the same Terraform roots
  on Docker Desktop: two environments, two copies each, one edge on `127.0.0.1`;
- scraped by `lab-06/obs/` (VictoriaMetrics v1.157.0) at
  `/<env>/metrics/<copy>`, every 5 s, with the labels the course attaches
  (`student`, `env`, `copy`);
- under `lab-06/obs/load.py`: one visitor a second per environment. A visitor
  counts a visit, pages through the whole catalogue, sometimes asks `/whoami` or
  `/ready`, and sometimes mistypes a URL (404). In integration, every 25th visitor
  also asks for `/boom` (500).

The local queries are evaluated at **2026-12-22T15:30:05Z**, over the five
minutes before it.

First, did anything arrive. `scrape_samples_scraped`, not `up`:

```promql
scrape_samples_scraped{student="ddanyliuk18"}
```

| env/copy | local | course |
|---|---|---|
| integration/0 | 40 | 41 |
| integration/1 | 41 | 40 |
| prod/0 | 39 | 39 |
| prod/1 | 39 | 39 |

Integration has one or two series more than prod. Those are the `/boom` 500
series, which only integration has.

---

## 1 · Error rate by environment

Two different numbers, and both are useful. **How often** something fails:

```promql
sum by (env) (rate(app_errors_total{student="ddanyliuk18"}[5m]))
```

And **what share** of the requests fail. This is the number an SLO, or my page
alert, is written against:

```promql
  sum by (env) (rate(app_errors_total{student="ddanyliuk18"}[5m]))
/
  sum by (env) (rate(app_requests_total{student="ddanyliuk18", route!="/health"}[5m]))
```

| env | errors/s | 5xx in 5 min | requests in 5 min (no probes) | error ratio |
|---|---|---|---|---|
| integration, local | 0.0367 | 11 | 1266 | **0.87 %** |
| integration, **course** | 0.0300 | 9 | 1127 | **0.80 %** |
| prod, local | 0 | 0 | 1061 | **0 %** |
| prod, **course** | 0 | 0 | 841 | **0 %** |

- **The frequency and the share answer different questions.** 0.037 errors per
  second sounds like nothing. As a share it is almost 1 in 100 visitors, and that
  is the one I would act on. The opposite case is just as real: at 100 times the
  traffic the same 0.87 % would be 3.7 errors a second, which looks alarming on a
  frequency graph and is exactly as healthy or as broken as it is here.
- **Probes are out of the denominator.** The docker healthcheck asks `/health`
  every 5 s in every copy, which is 0.35 requests/s per environment, measured.
  On a quiet night those would dilute a real outage into a small percentage.
- **A 404 is not an error.** In the same five minutes integration answered 31
  404s and prod 26 (`/cat/<n>` is a mistyped URL). `app_errors_total` moved
  11 times, which is exactly the number of 500s:

```promql
sum by (env, status) (increase(app_requests_total{student="ddanyliuk18", status=~"[45].."}[5m]))
```

```
local   {env="integration", status="404"}  31
        {env="integration", status="500"}  11      <- = increase(app_errors_total) = 11
        {env="prod",        status="404"}  26
course  {env="integration", status="404"}  21
        {env="integration", status="500"}   9      <- = increase(app_errors_total) = 9
        {env="prod",        status="404"}  27
```

On the course box too, the error counter equals the 500s and ignores the 404s.

## 2 · p95 latency, from the histogram

```promql
histogram_quantile(0.95,
  sum by (le, env) (rate(app_request_seconds_bucket{student="ddanyliuk18"}[5m])))
```

| env | p95 | p50 | mean = sum/count |
|---|---|---|---|
| integration, local | **66.0 ms** | 0.90 ms | 11.0 ms |
| integration, **course** | **228 ms** | 0.97 ms | 45.7 ms |
| prod, local | **66.2 ms** | 0.74 ms | 11.7 ms |
| prod, **course** | **241 ms** | 0.78 ms | 58.3 ms |

**On the course box** the answer changes in size, not in kind. Both p95s fall in the bucket
`(0.1, 0.25]`:

```
le       integration   prod      (requests/s at or under le, course)
0.05     3.027         2.173
0.1      3.267         2.347     <- 87.0 % and 83.7 %: p95 is above 100 ms
0.25     3.620         2.683     <- 96.4 % and 95.7 %
+Inf     3.757         2.803
```

- Prod's 241 ms against integration's 228 ms is again a point interpolated inside a bucket 150 ms
  wide. So "prod has the worse p95" is not a finding.
- The real finding is the shift. Locally nothing took longer than 100 ms; on the course box 13 % of
  integration's and 16 % of prod's requests did.
- The medians are the same as locally (about 1 ms), so the fast routes did not get slower. The slow
  end did.
- My guess, not measured: it is `/visits`, a Postgres write per visitor, on a shared machine and
  disk. The metric has no `route` label, and I cannot read the course box's container logs myself
  (the grader's `logs` section can), so I cannot split the tail by route there as I did locally.
- It also confirms the bucket problem described below. On the course box p95 lands in the widest
  bucket of all, `(0.1, 0.25]`.

The local detail:

**Which environment has the worst p95, and is it real?** Neither, and no. Both
numbers fall inside the same bucket, `(0.05, 0.1]`. The cumulative buckets put
93.1 % of integration's requests at or under 50 ms and 100 % at or under 100 ms,
so the 95th percentile is "somewhere between 50 and 100 ms". `histogram_quantile`
reports a point inside that range by assuming the requests are spread evenly
across it. Asked three times within about a minute on the same traffic, the
order flipped: integration/prod were 66.8 / 65.3 ms, then 66.0 / 66.2 ms, then
70.4 / 72.2 ms on the dashboard. A difference that small, inside one bucket, is
the interpolation, not the application.

```promql
sum by (env, le) (rate(app_request_seconds_bucket{student="ddanyliuk18", le=~"0.005|0.01|0.025|0.05|\\+Inf"}[5m]))
```

```
le       integration   prod      (requests/s at or under le)
0.005    3.200         2.443
0.01     3.207         2.443
0.025    3.493         2.830
0.05     3.930         3.283     <- integration 93.1 %, prod 92.8 %: p95 is above 50 ms
+Inf     4.220         3.537
```

**What the slow 5 % actually is.** Not in the metric: the histogram has no
`route` label, on purpose, to keep it to 13 series per copy. It is in the JSON
logs, which carry `route` and `duration_ms` on every "request finished" line. The
same five minutes, read from all four copies' stdout:

| route | integration p50 / p95 | prod p50 / p95 | > 50 ms |
|---|---|---|---|
| `/visits` (a write to Postgres) | 34.2 / 90.3 ms | 31.6 / 80.1 ms | 89 / 83 |
| `/ready` (reads the DB) | 21.0 / 40.4 ms | 18.2 / 32.1 ms | 0 / 1 |
| `/cats` | 0.60 / 1.94 ms | 0.21 / 0.75 ms | 0 / 0 |
| everything, exact from the logs | p95 **59.1 ms** | p95 **58.9 ms** | |

So the exact p95 is about 59 ms in both environments, and the histogram says 66.
The 7 ms is the cost of a bucket 50 ms wide. The tail is `/visits` in both
environments: one database write per visitor, and a commit is about 30 ms. The
one real difference is at the fast end. Integration's `/cats` median is three
times prod's (0.60 against 0.21 ms). The likely cause is that integration logs
at `debug`, which adds a "request started" line to every request. That is a
guess, not a measurement: the log level is the only setting that differs
between the two environments that could plausibly cost CPU on that route.

**Why these buckets.** `0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5,
1, 2.5, 5`. The library's default buckets start at 5 ms, and three requests in
four finish under that (76 % in integration, 69 % in prod, from the table
above), so the defaults would put most of the traffic into a single bucket. The
top boundaries, 2.5 s and 5 s, are there for one failure: the database not
answering, which waits psycopg's `connect_timeout=3`. The cost of the gaps shows
up right here. I chose the buckets from the app running alone, where the
database routes answered in 1 to 6 ms. Under load, `/visits` takes about 30 ms,
and p95 ended up in the widest bucket I had left between 50 and 100 ms. A
boundary at 0.075 would answer it to about ±12 ms, for one more series per copy.
That is the next change to make.

## 3 · My own question: how many catalogue pages does one visitor read?

The two environments run the same image with different configuration:
integration has `CATS_PER_PAGE=2`, prod has `3`, and the catalogue has 5 cats. A
visitor who reads the whole catalogue therefore needs 3 pages in integration
(2+2+1) and 2 in prod (3+2). If the configuration is really per environment,
traffic should show it:

```promql
  sum by (env) (rate(app_requests_total{student="ddanyliuk18", route="/cats", status="200"}[5m]))
/
  sum by (env) (rate(app_requests_total{student="ddanyliuk18", route="/visits", status="200"}[5m]))
```

| env | pages per visit (local) | pages per visit (**course**) | expected |
|---|---|---|---|
| integration | **2.996** | **2.885** (730 `/cats` 200 / 253 `/visits`) | 3 |
| prod | **2.000** | **2.025** (478 / 236) | 2 |

On the course box the configuration still shows through the traffic: about 3 against about 2. That
the course numbers are not exactly 3 and 2 I did not measure an explanation for. Two candidates:

- sessions that straddle the edge of the 5-minute window, which can count a visit without its pages,
  or pages without their visit;
- in `load.py`, any page that does not come back `200` ends that visitor's session early.

Why this one: `/ready` hashes prove the configuration *differs*. This query shows
what the difference *does* to the work each environment serves. For the same
number of visitors, integration answers 40 % more `/cats` requests
(2.82 against 2.01 /s), and that is configuration, not users. It is also a
warning about comparing environments on raw request rates.

---

## Summing over `copy`, shown once

```promql
rate(app_requests_total{student="ddanyliuk18", env="prod", route="/cats"}[5m])
```

```
local   {copy="0", env="prod", method="GET", route="/cats", status="200"}  1.010
        {copy="1", env="prod", method="GET", route="/cats", status="200"}  1.003
        sum by (env) (...)                                         prod   2.013
course  {copy="0", env="prod", method="GET", route="/cats", status="200"}  0.817
        {copy="1", env="prod", method="GET", route="/cats", status="200"}  0.777
        sum by (env) (...)                                         prod   1.593
```

Two answers, and neither is prod's request rate. The balancer is close to even
(per copy, all routes: integration 2.29 / 2.28, prod 1.947 / 1.943 requests/s),
so either number alone is about half the truth.

## The size of what I send

```promql
count by (__name__) ({student="ddanyliuk18", __name__=~"app_.*"})
count({student="ddanyliuk18"})
count({student="ddanyliuk18", request_id!=""})
```

`app_requests_total` 31, `app_request_seconds_bucket` 52 (13 per copy),
`_sum`/`_count`/`app_errors_total` 4 each. **187 series in all**, against the
grader's warning line of 400. **0** series carry a `request_id` label. The course
platform gives the same counts: 31, 52, 4, 4, 4, **187 series**, **0** with
`request_id`.

Raw output: `lab-06-evidence/local/11-queries-steady-LOCAL.txt`, outside the
repository.
