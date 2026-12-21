# Lab 5 — two environments, one artifact

**Two sections, plus bonuses. Due Wednesday 16 December, 23:59 Kyiv.** After that, 80% maximum.

Your space from lab 4 stays where it is. This lab puts your application *in* it — **twice**, each
copy configured differently, both from **one image you built once**.

```
https://grizik.tech/<your-github-login>/integration/
https://grizik.tech/<your-github-login>/prod/
```

**Given:** `lab-05/app/app.py`, `lab-05/app/requirements.txt`, `.env.example`.
**Do not change `app.py` in this lab** — it already answers `/health`, `/ready`, `/whoami`,
`/version`, `/visits` and `/cats`, and `/ready` returns a **hash of the configuration it was started
with**, which is how you — and the checks — can tell your two environments apart. Lab 6 does change
it, and that is lab 6.

Your repository must be **public** for this lab. Protection rules are free on public repositories
and a paid feature on private ones; if yours stays private, say so in one line in the pull request
and the gate costs you nothing.

---

## What you are building

```mermaid
flowchart LR
    NET["the internet"] -->|"https://grizik.tech/&lt;you&gt;/…"| CADDY["Caddy :443<br/>strips /&lt;you&gt;"]
    CADDY --> EDGE

    subgraph SPACE["your space · one port · 512 MB"]
      EDGE["<b>edge</b> · nginx<br/>the ONE published port<br/>routes /integration/ and /prod/"]

      subgraph I["environment: integration"]
        PI["proxy"] --> AI0["app-0"]
        PI --> AI1["app-1"]
        AI0 --- DI[("postgres")]
        AI1 --- DI
      end

      subgraph P["environment: prod"]
        PP["proxy"] --> AP0["app-0"]
        PP --> AP1["app-1"]
        AP0 --- DP[("postgres")]
        AP1 --- DP
      end

      EDGE -->|"/integration/*"| PI
      EDGE -->|"/prod/*"| PP
    end
```

Three Terraform roots, **three separate states**, and one of them is not an environment:

| root | state | owns | gets a GitHub Environment? |
|---|---|---|---|
| `lab-05/edge/` | `lab-05-edge` | the published port, the shared network, the two routes | no |
| `lab-05/envs/integration/` | `lab-05-integration` | integration's network, database, two app copies, proxy | **yes** |
| `lab-05/envs/prod/` | `lab-05-prod` | the same, for prod | **yes**, with a rule |

**Why the front door is its own state.** The roster gives you exactly **one** published port, and
one port can be bound by one process. So whatever owns the port cannot belong to either
environment: `terraform destroy` in `integration` must not take production's front door with it.
*What is not in a state cannot be destroyed by it.*

**Why three states and not one with a loop.** One root holding both environments means **one state**
holding both, and then a destroy somebody believed was integration takes production too. A
protection rule in GitHub is a gate on a door; separate states are the wall.

---

> ### The questions are part of the lab
>
> Every **Answer in your pull request** line below is a question, and an unanswered question is an
> unfinished section. The checks can tell you whether your pipeline works; they cannot tell you
> whether you know why. That half is read, and it is read from your pull-request description.
>
> Answers go in the template's headings — the measurements under **The measurements**, the
> trade-offs under **Alternatives, and the price of what I chose**, the rest under **What I did**.
> One or two lines each. The numbers and the real error text are the evidence; nobody wants an essay.
>
> A pull request with an empty heading is sent back automatically, before anyone reads it.

## Section 1 · Two of them, and they really differ

**Write:** `lab-05/app/Dockerfile`, `lab-05/edge/**`, `lab-05/modules/stack/**`,
`lab-05/envs/integration/**`, `lab-05/envs/prod/**`

**What it must achieve:**

- `integration` and `prod` exist as **GitHub Environments** in your repository (Settings →
  Environments), and each deploy job says which one it is deploying with `environment:`
- each environment holds **its own value for the same secret names and the same variable name**.
  Not differently-named secrets in one place — the same names, two values, which is the mechanism:

  | | kind | why that kind |
  |---|---|---|
  | `DB_PASSWORD` | environment **secret** | a credential. Never printed, never in a file |
  | `APP_SECRET` | environment **secret** | the same |
  | `CAT_GREETING` | environment **variable** | not secret, and you want to see it in a log |

