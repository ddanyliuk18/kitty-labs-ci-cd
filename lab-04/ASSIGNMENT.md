# Lab 4 — declare the place, do not click it

**Two sections, plus bonuses. Due Friday 12 December, 23:59 Kyiv.** After that, 80% maximum.

This lab runs on a **real server**, at a real URL, with your state in a real remote backend. It
costs you nothing and there is nothing to sign up for: you are given an account on the course
server, and the state backend is the course's own, on that same server. No cloud account, no card,
no bill, no third-party login — and no application of your own yet either. That is the next lab.
This one is about the place the application will live: a database, two copies of a web server and a
proxy in front of them, all written down instead of clicked.

Your place answers at:

```
https://grizik.tech/<your-github-login>/
```

**You are already registered** if you have submitted at least one lab — your space was created from
your submission issues. If you have never submitted, send me your repository link in the chat and I
will add you. You will know it worked when the `prove who this run is` step goes green; a `403`
there means you are not on the roster yet, which is not something you can fix from your side.

---

## Before anything else — how your pipeline proves who it is

**There is nothing to sign up for and no secret to store.** No account, no API token, no SSH key, no
password, nothing in your repository's Settings. If you find yourself creating a credential for this
lab, stop and re-read this section.

Your pipeline needs to prove who it is **twice**, and both proofs are tokens GitHub mints for that
one run and nothing else:

| what it needs | how it proves it | what it gets back |
|---|---|---|
| to reach **your Docker engine** on the course server | a GitHub OIDC token with `audience=catshop-vps`, sent to the course signer | an SSH certificate, valid **one hour**, one forced command, your account only |
| to read and write **your Terraform state** | a GitHub OIDC token with `audience=catshop-tfstate` | nothing — the token *is* the credential, sent as `TF_HTTP_PASSWORD` |

Both come from the same place: GitHub signs a short-lived JWT that says which repository and which
account this run belongs to. The course server checks that signature against GitHub's own public
keys and looks your account up in the class roster. **The `audience` is what keeps them apart** — the
certificate's token is refused by the state backend and the state token will not buy you a
certificate. That is the one job the `aud` claim has, and this lab has two services to show it on.

```
TF_HTTP_USERNAME=oidc      <- a placeholder. HTTP Basic needs a username field;
                              the server throws it away. Any string works.
TF_HTTP_PASSWORD=<token>   <- the whole credential: the OIDC token itself,
                              minted seconds earlier, good for minutes.
```

Nothing is stored anywhere. Not on the server, which keeps only the token's id in memory until it
expires. Not on the runner, where it lives in the job's environment and is masked out of the logs.
Not in your repository — `backend.tf` has no address and no password in it, which is section 2.

### The two things that are actually required of you

1. **`permissions: id-token: write`** in the workflow. Without it GitHub mints no token at all, both
   proofs fail, and the first step says so in as many words. It is already in the file you were given.
2. **The repository is under your personal account.** The server identifies you from the GitHub claim
   `repository_owner_id`, and that is also what decides whose state you may write. A repository owned
   by an organization presents the organization's id, which is not on the roster, and is refused.

### How you know it worked

The step called **`prove who this run is`** goes green, and the step after it prints the address your
state will live at. If either fails, the message names the cause — read it, because Terraform's own
version of these errors does not (section 2 explains why).

| the run says | what is wrong |
|---|---|
| `The workflow needs 'permissions: id-token: write'` | that line is missing from your workflow |
| `account 12345678 is not on the roster` | you are not enrolled yet, or the repository belongs to an organization. Send me your repository link — you cannot fix this from your side |
| `token audience is not 'catshop-tfstate'` | the mint step asked for the wrong audience. Yours should not have been edited |
| `that is not your state — your address is /tfstate/<login>/<name>` | something is pointing at another student's state. You should never see this unless you edited the address by hand |
| `your space is being created — re-run this job in a few minutes` | you are on the roster and the server has not caught up. Not an error; re-run |
| `403` on `prove who this run is` | the roster again. Same answer as above |

