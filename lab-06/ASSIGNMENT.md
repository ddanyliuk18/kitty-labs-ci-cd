# Lab 6 — make it say how it is doing

**Two sections, plus the milestone, plus bonuses. Due Friday 18 December, 23:59 Kyiv.** After that,
80% maximum.

**This lab is also the milestone project.** It is worth **10 points like every other lab, plus 40
for the milestone** — not for extra work, but for what the other five labs already built. Section 3
says exactly what those 40 are read against. Nothing in it asks you to build something new.

Two environments are running and you cannot see either of them. Green pipelines told you the deploy
worked; nothing has told you the application works.

> ## This lab deploys nothing new
>
> It changes what lab 5 already put there: the same two environments, the same front door, a new
> image. You will edit `lab-05/app/app.py` and two nginx templates you already wrote, and your
> lab-5 pipeline will deploy them.
>
> **Do not create a `lab-06` stack.** Four environments in a 512 MB space does not fit, and the
> second front door cannot have the port anyway. `lab-06/` holds documents and a platform for your
> laptop, and nothing that runs on the course box.

The course runs one observability platform — **a VictoriaMetrics you do not own**, at
`https://grizik.tech/obs/`. You will not configure it, and you will not send anything to it.

**It comes and takes.** Every thirty seconds it fetches your `/metrics`, by name, from a list it
built out of the roster. There is no token in this lab, no collector to run, and nothing in your
repository's settings to fill in. Your whole job on the shipping side is to **be worth scraping, and
be reachable**.

**Given:** `lab-06/obs/` — a complete platform, the same VictoriaMetrics the course runs plus the
Grafana it does not, that comes up on your laptop with `docker compose up` so you can see what the
course one sees. You change `lab-05/app/app.py` and `lab-05/**/nginx.conf.tftpl`.

> **Why it pulls, and why that is not a detail.** Your stack already publishes on one loopback port
> on the course box, and the platform runs on the same box — so the targets were already on its own
> network interface and a scrape costs nothing to arrange. What that buys is worth saying plainly:
> no credential exists, so there is nothing to leak or rotate; nothing extra runs in your 512 MB, so
> labs 5 and 6 both fit; and **`student`, `env` and `copy` are assigned by the scraper, from the
> roster, not taken from anything you send** — so you cannot label data as a classmate even by
> accident, and a label nobody can forge is a label nobody has to be careful with.
>
> `examples/observability` has the same application scraped and pushed side by side, so you can see
> what the second arrangement costs. Read `1-pulled` and `2-pushed` before section 2.

---

## What the platform already asks you for

**Four addresses, and they are all your one port.** Two environments, two copies inside each:

```
  the platform                         your space
  (same box, loopback)

  GET /integration/metrics/0  ──┐
  GET /integration/metrics/1  ──┤      edge nginx  ──> integration proxy ──> app-0
  GET /prod/metrics/0         ──┤      :your port                        └─> app-1
  GET /prod/metrics/1         ──┘                  └─> prod proxy ──> app-0, app-1

  labels it attaches, from the roster, not from you:
      student="<your login>"  env="integration|prod"  copy="0|1"
```

**One target per copy, and that is the lesson, not a quirk.** Each copy counts its own requests in
its own memory. A single target per environment would be scraped *through your load balancer*: the
first scrape reads copy 0's counters, the next reads copy 1's, the next reads copy 0's again — and a
counter that goes down is read as a process restart. Every rate built on that is wrong by a lot.

> **A scrape target is a process, not a service.** It is why Kubernetes scrapes pods and not
> Services, and it is why your proxy needs one route per copy.

`https://grizik.tech/obs/api/v1/targets` is the scraper's own view: the exact URL it fetched, when,
and the error in full. It is the right thing to poll while you work.

---

> ### The questions are part of the lab
>
> Every **Answer in your pull request** line below is a question, and an unanswered question is an
> unfinished section. The checks can tell you whether your pipeline works; they cannot tell you
> whether you know why. That half is read, and it is read from your pull-request description.
>
> A pull request with an empty heading is sent back automatically, before anyone reads it.

## Section 1 · The application says something

**Write:** changes to `lab-05/app/app.py` and `lab-05/app/requirements.txt`

**What it must achieve:**

