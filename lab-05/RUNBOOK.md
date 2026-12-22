# Lab 5 runbook

How this stack is set up, deployed for the first time, rolled back and repaired.
Every step that changes repository settings, the course space or `main` is done
by the repository owner by hand. The pipeline never changes settings.

## 1 · Repository settings (once, BEFORE the first push to `main`)

This is a precondition, not a suggestion. The approval click lives in these settings, not in the
workflow. The job `prod-gate` reads them from the API on every run that could deploy, and it keeps
`prod` (and `sign-off`) from starting when:
- `prod` does not exist;
- `prod` has no required reviewer;
- `prod` allows anything other than **exactly one deployment branch, `main`**. This refuses *All
  branches*, *Protected branches* (any protected branch could deploy), a pattern such as `main*` or
  `*`, a second branch and any tag rule;
- the rule cannot be read.

With `RELEASE_REVIEW_GATE=on` it checks `release-review` the same way. It needs only
`deployments: read`, uses the run's own `GITHUB_TOKEN` and names no Environment, so it can never create
one.

| what | where | value |
|---|---|---|
| visibility | Settings → General | **public** (protection rules are free on public repositories) |
| Environment `integration` | Settings → Environments → New | no protection rule, deployment branches: all |
| Environment `prod` | Settings → Environments → New | **Required reviewers: the owner**, **Prevent self-review: off** (with one reviewer, on would make your own run unapprovable), Deployment branches: **Selected branches → `main`** |
| Environment `release-review` (bonus) | Settings → Environments → New | **Required reviewers: the owner**, Prevent self-review: off, branches: `main`. No secrets. No job deploys anything with it |
| repository variable `RELEASE_REVIEW_GATE` | Settings → Secrets and variables → Actions → Variables | `on` **only after** `release-review` exists with its rule |

Create `release-review` before setting `RELEASE_REVIEW_GATE=on`. A job that names a missing
Environment makes GitHub create it **without** a protection rule, so the gate would open by itself.

Each of `integration` and `prod` holds the **same names** with **different values**:

| name | kind | rule |
|---|---|---|
| `DB_PASSWORD` | Environment **secret** | 20–128 characters from `A-Z a-z 0-9 _ -` (it goes into `DATABASE_URL` unescaped) |
| `APP_SECRET` | Environment **secret** | at least 20 characters |
| `CAT_GREETING` | Environment **variable** | 1–64 printable ASCII characters, no `< > &`, different per environment |

Generated and stored without being shown anywhere (PowerShell 7.4+ and an authenticated `gh`):

```powershell
$repo = "ddanyliuk18/kitty-labs-ci-cd"
foreach ($env in "integration", "prod") {
  [System.Security.Cryptography.RandomNumberGenerator]::GetHexString(48, $true) | gh secret set DB_PASSWORD --env $env --repo $repo
  [System.Security.Cryptography.RandomNumberGenerator]::GetHexString(48, $true) | gh secret set APP_SECRET  --env $env --repo $repo
}
gh variable set CAT_GREETING --env integration --repo $repo --body "meow from integration"
gh variable set CAT_GREETING --env prod        --repo $repo --body "Prod says meow"
gh secret list --env integration --repo $repo; gh secret list --env prod --repo $repo   # names and dates only
```

Nothing is written to a file and nothing is printed. A lost value is not recovered: it is
regenerated (for `DB_PASSWORD` see §5 first).

The image `ghcr.io/<owner>/catshop-lab05` may stay **private**: the build labels it with this
repository, and every deploy job pulls it with its own `GITHUB_TOKEN` (`packages: read`), which
expires with the job.

## 2 · Lab 4 → lab 5, once

Lab 4's proxy holds the space's only port, so the first lab-5 `edge` apply fails with
`port is already allocated`. Lab 5's objects are all named `lab05-*` and do not collide with lab 4's
`catshop-*` ones. The port is the only thing they collide on.

**Only after lab 4 is finished and its server evidence is collected**, with the owner's go-ahead:

1. Actions → **lab 5** → Run workflow → branch **main**
2. `clear_space` ✔, `clear_space_confirm` = `remove-every-container-in-my-space`
3. The `edge` job lists every container, removes **all containers in the space** (lab 4's four), lists
   them again, then applies the edge. The step is skipped unless both inputs are given on `main`. A
   wrong confirmation fails the job before the certificate is even requested.

What it does **not** remove: volumes, networks, images and lab 4's state `lab-04`. That state still
lists the removed containers; lab 4's own workflow would re-create them, and would fail on the port.

## 3 · The first real run, and every run after it

```
build ──> resolve ──> edge ──> integration ──> qa ──> [sign-off] ──> prod (waits for a click)
                └──> prod-gate (the rule on prod exists) ─────────────────┘
```

`qa` is lab 3's `.github/workflows/_qa.yml`, called with `base_url` set. Then it skips lab 3's
compose job and runs `lab-05/qa` against the integration URL, expecting the digest of the `image` it
was handed. Without `base_url` the file behaves exactly as in lab 3.

- **pull request** → build, resolve, plan `edge`, plan `integration`. Nothing is applied, and
  `prod-gate`, `qa`, `sign-off` and `prod` do not run.
- **push to `main`** (the merge) → everything, in that order. `prod` stops at *Review deployments*.
  If `prod-gate` is red, read its log: it names what is missing in §1. Integration is still deployed
  and tested; only `prod` and `sign-off` wait.
- Each deploy job ends with `the environment answers, with this digest`. It checks, through Caddy, that
  `/version` reports the resolved digest, that `/ready` is ready and reports the fingerprint the plan
  computed, and that two copies answer.

## 4 · Roll back (or forward) without building

Actions → **lab 5** → Run workflow → branch **main** → `digest` = the previous `sha256:…`
(from `PROMOTION.md`, or the run summary of the earlier deploy). `build` is skipped. `resolve` checks
the digest exists in GHCR, then integration, QA and prod (with its click) run as usual on those bytes.

To prove that a red QA blocks prod: the same dialog with `qa_break` ✔. The suite then expects a digest
nobody built and fails, and `prod` is skipped.

## 5 · Known sharp edges

- **Changing `DB_PASSWORD` on a running environment breaks it, while the apply is green.** Postgres reads
  `POSTGRES_PASSWORD` only when it initialises an empty volume. Measured locally: apply OK, then `/ready`
  answered `503 … password authentication failed for user "catshop"`. Restoring the old value fixed it,
  and the data was still there. To rotate: `ALTER ROLE catshop PASSWORD …` inside the database first,
  then change the secret.
- **Destroy order**: environments first, then `edge`. The edge network cannot be removed while a proxy
  is attached to it.
- **48 hours idle** and the space is collected. The repair is a re-run: Run workflow with `digest` set to
  the digest in prod.
- Changing a container's shape (healthcheck, networks …) without changing the image or the environment
  keeps its name, and create-before-destroy then fails with *name already in use*. The old copy keeps
  serving. Change something in `random_id.revision`'s keepers (or `terraform apply -replace`).