> **What changed on 8 December.** This lab used to begin with signing up for HCP Terraform, creating
> a workspace and pasting an API token into your repository. HashiCorp has an open incident that
> stops a free-tier account creating an organization at all, so the course now runs its own state
> backend on the server your stack already deploys to. If you made an HCP account for this lab, you
> can forget it — nothing here uses it, and there is no token to keep.

### Your whole workflow file

You do not write the deployment plumbing. **`.github/workflows/lab-04.yml` is already in your
repository** — this is what it says, and you do not need to change a line of it:

```yaml
name: lab 4
on:
  push:
    branches: [main]
    paths: ["lab-04/**", ".github/workflows/lab-04.yml"]
  pull_request:
    paths: ["lab-04/**", ".github/workflows/lab-04.yml"]
  workflow_dispatch:          # run it by hand, from any branch — see below
    inputs:
      mode:
        description: "apply = build it · plan = only say what would change"
        type: choice
        options: [apply, plan]
        default: apply
      reset:
        description: "clear my space first (only if you deployed lab 4 before 9 Dec)"
        type: boolean
        default: false

permissions:
  contents: read
  id-token: write             # without this there is no token and no certificate

jobs:
  deploy:
    uses: kse-ci-cd-basics-course/catshop-grader/.github/workflows/lab-04-deploy.yml@v1
    with:
      path: lab-04
      state_name: lab-04
      state_audience: catshop-tfstate   # not catshop-vps — see below
      tf_http_username: oidc            # a label; the server discards it
      mode: ${{ inputs.mode || 'auto' }}
      reset: ${{ inputs.reset || false }}

  config:
    name: "section · config"
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }
      - uses: kse-ci-cd-basics-course/catshop-grader/lab-04@v1
        with:
          section: config
          path: lab-04
```

**Four inputs, no secrets.** Three of them describe the state backend — where the state is, what it
is called, and which audience authorises the write — and they are in your file because that is the
configuration, and configuration belongs where you can read it. There is no `hcp_org`, no
`TF_API_TOKEN`, nothing in your repository's settings to fill in.

Notice what is *not* an input. The password is not, and it is not an omission: a `with:` value is
not masked and is readable from the run's parameters, so a token there would be a token published.
It is minted inside the job that uses it, which is also the only place it can be minted — the mint
endpoint exists per job. Your pipeline proves who it is twice — once for a one-hour certificate to the
server, once for permission to write your own state — and both are tokens GitHub mints for that run
and nothing else. If you find yourself wanting an SSH key or a stored token, you have taken a wrong
turn.

### Running it by hand, from a branch

**Actions → lab 4 → Run workflow.** The branch dropdown is a real choice: a run you start yourself
**applies**, from whatever branch you picked. Two reasons you will want it:

- your space is collected after **48 idle hours**, and a manual run rebuilds it
- a `plan` cannot tell you whether nginx actually routes. Sometimes a branch has to be tried for real

One catch, and it is GitHub's rather than ours: a workflow only appears under *Run workflow* if the
file exists on your **default branch**. So `lab-04.yml` has to reach `main` once — after that you can
dispatch it against any branch, including one where you are still editing the Terraform.

> **If you already deployed lab 4 before 9 December, your first run needs `reset`.** The state used
> to live in HCP Terraform and now lives on the course server, so your containers exist and your new
> state has never heard of them. Terraform's first act is to create the network, your space already
> has one, and the apply stops on a message that explains neither the cause nor the cure. Do it once:
> **Run workflow**, tick **reset**, run. That clears your space so the first apply starts from
> nothing — you lose nothing you cannot re-apply. The pipeline detects this case and tells you, so
> you do not have to recognise it yourself.

There is **one space and one state per student**, so applying from a branch replaces whatever `main`
last deployed. That is deliberate, not a loophole: the lock is what stops two runs doing it at once,
and finding out what the second run says is one of the bonuses.

**Two checks, and that is the whole rubric.** `section · config` reads your files and needs no
server at all, so it answers in seconds even when the box is busy. `deploy` is the required pair —
your stack applies, and a second plan is empty. The drift step inside it is a bonus: it reports and
can never cost you a mark.