- `/metrics` answers in Prometheus text format, in both environments
- it carries a **request counter** labelled with the response status, an **error counter**, and a
  **latency histogram**. Not a gauge of the last request's duration — a histogram, because the
  question is *how slow is the slow end*, and an average cannot answer it
- the labels are **bounded**. The route, not the path: `/cats` is one series whether or not somebody
  asked for page 7, and a path that matched nothing is `unmatched` rather than itself
- every line your application writes to stdout is **JSON**, and carries a level, a message and a
  **request id taken from an `X-Request-ID` header** — the same id on every line that belongs to the
  same request. If the header is absent, your application invents one **and returns it** in the
  response
- the counters move when traffic arrives, and the error counter only moves on errors. Serve a `500`
  on purpose once, so you know

**Your logs stay on the machine, and that is deliberate.** Nothing ships them anywhere, because
nothing can: the platform pulls, and there is no endpoint to GET a log stream from. A metric is a
number you can ask for at any moment, so it can wait to be asked. A log line happened once, at a
moment nobody was asking, and if nothing carries it off the box it is gone when the container is.
That asymmetry is why every observability stack you will ever meet has a scraper for one and a
shipper for the other. This section is graded by reading your container's stdout through the
certificate your pipeline already holds.

**One trap worth meeting on purpose.** A catch-all error handler owns `404` too, so every mistyped
URL becomes a `500`, moves your error counter, and the error rate you would page somebody for turns
out to be people guessing at paths. Measured here: `/integration/metrics/7` answered `500` until
that case was excluded.

**Answer in your pull request:** your histogram's buckets, and why those boundaries and not the defaults ·
one request's log lines pasted, showing the shared id · which of the four golden signals you still
cannot answer from what you expose.

## Section 2 · It is reachable, and you can read what was taken

**Write:** the `/metrics` routes in `lab-05/modules/stack/nginx.conf.tftpl` and
`lab-05/edge/nginx.conf.tftpl`, and `lab-06/QUERIES.md`

The platform already has your four addresses. It is already asking, every thirty seconds, and right
now it is getting your front door's 404. Nothing here asks you to send anything.

**What it must achieve:**

- **one route per copy** in the environment's proxy, generated from the same list the upstream is
  generated from — raise `replicas` and a route appears without anybody editing a file
- `/integration/metrics/0`, `/integration/metrics/1`, `/prod/metrics/0`, `/prod/metrics/1` each
  reach **that copy** and no other
- in the platform, **`scrape_samples_scraped` is greater than zero** for all four. Not `up` — see
  below, because this is the one that will cost you an evening
- **`/metrics` is refused to the public internet while still being served to the scraper.** Both at
  once. Your URLs must answer `/health` to anyone and `/metrics` to nobody, and the platform must
  still be collecting
- **`request_id` is not a Prometheus label**, and this section fails on it deliberately. It belongs
  inside the log line, where it costs nothing and is still searchable
- `QUERIES.md` carries **three PromQL queries you wrote**, each with the answer it returned: error
  rate by environment, p95 latency from your histogram, and one question of your own that your two
  environments answer differently

### The two things that are actually required of you

**One: be reachable on the right path.** Caddy hands your front door the request with the
`/<login>/` prefix already stripped, so your nginx sees `/integration/metrics/0`. The scraper does
not go through Caddy at all — it fetches `http://127.0.0.1:<your port>/integration/metrics/0`
directly, which is the same nginx on the same port.

**Two: close it to the world without closing it to the scraper.** Those two requests are
distinguishable, and the thing that distinguishes them is the only reason this is solvable:
**Caddy sets `X-Forwarded-For` and the scraper's direct loopback request does not.** Three lines of
nginx, and you have an endpoint that is internal and public at the same time, which is a thing you
will build again.

The direction matters: a header you can only **not** have is a stronger signal than a header you can
set. Anything arriving from the internet has been through Caddy, and Caddy appends to that header
before your nginx sees it, so the absence cannot be forged from outside.

Measured on the course box, from the internet and over loopback, against the same stand-in:

```
from the internet   Host: grizik.tech   Via: 2.0 Caddy
                    X-Forwarded-For: 176.36.72.56
                    X-Forwarded-Host: grizik.tech   X-Forwarded-Proto: https
the scrape          no X-Forwarded-For, no Via, no X-Forwarded-Proto
```

