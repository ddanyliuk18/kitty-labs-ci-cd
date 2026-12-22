# Drift, and the plan that notices it

> **Where these numbers come from: a LOCAL rehearsal, not the course server.**
>
> - The account is not on the course roster yet. The signer answers
>   `403: account 182113976 is not on the roster` (run 50903892465, attempt 2), so nothing has run
>   on `grizik.tech` yet.
> - Everything below was run on my own machine, 2026-12-21/22:
>   - Terraform 1.9.8 (`hashicorp/terraform:1.9.8`), with the same configuration as
>     `terraform/`;
>   - Docker Desktop (engine 29.10.1) instead of the course engine;
>   - a **local** state file instead of the course's `http` backend;
>   - the name prefix `lab04local` and port 18480.
> - The server run (`lab 4 experiments` → `drift`) will replace this section when access arrives.

## What was done

1. The stack was applied and converged: the second plan returned exit code 0.
2. One web copy was stopped **outside Terraform**, through the Docker API (`docker stop lab04local-web-0`).
   The state still said it was running.
3. `/health` was requested 20 times, each on its own connection, while that copy was down.
4. `terraform plan -detailed-exitcode` was run.
5. `terraform apply` repaired the copy, and `/whoami` was checked again.

## What each side believed

The machine: `lab04local-web-0` was stopped, because `docker stop` printed its name back. Nothing else was touched: not `lab04local-web-1`, `lab04local-db`, `lab04local-proxy`, the network or the volume. The state still listed `web[0]` exactly as it was.

Users, through the proxy, with one copy down. There were two rehearsals, and the numbers below come from the second one: in the first, my own command cut the list of 20 responses off with `head`, so only its plan, apply and repair logs are used here.

```
200s: 20 of 20; slowest: 200 1.011774
```

- Every request answered `200`.
- The slowest took 1.01 s, and the first rehearsal showed the same shape, with one request at 1.014 s.
  - That request was sent to the stopped copy's address. It waited for `proxy_connect_timeout 1s` and was then passed to the other copy inside the same request (`proxy_next_upstream error timeout …`).
  - The other requests were fast: they arrived after the proxy had marked that copy down (`max_fails=1 fail_timeout=5s`), so they went straight to the running copy.

What `terraform plan -detailed-exitcode` printed in the first rehearsal (the id is shortened here):

```
  # docker_container.web[0] will be updated in-place
  ~ resource "docker_container" "web" {
        id                                          = "75e7e929…"
      ~ must_run                                    = false -> true
        name                                        = "lab04local-web-0"
        # (51 unchanged attributes hidden)
        # (2 unchanged blocks hidden)
    }
Plan: 0 to add, 1 to change, 0 to destroy.
plan exit 2
```

Exit code **2** means changes were found. Exactly **one** resource was proposed: not the network, not the volume, not the database, not the proxy.

What `terraform apply` then did:

```
docker_container.web[0]: Modifying... [id=75e7e929…]
docker_container.web[0]: Modifications complete after 0s [id=75e7e929…]
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
```

After the repair:

```
## after repair: 12 x /whoami
      6 lab04local-web-0
      6 lab04local-web-1
plan after repair exit 0
```

The same container was started again, with the same id. It was not recreated. With `kreuzwerker/docker` 4.7.0, a stopped container reads back as `must_run = false`, and the repair is an in-place start.

## Why Terraform knew

**`plan` does not trust the state. Before it compares anything, it refreshes: for every resource in the state, the provider asks the real API about the object by its id.** Here that is a Docker container inspect over the same endpoint `apply` uses.

- For `web[0]`, the engine answered "exists, not running". The provider recorded that as `must_run = false`, and the configuration says `true`.
- The other resources were read back too. They matched what the state held, so they were no-ops.
- One stopped container is therefore one resource to change, not four: the plan reports the difference between the real objects and the configuration, not between the state and the configuration.

## What would have happened if the state had been deleted instead

The containers would still be running, but Terraform would know none of them.

- The next plan would propose to **create all 9 resources**.
- The apply would fail on the first name that already exists, such as the network `catshop-net`. This is the exact "orphaned stack" case the course pipeline checks for.
- The running stack would be invisible to Terraform until the space was cleared or every object was `terraform import`ed back.

Deleting the container is drift. Deleting the state is amnesia.

## Status of the server run

| step | local rehearsal | course server |
| --- | --- | --- |
| stop one copy outside Terraform | done | **pending: roster** |
| URL keeps answering `200` | 20 of 20 | **pending** |
| plan exits 2, one resource | exit 2, `docker_container.web[0]` | **pending** |
| apply repairs, `/whoami` shows two names | 6 + 6 | **pending** |