Note the `paths:` filter. It covers the Terraform folder and nothing else: editing a README is not a
reason to touch infrastructure. Note also that it plans on a pull request and applies on `main` —
the shape lecture 6 argued for, and the reason you see your plan before it happens.

There is **no secret for the server** anywhere in that file. Your pipeline proves who it is with a
token GitHub mints for the run, and gets back a certificate valid for one hour that can run exactly
one command in exactly one account. If you find yourself wanting an SSH key, you have taken a wrong
turn.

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

## Section 1 · The place, declared

A network, a volume, a **database**, **two copies of a web server from one resource**, and a
**proxy** in front of them. Public images only — you build nothing and you start nothing by hand.

**Write:** `lab-04/terraform/main.tf`, `lab-04/terraform/variables.tf`,
`lab-04/terraform/outputs.tf`, `lab-04/terraform/backend.tf` (section 2), `lab-04/terraform/nginx.conf.tftpl`
(the proxy's configuration, and the file the grader reads by name — any further templates are
yours to name)

**Requirements:**

- `required_version` is set, and `required_providers` pins **`kreuzwerker/docker`** at a version —
  not at whatever the registry served today
- the provider's `host` comes from a **variable**. The workflow sets it as `TF_VAR_docker_host`; a
  default that only works on your own machine is a default that breaks in CI
- **four names are fixed**, because one grader reads every configuration in the class: the variables
  `docker_host`, `port` and `bind_ip`, and the output `url`. Everything else is yours
- one `docker_network`, one `docker_volume`, and **three containers**: a database, the web copies,
  and the proxy
- the database is **`postgres:16-alpine`**, its volume is mounted at its data directory, and it
  **publishes no port at all**. Containers find each other by name on the network; a database on a
  host port is reachable by anything that can route to the box
- its password is **not typed into the file**. Take it from a variable or generate it with
  `random_password` — and then notice where it ends up, which is what one of the bonuses is about
- the web copies are **`nginx:1.27-alpine`** with `keep_locally = true`, and they are **one
  resource with `count`**, never two blocks that happen to look alike. No `build` block in this lab
- the proxy is the **only** container with a `ports` block, and it binds to **`var.bind_ip`** on
  `var.port`. Both are given to you
- `nginx.conf.tftpl` is **rendered with `templatefile(...)`** — the proxy's configuration comes
  out of Terraform, not out of a file you hand-edited. Typing `web-0` and `web-1` into the template
  passes this section; generating them with a `%{ for ... }` loop is the *Raise it to three* bonus,
  and that bonus is where you find out what the difference costs
- `GET /health` through your URL returns `200`, and `GET /whoami` returns the answering copy's
  hostname. nginx does both on its own — `return 200 "ok\n";` and `return 200 "$hostname\n";` — so
  no application code is needed. Several requests to `/whoami` must return **more than one** name
- `terraform init && terraform apply` is the whole command. No shell script, no `local-exec`, no
  `compose` file hiding underneath

**Answer in your pull request:** what `terraform apply` created in what order, and what in your file decided
that order · the rendered upstream block, and what it looks like after you change `count` · why the
database has no `ports` block and still works.

## Section 2 · The state is the point

**Write:** `lab-04/terraform/backend.tf`, and a `.gitignore` that means it

Terraform's `http` backend is the one that speaks plain REST: five requests — read
the state, write the state, delete it, take a lock, give it back. The course server
answers them. **The whole file is six lines:**

```hcl
terraform {
  backend "http" {
    lock_method    = "POST"
    unlock_method  = "DELETE"
    retry_wait_min = 5
  }
}
```

That is not an abbreviation. Read what is missing and why, because both answers are
the section.

### Where is the address?

Supplied at `terraform init`, by the pipeline, which already knows who you are:

```bash
terraform init \
  -backend-config="address=$ADDR" \
  -backend-config="lock_address=$ADDR/lock" \
  -backend-config="unlock_address=$ADDR/lock"
```

`$ADDR` is `https://grizik.tech/tfstate/<your-login>/lab-04`, and your login comes
out of the **OIDC token the run proves itself with** — not out of a file you typed
it into. The run summary prints the address it used; that is where you read it.

