# Scaling an installation

No tenant capacity or automatic scaling configuration is supplied by this
repository. Size an installation from measured request rate, concurrent staff,
message and attachment volume, queue age and external-service latency.

## Shared state and workers

Run Rails web/WebSocket processes and Sidekiq workers as separately sized
services. Multiple replicas need shared PostgreSQL, Redis and durable object
storage for attachments; a replica-local upload directory is insufficient.
Keep encryption keys stable across replicas and restores. Budget database
connections across all web and worker pools, with operational headroom.

The overlay uses session advisory locks. Verify lock lifetime and connection
routing before using transaction-mode database pooling. Do not hold a database
connection while waiting for external model inference.

Sidekiq jobs can execute more than once. Use stable operation IDs, bounded
retries and reconciliation for uncertain remote outcomes. Keep interactive
queues available when exports, mail or background rules are busy.

## AI service integration

The external service must durably accept events before acknowledging them,
deduplicate within the installation/account/connection scope and bound work
per merchant. In-memory simulator queues are intended for tests. A restart
after acknowledgement must not lose a customer turn or repeat a financial
action. See the [integration contract](service-integration.md) for handover,
late-result handling and recovery requirements.

Budget native API requests per destination and egress IP, and Shopify requests
using the returned GraphQL cost and throttle information. Measure lock waits,
DB pool occupancy, oldest queue age, request errors and reply latency alongside
CPU and memory. Adding replicas alone does not remove these bottlenecks.

## Reading shops on marketplaces

Marketplaces do not call the helpdesk, so it asks them
([marketplaces.md](marketplaces.md)). A job of Sidekiq's schedule runs every 30
seconds, takes the shops that are due and queues one reading for each in
`scheduled_jobs`, the queue Chatwoot's mail polling uses, behind replies and
everything interactive. A reading that is lost is made up for by the next one, and
two workers never read one shop at the same time.

| Platform | A shop is read | Calls for that | At most, from one address | Shops that fit |
| --- | --- | --- | --- | --- |
| Prom.ua (`prom`) | every 30 seconds | 2 a minute | 600 calls a minute, 480 of them for reading | 240 |

- **The limit is ours.** Prom publishes none. Four fifths of it are for reading;
  the rest is kept for replies and for connecting shops. One more call each cost
  the first message of a dialog the helpdesk has not read yet, a message tried
  again, a page after a full one of 100 messages, and a file. So plan for fewer
  shops than fit where buyers write a lot.
- **Over the limit nothing is lost.** What does not fit is put off to the next
  minute, so with too many shops messages come later. Neither the page nor the log
  says so: count the connected shops against the table.
- **Worker threads.** One reading takes as long as the platform's answer, ten
  seconds at most for a call and about thirty for a reading. With answers of 0.8
  seconds, which is an estimate and not a measurement, 100 shops keep between two
  and three threads busy. Measure the latency of `scheduled_jobs`, and add workers
  when it grows past the interval.
- **Replies** leave from the queue `high`, one of a dialog at a time. A reply costs a
  call for each message it is split into and for each file, one more when it is the AI
  agent's, whose dialog is read again first, and up to three when the platform did not
  say whether it took it. A file holds its worker thread until it is sent, sixty
  seconds at most. A reply is not put off: when the minute is used up, or the platform
  asks to slow down, it fails with that reason and a person sends it again. So keep
  well under the table where a team answers a lot.
- **Another address.** The calls are counted in Redis by the platform and the name
  of the address, `INCLAMO_MARKETPLACE_EGRESS`, for the whole installation. Workers
  behind an outgoing address of their own get a name of their own there and with it
  a count of their own; without a name all share `default`. Two names behind one
  address would ask twice as much of the platform as the limit allows.
- **After failures** a shop is asked less and less often, every 15 minutes at the
  longest. A time the platform names is kept to; where it shuts the address out
  without naming one, nothing is asked of it from there for 30 minutes.

## Deployment validation

Measure sustained and burst load with representative synthetic data. Include
one busy tenant, slow external services, worker loss and Redis/database recovery.
Record image and configuration versions with measurements. Verify isolation,
bounded queue growth and absence of lost acknowledgements or repeated actions.

Back up database contents, encrypted credentials and attachment storage as one
recoverable installation. Test restoring into an isolated environment and
reconcile pending or uncertain operations. Release immutable images with
compatible migrations and graceful worker draining; rollback must preserve
deduplication and operation identifiers.
