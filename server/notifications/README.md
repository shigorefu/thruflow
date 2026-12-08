# Notification worker scheduling

The API and delivery contract live in [Notifications](../../docs/NOTIFICATIONS.md).
The Python service is separate from the Apple app targets and has no pip
runtime dependencies. Run one HTTP/worker service process per SQLite database,
as in `compose.yml`.

## Event-driven scheduling

The worker drains due events, then waits on a condition until the earliest
queued delivery/retry deadline, queued event expiration, or hourly retention
maintenance. An empty queue waits for maintenance; it does not query SQLite
every quarter second. Successful registration, replacement, revocation and
completion transactions notify the condition after commit. A generation counter
captured before reading work prevents a committed write between the empty claim
and the condition wait from being lost. Failed and idempotent snapshots do not
produce schedule-change notifications. Stop explicitly wakes the condition.

Retryable APNs results retain the existing five-attempt bound, exponential
backoff and 25-second delivery window. Temporary SQLite failures back off one
second and leave the worker alive. The worker retains a claimed event or a
completed transport result until the corresponding database operation succeeds;
retrying a database finish does not repeat the APNs request. Completion and a
410 response's token disable commit together. Cancellation and token/version
checks still invalidate obsolete claims. A recovered claim past its delivery
window expires without a send. Restart recovery remains at least once: a crash
after APNs acceptance and before durable completion can still duplicate delivery.

A nonblocking advisory lock in `<database>.owner` enforces the existing single
service owner assumption before startup recovers `sending` rows. A second
service fails without modifying those rows. Process exit releases the lock;
normal shutdown joins the worker before closing SQLite and releasing ownership.
Do not delete or replace the ownership file while a service is running.
Read-only SQLite inspection remains possible. All schedule writes must go
through the owning service; direct SQLite writers cannot notify its condition.
The owner lock uses `fcntl`, supported by the deployment's Linux container and
macOS development environment. Stop the old service before starting another
service against the same queue; this is not a multi-worker queue protocol.

The standard-library HTTP server's existing half-second shutdown polling and
Docker's 30-second health check remain unchanged. Condition timeouts use relative
waits computed from wall-clock deadlines; an isolated wall-clock jump is observed
at the next committed change or maintenance wake (at most one hour). These
limits do not establish a zero-wakeup process or real-time delivery guarantee.

## Offline checks

From the repository root, the normal suite uses localhost HTTP integration:

```sh
python3 -m unittest discover -s server/notifications -p 'test_*.py'
```

Where binding a localhost socket is prohibited, an explicit test-only adapter
runs the same HTTP handler/parser/response checks entirely in memory:

```sh
THRUFLOW_HTTP_TEST_TRANSPORT=memory python3 -m unittest discover -s server/notifications -p 'test_*.py'
```

This adapter does not validate real socket accept, concurrency, timeouts or
shutdown. Neither mode contacts APNs; cryptographic checks use disposable keys.
The scheduler cases cover empty idle waits, nearest deadlines, commit/wait
races, earlier replacement, prompt stop, bounded retry, token-disabled expiry,
transient storage errors, retained transport results, atomic token disable,
restart and second-process exclusion.

On 2026-11-28, all 40 tests passed with the in-memory HTTP adapter. Normal
localhost tests could not bind in the execution sandbox (`EPERM`); real socket
integration remains unverified for this change. A measured two-second empty
worker sample using SQLite trace callbacks compared the base implementation
with this implementation:

| Worker | Claim calls | SQL statements, including initial maintenance |
| --- | ---: | ---: |
| Base quarter-second polling | 8 | 20 |
| Condition and nearest deadline | 1 | 7 |

Both sample workers stopped cleanly. This is evidence of removed idle polling,
not a CPU, load or device-delivery benchmark. No live server, APNs request,
Docker deployment or device check was performed.