This is **partial backend configuration**, and it is the point. A login or a lab
number written into `backend.tf` is a file that can only ever hold one state —
and lab 5 needs *one* configuration to serve three states, which is the
same file with three different `-backend-config` values. A login typed by hand is
also a `403` you cannot debug.

### Where is the authentication?

Split in two, and the two halves are stored in different places for a reason.

The **username** is configuration, so it is an input in your workflow file:

```yaml
    with:
      tf_http_username: oidc
      state_audience: catshop-tfstate
```

The **password** is a credential, so it is in the environment of the one job that
needs it and nowhere else:

```
TF_HTTP_USERNAME=oidc                                   # from your input
TF_HTTP_PASSWORD=<this run's OIDC token, minted seconds earlier>
```

The `http` backend reads those two variables itself and sends them as HTTP Basic.
**The username is a placeholder** — Basic auth has a field for one and the server
throws it away; `oidc` is just a readable thing to put there. The password is the
whole credential.

That asymmetry is the lesson, and it is the rule for every pipeline you will write:
**what configures a thing goes in the file; what authorises it does not.** The
address, the state name and the audience are all in your `lab-04.yml`, in plain
sight, and reviewing them is easy. The token is in one job's environment for a few
minutes. If you ever find yourself about to put the second kind in the first place
because it is more convenient, that is the moment this lab exists for.

And it is the **OIDC token itself**, straight from GitHub. Not a password, not
something the signer issued: your run asks GitHub for a token with
`audience=catshop-tfstate`, and the state backend verifies that token's signature
against GitHub's own public keys. Two tokens exist in this lab, from the same
issuer, told apart only by audience — `catshop-vps` goes to the signer and comes
back as an SSH certificate for Docker, `catshop-tfstate` is this password. Neither
works in the other's place, which is the `aud` claim doing the only job it has.

Nothing is stored anywhere: not on the server, which keeps only the token's id in
memory until it expires; not on the runner, where it lives in the job's
environment and is masked out of the logs; and not in your repository. The token lives minutes, is
scoped by `audience` to the state backend alone — the certificate's token will not
work here and this one will not get you a certificate — and the server binds it to
one state. There is nothing to commit and nothing to rotate.

This backend *does* accept `username` and `password` arguments. **Do not use them.**
That is how a token reaches git, and it scores zero.

### Requirements

- `backend.tf` declares **`backend "http"`**. A `backend "local"` block, a `cloud {}`
  block, or no block at all fails this section. `cloud {}` cannot sit beside a
  backend block either — Terraform rejects both together with an error about
  duplicate configuration that explains nothing
- `lock_method = "POST"` and `unlock_method = "DELETE"`. These *do* belong in the
  file: `init` supplies addresses, not verbs. The defaults are the HTTP verbs `LOCK`
  and `UNLOCK`, which this server answers `405` to and many corporate proxies refuse
  outright
- **no address, and no credential.** An address in the file still works — the
  pipeline overrides it — but it is marked as a judgement call to explain, because
  it is a file that cannot serve lab 5
- **a second `terraform plan` reports no changes.** Graded on the exit code, not on
  the words "No changes." appearing in a log
- no state file is committed, and `git log` has never seen one
- `terraform destroy` leaves nothing behind: no container, no network, no volume

**`terraform workspace` does not work here**, and the error will not explain itself.
The `http` backend is not in the list of backends that support named workspaces —
AzureRM, Consul, COS, GCS, Kubernetes, Local, OSS, Postgres, Remote and S3 are. An
environment is a *different state name* instead, which is what lab 5 will ask you
for three of. `terraform workspace new dev` answers `workspaces not supported`, and
that is the backend telling you the truth.

**Running Terraform locally** needs the same three `-backend-config` values and a
token, which you do not have outside a run. Read your state with
`terraform state pull` from inside the pipeline instead — the bonus below does
exactly that.

**Answer in your pull request:** where your state lives now, and what would have
happened on the second run if it had lived on the runner · what `terraform destroy`
printed · why your `backend.tf` contains neither your login nor a password, and what
each of those would have cost you.

