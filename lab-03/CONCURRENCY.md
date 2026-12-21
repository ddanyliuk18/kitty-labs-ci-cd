# Two runs, one ref

## The rule

```yaml
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
```

The group is keyed on the workflow and the ref. A run on `lab-03` waits for, or replaces, only
another run of `pipeline-lab-03` on `lab-03`. Other branches, PRs and labs are left alone.

`cancel-in-progress` is an expression, not a bare `true`:

- **On a pull request it is true.** A PR run only tests and builds: `push` is false and the `qa`
  and `promote` jobs are skipped. A newer commit makes the older run worthless, and killing it
  loses nothing.
- **On a push to `lab-03` or a dispatch it is false.** Those runs push an image to GHCR and
  write `published.txt`. A running publisher is never killed. A newer run waits for it, and
  while it waits it replaces any older run that is still pending.

## What happened

Three `workflow_dispatch` runs of the same commit, `769ba78`, were started seven seconds apart.

| run | created (UTC) | result |
| --- | --- | --- |
| <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50889165077> | 20:13:56 | ran; **success**; jobs 20:14:01 → 20:15:17 |
| <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50889187831> | 20:14:03 | waited behind the first; **cancelled** at 20:14:12, with **0 jobs** started |
| <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50889210004> | 20:14:09 | waited; first job 20:15:20, three seconds after the first run ended; **success** |

The second run never got a runner. It sat pending until the third arrived. A group holds one
running and one pending run, so the newer pending run took the slot and the older one was
cancelled. The first run, mid-publish, was untouched.

## Why that cancellation was safe

- **Nothing of it had started.** With 0 jobs there was no test, no build, no push to GHCR, no
  `published.txt`. There was no half-finished state to clean up or to mistake for a result.
- **Nothing was lost.** The third run built the same commit and published it. That is the newest
  state of the ref, which is all the cancelled run would have produced.
- **The run that was publishing was not the one cancelled.** Its push and its promotion finished
  as a pair.

## Where cancelling would not be safe

If the same group used a bare `cancel-in-progress: true`, the third run would have killed the
first one while it was running. Depending on the second it landed in, that would leave:

- an image pushed to GHCR that QA never tested and nobody promoted: a tag pointing at bytes no
  gate ever passed;
- a QA stack killed before teardown. A hosted runner is thrown away, so nothing is left behind on
  GitHub, but on a self-hosted runner the containers and volumes would stay;
- in a later lab, a deploy stopped halfway, so one host has the new version and another the old
  one. That partial state is the one a cancel must never produce.

## What this does not show

The PR branch of the expression, a running PR run cancelled by a newer push, was not exercised:
no pull request from `lab-03` existed during the experiment. The cancelled run above came from
the non-cancelling path, through the pending-slot replacement.
