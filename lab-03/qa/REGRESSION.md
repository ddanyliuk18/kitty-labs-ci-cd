# The incident, and the case it produced

## What broke

The counter loses visits when the app runs without `DATABASE_URL`. It falls back to the file
store, `/data/visits.txt`, and under concurrent load it even moves backwards.

Reproduced on 2026-12-21 with the image this pipeline builds, run locally: 50 simultaneous
`GET /visits` (threads released together by a barrier), then one more request:

| store | visits before | burst | visits after | expected | lost |
| --- | --- | --- | --- | --- | --- |
| file (no `DATABASE_URL`) | 1 | 50 | 5 | 52 | 47 |
| file | 6 | 50 | 3 | 57 | 54 |
| file | 4 | 50 | 6 | 55 | 49 |
| postgres (the QA stack) | 3 | 50 | 54 | 54 | 0 |

Why it happens:

- `bump_file()` reads the file, adds one and writes it back. Two requests that read the same
  number both write the same `n + 1`.
- `write_text()` empties the file before it writes. A request that reads in that instant
  gets `""`, which the app counts as `0`. That is why the counter went from 6 to 3.

Postgres keeps every visit, because each one is a row. The same burst showed a second defect
there:

- About half of the 50 visitors were handed a number that another visitor also got (23–25
  distinct numbers out of 50).
- `INSERT` and `count(*)` run in one transaction, and two concurrent transactions count the
  same total.
- That one is not tested here: `app.py` may not be changed in this lab, so a test for it could
  only ever be red or marked as expected to fail.

## The case it produced

`test_a_burst_of_visits_loses_none` in `test_behaviour.py`:

- It sends 30 simultaneous visits, then one more, and requires the final count to be exactly
  `before + 31`.
- Against the QA stack (Postgres) it passes. Against the same image in file mode it fails
  with `30 visit(s) lost in a burst of 30`.

`test_ready_reports_the_postgres_store` is its companion: it says *why* before the burst
shows *what*.

- The failure to guard against is a stack or an image that silently loses `DATABASE_URL`.
- Such an app still answers `/health` and `/visits`, so all five given scenarios stay green.
- It is counting into a file that dies with the container.

## The check a branch rule would require

- Branch protection requires a check by its job name: `qa / suite (no-partner)` and
  `qa / suite (partner)`, that is the caller's job, then the reusable job and its matrix row.
- Renaming `qa`, `suite` or a matrix `row` renames the check. A required check that never
  reports blocks every merge until the rule is updated.