So `X-Forwarded-For` is not the only candidate — `Via` and `X-Forwarded-Proto` are set on the same
requests and absent on the same ones. One of the bonuses asks which you would rely on and why; the
honest answer involves what each one promises and who else in the chain is allowed to write it.

Why it matters: `/metrics` tells a stranger your traffic, your error rate, your route names and
which of your environments is busy. Left open it is not a catastrophe — it is a leak you did not
intend, which is the most common kind.

### `up == 1` is a lie, and here is the exact shape of it

Read this before you debug anything.

`up` means **something answered with HTTP 200 and the body parsed**. An empty body parses — it is a
valid response containing zero metrics. So does a proxy's default page, as far as `up` is concerned:
the scrape succeeded, and nothing arrived.

This is not hypothetical. On the course box, before this lab existed, a space answered a metrics
path with `200` and 84 bytes of `catshop is declared, not clicked.` from a catch-all `location /`.
The platform reported that target **healthy**.

| ask the platform | and it tells you |
|---|---|
| `up{student="<you>"}` | something answered. **Almost nothing.** |
| `scrape_samples_scraped{student="<you>"}` | **how many metrics arrived.** This is the one |
| `/obs/api/v1/targets` | the scraper's own view: the URL it fetched, `lastScrape`, `lastError` in full |

So: **`scrape_samples_scraped > 0`, never `up == 1`.** That is what the checks assert and it is
where you should look first.

### And your data is invisible for a minute, on purpose

Deploy something, query immediately, and the platform shows **nothing** — not zero, *absent*. Wait,
and it appears. Stop a container and it keeps reporting `up = 1` for another half minute.

Neither is a broken scrape. The platform withholds the most recent thirty seconds from every query
(`-search.latencyOffset`), so a scrape still in flight is never read as a dip to zero. It scrapes
every thirty seconds and hides thirty, so **between a container starting and a query being able to
see it there is up to a minute of expected silence.**

`/obs/api/v1/targets` has no such offset, which is why it is the right thing to poll while you are
working. *"I deployed and the platform shows nothing"* is this, essentially every time.

### Reading it

`https://grizik.tech/obs/vmui/` is a query window in your browser. No login, and you can see
everyone's data — which is a judgement the course made on purpose, and one worth arguing with in
your pull request. Your own is `{student="<your-github-login>"}`.

```promql
scrape_samples_scraped{student="<you>"}

# sum over copy, or you are reading one copy of two
sum by (env) (rate(app_errors_total{student="<you>"}[5m]))

histogram_quantile(0.95,
  sum by (le, env) (rate(app_request_seconds_bucket{student="<you>"}[5m])))
```

**Every query has to aggregate over `copy`.** `rate(app_requests_total{env="prod"}[5m])` without a
`sum by` gives you two answers and neither is your request rate.

**Answer in your pull request:** which of your environments has the worst p95, and whether that is real
or an artefact of your bucket boundaries · what you changed in nginx to serve the scraper and refuse
the internet, and what still leaks · the difference between what this platform knows about you and
what a push-based one would have known, in one sentence each.

---

## Section 3 · The milestone — 40 points, for what you already have

This is the final, and it is not a separate assignment. There is no new stack to build and no exam.
By the time lab 6 is in, your repository contains a pipeline that tests an application, publishes it
by digest, provisions a server with Terraform, deploys the same artifact to two environments and
reports what it is doing. **That whole thing is the milestone.** These 40 points are the course
asking whether it actually holds together, and whether you can say why.

### 3a · It still works, end to end — 15 points

One run, from a commit to a running stack, with nothing done by hand.

| | |
|---|---|
| a single pipeline run takes a commit to `integration` and `prod` | the same digest in both — no rebuild per environment |
| `terraform plan` on an unchanged world is **empty**, in all three states | state is real, remote and locked |
| both environments answer, and their `/ready` hashes **differ** | configuration is per environment, not copy-pasted |
| `scrape_samples_scraped > 0` for all four targets, and `/metrics` is refused from the internet | lab 6's own sections, still working |
| nothing in the run is a manual step, a pasted secret or a `local-exec` | the pipeline does the work |

**Re-run it the day you submit.** "It worked last week" is the most expensive sentence in this
course, and a stack the reaper collected is repaired by the run that proves this, not by an
explanation.

