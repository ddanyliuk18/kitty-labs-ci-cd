# Drift, and the plan that notices it

**On the course server**, 23 December 2026: run
[51353494815](https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/51353494815)
(`lab 4 experiments` → `drift`, branch `lab-04`). The space is `student040` on
`grizik.tech`, the state is `https://grizik.tech/tfstate/ddanyliuk18/lab-04`, and
the URL is `https://grizik.tech/ddanyliuk18`. A local rehearsal from 21–22 December
is summarised at the end, for comparison.

## What was done

1. The stack was deployed and converged: the plan before the experiment returned exit 0.
2. One web copy was stopped **outside Terraform**, through the Docker API the run
   already talks to (`docker stop catshop-web-0`, with `DOCKER_HOST` set by the
   course's certificate action). The state still said it was running.
3. `/health` was requested 20 times through the public URL, each on its own
   connection, while that copy was down.
4. `terraform plan -detailed-exitcode` was run.
5. `terraform apply` repaired the copy, `/whoami` was checked again, and a last
   plan was run.

## What each side believed

**Before.** `8 x GET /whoami`: 4 × `catshop-web-0`, 4 × `catshop-web-1`.

**The machine**, right after `docker stop`, as `docker ps -a` printed it:

```
catshop-db      Up 14 minutes (healthy)
catshop-proxy   Up 2 minutes
catshop-web-0   Exited (0) 5 seconds ago
catshop-web-1   Up 14 minutes
```

Nothing else was touched: not `catshop-web-1`, the database, the proxy, the
network or the volume. The state still listed `web[0]` exactly as before.

**Users, through Caddy and the proxy, with one copy down:**

```
200s: 20 of 20
fastest 0.521 s, slowest 0.572 s      (from a GitHub runner, TLS through Caddy, a new connection each time)
8 x GET /whoami:  8 catshop-web-1
```

- Every request answered `200`.
- Every `/whoami` came from the copy that was still running.
- No request was slow, unlike the local rehearsal, where one request waited the
  full `proxy_connect_timeout 1s`.
- My explanation, not measured: the server-side spread is 51 ms, so nothing waited
  for a timeout. With `resolve`, nginx re-resolves `catshop-web-0` through Docker's
  DNS, and Docker stops returning an address for a stopped container. The proxy
  therefore had no address to try for the stopped copy.

**What `terraform plan -detailed-exitcode` printed:**

```
docker_container.web[0]: Refreshing state... [id=79a2b2da007b…]
  # docker_container.web[0] will be updated in-place
  ~ resource "docker_container" "web" {
        id                                          = "79a2b2da007b…"
      ~ must_run                                    = false -> true
        name                                        = "catshop-web-0"
        # (51 unchanged attributes hidden)
        # (2 unchanged blocks hidden)
    }
Plan: 0 to add, 1 to change, 0 to destroy.
plan exit code: 2
## resources the plan would touch
[{"address":"docker_container.web[0]","actions":["update"]}]
```

Exit code **2** means changes were found. Exactly **one** resource was proposed:
not the network, not the volume, not the database, not the proxy.

**What `terraform apply` did, and after:**

```
docker_container.web[0]: Modifying... [id=79a2b2da007b…]
docker_container.web[0]: Modifications complete after 4s [id=79a2b2da007b…]
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
## after: 12 x GET /whoami
      7 catshop-web-0
      5 catshop-web-1
plan after repair, exit code: 0
```

The same container, with the same id, was started again. It was not recreated.
With `kreuzwerker/docker` 4.7.0, a stopped container reads back as
`must_run = false`, and the repair is an in-place start.

## Why Terraform knew

**`plan` does not trust the state. Before it compares anything, it refreshes:
for every resource in the state, the provider asks the real API about the object
by its id.** Here that is a container inspect over the same ssh endpoint that
`apply` uses. The log shows all nine `Refreshing state... [id=…]` lines.

- For `web[0]` the engine answered "exists, not running". The provider recorded
  that as `must_run = false`, and the configuration says `true`.
- The other eight resources were read back too. They matched, so they were no-ops.
- One stopped container is therefore one resource to change, not four: the plan
  reports the difference between the real objects and the configuration.

## What would have happened if the state had been deleted instead

The containers would still be running, but Terraform would know none of them.

- The next plan would propose to **create all 9 resources**. The first plan of
  this space, before any state existed, said exactly that:
  `Plan: 9 to add, 0 to change, 0 to destroy`.
- The apply would fail on the first name that already exists, such as the network
  `catshop-net`. This is the "orphaned stack" case the course pipeline checks for
  in its step *is there a stack your state has never heard of?*
- The running stack would be invisible to Terraform until the space was cleared
  or every object was `terraform import`ed back.

Deleting the container is drift. Deleting the state is amnesia.

## Local rehearsal, for comparison (21–22 December, Docker Desktop, local state)

| | local rehearsal | course server |
| --- | --- | --- |
| stop one copy outside Terraform | `lab04local-web-0` | `catshop-web-0` |
| URL keeps answering `200` | 20 of 20, slowest 1.01 s (one connect timeout) | 20 of 20, slowest 0.572 s |
| plan exits 2, one resource | exit 2, `docker_container.web[0]`, `must_run false -> true` | the same |
| apply repairs | in place, after 0 s | in place, after 4 s (every API call is an ssh login) |
| `/whoami` after the repair | 6 + 6 | 7 + 5 |
| plan after the repair | exit 0 | exit 0 |