- `prod` carries a **protection rule**, so production waits for a human. That human is you
- `prod` is **deployable only from `main`** (Environments → prod → deployment branches)
- both copies run at once, in your space, behind your own nginx, reachable at the two paths above
- **two copies of the application per environment**, from ONE resource with `count` — `/whoami`
  must return two different answers in each environment
- each environment has **its own Postgres and its own network**. Integration's database must not be
  resolvable from prod's application
- `/ready` on the two environments returns **two different configuration hashes**. If they match,
  you have one environment wearing two names, and the hash is what says so
- nothing in `lab-05/envs/` or `lab-05/edge/` publishes a port except the front door, and the front
  door binds **127.0.0.1** only

**Answer in your pull request:** the two `/ready` hashes, pasted · which value you put in a secret and
which in a variable, and why that split · what happened the first time you pushed to `prod`, and
what you had to click · what your front door answered for `/prod/health` *before* you had applied
`prod`, and why that is the correct answer.

## Section 2 · One artifact, promoted

**Write:** `.github/workflows/lab-05.yml`, `lab-05/PROMOTION.md`

**What it must achieve:**

- one job builds and pushes the image to **GHCR** once, and one job **resolves it by digest**,
  before anything is deployed. Both deploy jobs are handed that digest
- **no `docker build` and no pull by tag in any deploy job.** The bytes in `prod` are the same bytes
  that were in `integration`. Not rebuilt from the same commit — the same bytes
- `prod` does not start until `integration` has deployed **and answered**
- each deployment is recorded as a **GitHub Deployment** with its URL, so your Environments page
  shows what went where and when. A job with `environment: {name, url}` does this for you
- a pull request **plans and applies nothing**; a push to `main` applies
- and the `prod` job does **not run on a pull request at all**. Work out why before you read the
  next paragraph
- `PROMOTION.md` carries the digest, the two deployment URLs from the Environments page, and the run
  that put them there

**Answer in your pull request:** the digest, and the exact line in your workflow where it is decided · what
would go wrong if each environment built its own image from the same commit · one thing that is
still not guaranteed to be identical between your `integration` and your `prod`.

---

### The gate catches the plan too

A job that claims `prod` is stopped by `prod`'s protection rule **whatever the job was going to
do** — including a `terraform plan` that changes nothing. Leave that job running on pull requests
and every pull request sits there asking a human to approve a diff. So it is skipped on
`pull_request`, and the plan a reviewer actually wants is integration's: the same configuration,
with different values.

## The three things lab 4 did for you, and where they are now

Lab 4 handed you one `uses:` and it did everything. This lab you write the deploy job yourself, and
the reason is not that writing YAML is educational:

> **A job that calls a reusable workflow cannot declare `environment:`.**

And `environment:` is the whole subject of this lab — it is what hands the job that environment's
secrets, what lets a protection rule stop it, and what puts the deployment on the Environments page.
So the deploy jobs are jobs, and the parts you do not have to write are two steps:

```yaml
      - id: cert
        uses: kse-ci-cd-basics-course/catshop-grader/catshop-cert@v1
        with: { signer: https://grizik.tech }
        # exports DOCKER_HOST, TF_VAR_docker_host, TF_VAR_port,
        # TF_VAR_bind_ip, TF_VAR_public_url — and queues for a deployment slot

      - id: state
        uses: kse-ci-cd-basics-course/catshop-grader/catshop-state@v1
        with:
          login: ${{ steps.cert.outputs.login }}
          state_name: lab-05-integration
        # mints the state credential, works out YOUR address, and checks it
        # with curl BEFORE terraform init — so a failure says what is wrong
        # instead of saying "invalid auth"
```

Then the four lines that are yours:

```yaml
      - run: |
          terraform init -no-color -reconfigure \
            -backend-config="address=${{ steps.state.outputs.address }}" \
            -backend-config="lock_address=${{ steps.state.outputs.lock_address }}" \
            -backend-config="unlock_address=${{ steps.state.outputs.lock_address }}"
```

`lock_address` is **not optional**. Leave it out of the file *and* out of init and the backend locks
nothing at all, silently, and two runs can write the same state.

The backend block itself is unchanged from lab 4 — six lines, no address, no credential. Three roots
means three copies of those six lines, and **that is correct**: a file with an address in it can
only ever serve one state.

### Lab 4 is holding your port

Your lab-4 stack published the one port your space was given, and docker will not give a port to
two containers. So the **first** thing your lab-5 front door tries to do fails:

