# The platform, on your laptop

The same VictoriaMetrics the course runs, plus the Grafana it does not.

```bash
docker compose up
open http://localhost:3000/         # Grafana, no login
open http://localhost:8428/vmui/    # the query window the course gives you
```

By default it scrapes **your own application on this machine**, at
`host.docker.internal:8000`. Start your app however you like and change the port in `scrape.yml` if
it is not 8000.

## Why bother, when the course platform already works

**The feedback loop.** Change a histogram bucket, restart, see the effect in five seconds. Through
the pipeline, the same change is a commit, a run, a scrape and a latency offset — call it three
minutes if nothing goes wrong.

**And it is where the dashboard bonus lives.** `vmui` answers a question you are holding in your
head right now. A dashboard answers the same question next week, for somebody who did not write the
query — and finding out that those are different skills is the point of the bonus.

## Three things to try

```promql
# 1. The tail, not the average. Run both and compare the numbers.
#    (one copy here, so no `sum by (copy)` — on the course platform there are
#    two copies per environment and every rate has to be summed over them)
histogram_quantile(0.95, sum by (le) (rate(app_request_seconds_bucket[1m])))
rate(app_request_seconds_sum[1m]) / rate(app_request_seconds_count[1m])

# 2. Error rate as a proportion, which is the number an SLO is written against.
sum(rate(app_errors_total[1m])) / sum(rate(app_requests_total[1m]))

# 3. Did anything actually arrive. `up` does not answer this.
scrape_samples_scraped{job="my-app"}
```

## On Linux

`host.docker.internal` is not resolvable by default. Add to the `platform` service:

```yaml
    extra_hosts: ["host.docker.internal:host-gateway"]
```

## Pointing it at the course server

Commented out at the bottom of `scrape.yml`, and it will be **refused** — by the rule you wrote in
section 2. Your nginx serves `/metrics` to the scraper on loopback and refuses anything arriving
through Caddy, and this would arrive through Caddy. Try it once: a `403` in `lastError` on
`http://localhost:8428/vmui/#/targets` is the proof your rule works.