## Bonus · reports, cannot cost you marks

**Every bonus is reported in the same pull request**, under the heading it fits. A bonus with a
green check and no answer is not a bonus — the report *is* the work.

None of these costs money. Do as many as you like, or none.

### + Drift, and the plan that notices it

Stop **one web copy** behind Terraform's back, look at what each side believes, then put it back
with Terraform rather than by hand. You have no shell on the server, so you do this through the
Docker API your pipeline already talks to — one step in a workflow, with `DOCKER_HOST` already set
for you.

**Write:** `lab-04/DRIFT.md`

**Requirements:**

- one copy is stopped **without Terraform**, so the state still says it is running
- **your URL keeps answering `200`.** That is the finding, not luck: the proxy has another copy to
  reach. It needs `proxy_next_upstream` and a `proxy_connect_timeout` short enough that the retry
  happens inside the request — a stopped container refuses the connection instantly, and without
  those two lines the refusal is what your caller gets
- `terraform plan` notices anyway, exits **2**, and reports exactly **one** resource to put back —
  not the network, not the volume, not the database, which really are still there
- `terraform apply` repairs it, and `/whoami` returns two names again
- `DRIFT.md` records the `plan` line as it printed, what `apply` then did, and the one sentence that
  explains **why Terraform knew** — the mechanism, not the observation

> Your place is removed automatically after 48 hours of nobody touching it. That is not a
> malfunction: it is this same experiment arriving by itself, and re-running your pipeline is the
> repair.

**Answer in your pull request:** why `plan` proposed one resource and not four · what your users saw while
one copy was down, and which line in your template decided that · what would have happened if you
had deleted the workspace's state instead of the container.

### + Raise it to three

Change `count` to 3 and apply. If your upstream list is generated, this is a one-line change and
the proxy picks up the third copy by itself; if it is not, this is where you find out. Show the
rendered block before and after, and say what `plan` proposed.

### + The state is a secret

Your database password is in your state, whether you generated it with `random_password` or passed
it in. Find it. You have no shell on the server — your certificate runs one command — so you read
your state the way you would read it against any backend:

```bash
terraform state pull > state.json
jq '[.resources[].instances[].attributes | keys] | flatten | unique' state.json
```

**Print the key names, not the values.** A pipeline log is not a private place, and that is half the
lesson. Then say in the pull request who else can read those values where they are stored — the
answer includes at least one person — and what that means for every password a pipeline ever
creates.

### + Two applies at once

Start a second run while the first is still applying — the manual dispatch above makes this easy,
and a branch is a fine place to start it from. Say what the second one said, which part of the
system said it, and where the ID it printed came from. One sentence on what would have happened
without it.

### + What this would cost rented

Price the same shape at a cloud you do **not** have an account with: a load balancer, two small
instances, a managed database. One line per resource, what the whole thing costs a month if nobody
ever sends it a request, and which single line is the most expensive. No account, no card — this is
research, not a deployment.

---

## The server, and how to be a good neighbour

You share one machine with the rest of the class. It is not generous, and the limits are real rather than
advisory:

| | |
|---|---|
| memory | 512 MB, plus 128 MB of swap |
| CPU | half a core |
| processes | 512 |
| disk | 2 GB |
| deployments at once | **10 across the whole class** |

If all ten deployments are busy when your job starts, it **waits** — you will see a step called
*"Wait for a free deployment slot"* counting down. That is normal near a deadline. If it gives up,
the message says so in as many words: nothing was created, nothing was broken, re-run the job. A
failure that says *"this is not a problem with your code"* is not a problem with your code.

You cannot reach another student's account, containers, ports, home directory or processes. Please
do not spend the lab finding out — if you do find a way, tell me, and I will say so in the lecture
with your name on it.

---

## Handing it in

Pull request into your own `main`, template filled in, then a **submission issue** in
[catshop-submissions](https://github.com/kse-ci-cd-basics-course/catshop-submissions/issues/new/choose)
with the PR URL. The issue timestamp is your submission time.

A committed state file, a committed token, or configuration you cannot explain, scores zero.