```
Error: port is already allocated
```

Clear the space once, by hand, before the first real run. The reference shape is a
`workflow_dispatch` input — `clear_space` — on a step in the `edge` job that runs
`docker rm -f $(docker ps -aq)` against your own engine before anything is applied. You lose
nothing lab 4's own workflow cannot re-apply, and the 48-hour reaper would have done it for you
eventually.

### Your front door must answer `/health`, or nothing is routed at all

The Caddy fragment generated for your space carries `health_uri /health`, so Caddy checks your port
before it will send anything to it. A front door that answers 404 on `/health` is an upstream Caddy
believes is down, and **every** path under your prefix answers **503** — while your apply was green
and your containers are up.

Measured on the box: a stand-in started on a free port answered 503 through Caddy for about five
seconds, then 200 once the check had passed. So a 503 immediately after a deploy is normal and
short; a 503 that stays is your `/health`.

## The order, and the one 502 that is not a bug

```
build ──> resolve (one digest) ──> edge ──> integration ──> prod
```

`edge` is applied **first**, because each environment's proxy joins the network it creates. It is
also applied when nothing is behind it, and then `/integration/health` answers **502** — the route
exists, the thing behind it does not. That is correct, it is the first thing somebody reports as
broken, and section 1 asks you about it.

Two details you will meet in nginx, both measured rather than guessed:

- an upstream name written **literally** in `proxy_pass` is resolved once, at startup, and nginx
  **refuses to start** if it does not resolve. The front door has to start before either
  environment exists, so its upstream has to be a **variable**, with `resolver 127.0.0.11`
- `proxy_pass` **with a variable ignores the trailing-slash form** that normally strips the matched
  prefix. Without a `rewrite ... break`, `/integration/health` arrives at your application as
  `/integration/health`, something answers it, and the route looks right while being wrong

## Bonus · reports, cannot cost you marks

**Every bonus is reported in the same pull request**, under the heading it fits. A bonus with a
green check and no answer is not a bonus — the report *is* the work.

### + Roll it back

Deploy `prod`, then deploy `prod` again at the **previous** digest, **without building anything** —
a `workflow_dispatch` input that takes a digest is the whole feature. Paste both entries from the
Environments page. Say how long it took, and what a user saw in between.

### + The suite in front of production

The `_qa.yml` you wrote in lab 3, called against your **integration URL** instead of a container on
the runner, with its result gating `prod`. The suite already exists; what is new is that the thing
it tests is a deployment.

### + The environment that is not an environment

Add a third GitHub Environment that deploys nothing — a review gate, with a protection rule and no
job behind it. Say in one line what it is good for.

### + The plan knew before the deploy did

Make your `envs/<name>` root output a fingerprint of the configuration it is about to apply, built
the same way `app.py` builds its hash. Then `terraform plan` tells you the two environments are
identical **before** anything is deployed. Terraform will refuse the output until you say
`nonsensitive(...)` — explain in one line why it refuses, and why saying so is honest here.

### + Your prod database is not a prod database

Your two databases are two containers on one machine, inside one 512 MB budget, with no backup and
no separate credential boundary. Name two concrete things that can go wrong because of that, and
what you would change if this were real.

---

## The server, and how to be a good neighbour

Same machine, same limits, same ten deployment slots as lab 4. **Measured on the box, 10 December:**
the rootless engine costs ~95 MB and is shared between your environments; an environment — Postgres,
two app copies, a proxy — costs ~78 MB. Two environments plus the front door is **~265 MB** against
your 512 MB cap. It fits, with room. Your image storage is charged to a **2 GB disk quota**, and one
image is ~250 MB, so do not keep ten of them.

**Lab 6 adds nothing to this.** It changes what is already running — the same two environments, the
same front door, a new digest. If you find yourself deploying a `lab-06` stack beside this one, stop:
that is four environments in a 512 MB space, and it will not fit.

Your space is still wiped after 48 hours of nobody touching it. Re-running your pipeline is the
repair — and now the repair has an order: `edge`, then the environments.

## Handing it in

Pull request into your own `main`, template filled in, then a **submission issue** in
[catshop-submissions](https://github.com/kse-ci-cd-basics-course/catshop-submissions/issues/new/choose)
with the PR URL. The issue timestamp is your submission time.

A committed `.env`, a secret pasted into a workflow file, a digest that differs between your two
environments, or configuration you cannot explain, scores zero.