### 3b · The answers across all six labs — 15 points

Every lab asked questions in its pull request, and those answers are the half a green check cannot
see. They are read **together**, as one argument: six pull requests that show someone who understood
what they were building, not six that show someone who got it to pass.

Read in particular for:

- the questions you answered **after** something broke, with the real error quoted
- a trade-off you named and priced, rather than one you called a best practice
- somewhere you say what you would do differently with more time or a real budget
- consistency: an answer in lab 5 that contradicts lab 3 is more interesting than either

### 3c · The setup, judged as a whole — 10 points

| | |
|---|---|
| no credential in any repository, in any file, in any history | tokens are minted per run |
| state is remote, locked, and never committed | and you can say where it lives |
| deployments are by **digest**, never by tag | the thing tested is the thing shipped |
| `prod` is gated, and the gate is a human or a check | not a branch name |
| secrets differ per environment; code does not | one artifact, two configurations |
| the repository is readable by someone who has never seen it | a README that is true |

**Answer in your pull request:** one paragraph, under **What I did** — what your pipeline does today,
from commit to production, in your own words. If you cannot describe it in a paragraph, that is the
finding.

---

## Bonus · reports, cannot cost you marks

### + Run the whole platform yourself

`lab-06/obs/` is a complete VictoriaMetrics and Grafana, with the datasource provisioned rather
than clicked. Bring it up, point it at your application, build a dashboard with your own metric
names, and paste a screenshot. Nothing of yours needs to reach the course platform for this one —
and `vmui` is a query window, not a dashboard, so this is where you find out what the difference is.
Its own README has three queries to start from.

### + An alert that actually fires

`lab-06/alerts.yml`, referencing a metric your application really exposes, with a `for:` that is not
zero. Make it fire — generate the condition — and paste the alert. Then say what you would have
paged a human for and what you would not.

### + The cardinality mistake, on purpose and measured

Add a label whose values are unbounded — `request_id` is the obvious one — to one metric, **in a
local platform, never the course one.** Then watch `/api/v1/status/tsdb` and paste
`seriesCountByMetricName` twice, a few minutes apart. Say how many series a day that one label would
produce at your traffic, and what it would cost by the end of a term.
`examples/observability/4-cardinality` is the same experiment with the numbers already in it.

### + What a push would have cost you

There is no credential in this lab. Work out what there would have been if the platform collected by
being sent to instead of by asking: name every secret that would exist, where each one would live,
what rotating it would involve, and the one thing that becomes *impossible* to verify once a label
is whatever the sender said it was. `examples/observability/2-pushed` is that arrangement running,
with the credential in plain sight in the compose file.

### + The scrape you cannot see

The platform scrapes you over loopback and Caddy proxies you from the internet, and your nginx can
tell them apart. Prove it: show a log line from a scrape and a log line from a browser hit on the
same path, and say which field distinguishes them and why that field cannot be forged from outside.

### + One target per copy, undone

Point one environment's `/metrics` route at the **load-balanced** upstream instead of one copy, let
it be scraped for ten minutes, and paste `rate(app_requests_total[5m])` for that environment next to
the other one's. Say what the shape of the wrong one is, and why a counter that goes down is worse
than a counter that is missing.

---

## The thing you are not asked to do

You are not configuring the platform, and you are not shipping anything to it. Your share of the
server is 512 MB; a metrics store, a log store and a Grafana of your own would not fit beside two
environments, and thirty-four log stores with nobody's retention configured is a story the
instructor can tell you about.

But the deeper reason is that **the platform coming to take is the normal arrangement and it is the
one that needed nothing from you.** You did not write a collector, mint a token, or label your data,
because the thing holding the roster did all three better than you could — it cannot be lied to
about who you are. Writing a retention policy for a store you will never operate teaches YAML.
Choosing what to measure, what to bound, and what to leave in the log line teaches observability.
The second one is this lab.

## Handing it in

Pull request into your own `main`, template filled in, then a **submission issue** in
[catshop-submissions](https://github.com/kse-ci-cd-basics-course/catshop-submissions/issues/new/choose)
with the PR URL. The issue timestamp is your submission time.

A committed credential, `request_id` as a metric label, or configuration you cannot explain, scores
zero.
