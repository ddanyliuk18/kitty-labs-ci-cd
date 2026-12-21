# The incident, and the case it produced

## What broke

The visit counter does not survive concurrent load when the app runs without `DATABASE_URL`.
In that case the app falls back to the file store, `/data/visits.txt`.

- Some visits in a burst are not counted.
- The counter is also **reset**: it ends below the number it already held before the burst.

Reproduced on 2026-12-21, locally, with the image this pipeline builds:

- each trial used a fresh container;
- 20 sequential visits came first, so the counter holds a known 20;
- then 50 simultaneous `GET /visits` (threads released together by a barrier);
- then one more visit.

The expected final count is therefore 71.

| store | trials | counter before the burst | final count | burst answers ≤ 20 | distinct numbers in the burst |
| --- | --- | --- | --- | --- | --- |
| file (no `DATABASE_URL`) | 5 | 20 | **2, 3, 3, 4, 7** (expected 71) | 35–43 of 50, lowest 1 | 13–24 of 50 |
| postgres (the QA stack) | 3 | 20, 91, 162 | exactly the expected value, every time | 0 | 25–29 of 50 |

Every answer was a `200`. Why the file store fails:

- **Lost updates.** `bump_file()` reads the number, adds one and writes it back. Requests that
  read the same number all write the same `n + 1`.
- **Resets.** In a counter that held 20, burst requests answered `1`. Such a request read an
  empty file, which `bump_file()` counts as `0`. The likely cause is that `write_text()`
  truncates the file before it writes. Corrupt digits would have been a `503` (`int()` fails),
  and none appeared. So a reset wipes visits stored *before* the burst, not only the burst's own.
- The first measurement mixed the two up. It reported "lost = expected − final", which came out
  above 50 for a burst of 50 when the counter had reset. The table above separates them.

Postgres counts every visit, because each one is a row. The same bursts showed a second defect
there:

- About half of the visitors were handed a number that another visitor also got.
- `INSERT` and `count(*)` run in one transaction, and two concurrent transactions count the
  same total.
- That one has no case here: `app.py` may not be changed in this lab, so a test for it could
  only be permanently red or marked as expected to fail.

## The case it produced

`test_a_burst_of_visits_loses_none` in `test_behaviour.py`:

- It sends 30 simultaneous visits, then one more, and requires the final count to be exactly
  `before + 31`.
- Against the QA stack (Postgres) it passes.
- Against the same image in file mode it fails with
  `counter at 2 after a burst of 30 on 1; expected 32`.

`test_ready_reports_the_postgres_store` is its companion: it says *why* before the burst
shows *what*.

- The failure to guard against is a stack or an image that silently loses `DATABASE_URL`.
- Such an app still answers `/health` and `/visits`.
- Run against it, all five given scenarios passed (7 passed, 2 failed: only these two cases
  went red). It is counting into a file that dies with the container.

## The check a branch rule would require

- Branch protection requires a check by its job name: `qa / suite (no-partner)` and
  `qa / suite (partner)`, that is the caller's job, then the reusable job and its matrix row.
- Renaming `qa`, `suite` or a matrix `row` renames the check. A required check that never
  reports blocks every merge until the rule is updated.
