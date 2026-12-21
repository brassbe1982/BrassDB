# Transactional outbox

An event written with `brass_emit()` commits or rolls back together with
the business change around it, so a committed payment can never lose its
"payment posted" event, and a rolled-back one never sends it. A separate
process runs `brass_outbox_dispatch()` (or `brass_outbox_worker()`),
which hands each committed event to the handler for its topic: refresh
the analytics extracts, send an SMS, call another system.

## Usage

``` r
brass_emit(topic, payload = list(), key = NULL, pool = "default")

brass_outbox_dispatch(
  handlers,
  batch = 100L,
  max_attempts = 8L,
  backoff_s = 5,
  stale_minutes = 10,
  pool = "default"
)

brass_outbox_worker(
  handlers,
  poll = 5,
  max_seconds = Inf,
  pool = "default",
  ...
)

brass_outbox_status(pool = "default")

brass_outbox_retry(ids, pool = "default")

brass_outbox_prune(keep_days = 30, pool = "default")
```

## Arguments

- topic:

  Event topic, for example `"payment.posted"`.

- payload:

  A list, stored as JSON.

- key:

  Optional business key (an invoice number), for idempotent handlers and
  searches.

- pool:

  Pool name.

- handlers:

  Named list of functions `function(payload, event)`, one per topic.

- batch:

  Most events handled in one call.

- max_attempts:

  Attempts before an event is `dead`.

- backoff_s:

  Delay before the first retry; each later retry doubles it (at most one
  hour).

- stale_minutes:

  An event `processing` for longer is claimed again.

- poll:

  Seconds between checks when no notification arrives.

- max_seconds:

  Stop after this many seconds (`Inf`: run until the process is
  stopped).

- ...:

  Passed to `brass_outbox_dispatch()` (`batch`, `max_attempts`,
  `backoff_s`, `stale_minutes`).

- ids:

  Event ids of `dead` events to try again.

- keep_days:

  Done events older than this are deleted.

## Value

`brass_emit()`: the event id.

`brass_outbox_dispatch()`: a one-row data frame with `done`, `retried`
and `dead` counts.

`brass_outbox_worker()`: total events handled, invisibly.

`brass_outbox_status()`: one row per topic and status with `n`, and
`oldest_pending_s`, the age of the oldest pending event (the lag).

`brass_outbox_retry()`: events put back.

`brass_outbox_prune()`: events deleted.

## Details

Delivery is at least once: a handler that fails is retried with growing
delays, and after `max_attempts` the event is `dead` and shows in
`brass_outbox_status()` for someone to look at. A dispatcher that died
mid-event leaves it `processing`; it is picked up again after
`stale_minutes`. Handlers must therefore be idempotent: the event `id`
is unique and can be recorded to skip a repeat.

Events live in table `brass_outbox`
([`brass_outbox_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_outbox_setup.md)).
On PostgreSQL each event also sends `NOTIFY brass_outbox` at commit, so
a waiting worker starts at once instead of at its next poll; several
dispatchers can run side by side (`FOR UPDATE SKIP LOCKED`).

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_outbox_setup()
brass_transaction(function() brass_emit("payment.posted", list(amount = 1000)))
#> [1] 1
brass_outbox_dispatch(list(payment.posted = function(payload, event) TRUE))
#>   done retried dead
#> 1    1       0    0
brass_outbox_status()
#>            topic status n oldest_pending_s
#> 1 payment.posted   done 1               NA
brass_close()
```
