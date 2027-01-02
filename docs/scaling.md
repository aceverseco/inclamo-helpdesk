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
| Prom.ua with Bigl (`prom`) | Prom.ua every 30 seconds, Bigl every minute | 3.3 a minute | 600 calls a minute, 480 of them for reading | 145 |
| OLX (`olx`), up to 50 chats | every minute | 1.27 a minute | 540 calls a minute, 432 of them for reading | 340 |
| OLX (`olx`), more than 50 chats | every minute | 2.07 a minute | the same calls | 208 |
| Rozetka (`rozetka`) | every 60 seconds | 2 a minute | 300 calls a minute, 240 of them for reading | 120 |
| Rozetka with public questions and reviews | the same, and those every 15 minutes | 2.13 to 2.67 a minute | the same calls, 120 of them at most for these | 105 to 80 |
| Epicentr (`epicentr`) | every 5 minutes | 0.4 a minute | 60 calls a minute, 48 of them for reading | 120 |
| monomarket (`monomarket`), up to 100 open requests | every 2 minutes | 0.6 a minute | no limit for an address | as the workers allow |

- **The limits are ours.** Neither Prom nor Rozetka nor Epicentr publishes one. OLX shuts an address
  out after 4,500 requests in five minutes; ours is three fifths of that. Four fifths of
  ours are for reading; the rest is kept for replies and for connecting shops. On Prom
  and Rozetka one more call each cost the first message of a dialog the helpdesk has not
  read yet, a message tried again, a page after a full one of 100 messages (on Rozetka
  of 20 chats), and a file. On Epicentr an order whose number of comments changed costs one
  call, and from 25 comments on two, and the first reading looks so into each order that has
  any; a shop whose orders of 60 days fit in one page may cost
  half of the table. On OLX a changed chat costs one call, a new one four, and a
  file one; when an account is connected, each unread chat costs one, as fast as OLX
  answers. The table counts the lists and, for OLX, the renewal of the access, every
  fifteen minutes. So plan for fewer shops than fit where buyers write a lot.
- **monomarket limits each shop, not the address**: in a minute 60 lists, 60 single
  requests, 120 pages of messages and 30 replies. The helpdesk keeps to four fifths of
  each, and leaves a part of them to replies, so one busy shop does not hold up another.
  A new or changed request costs two calls, each further 100 open requests one more a
  reading, and so do 100 messages.
- **Public questions and reviews** of Rozetka (`INCLAMO_MARKETPLACE_PUBLIC`) are two
  lists more. Of each the first page of 20 is read every 15 minutes, with up to four of
  the further ones in turn: a shop with few of them costs the first number of the table,
  one with more than a hundred of a kind the second. Of one shop they are read after the
  chats, in the time that is left. Of all shops together their pages stop as soon as 120
  calls were made in the minute, whatever for, so the other 120 for reading stay with the
  chats. A list that is stopped goes on in the next minute, and the chats keep their
  turns. After the setting is switched on the shops begin at different times within 15
  minutes. The numbers of shops are those at which each list of chats was still read
  within two minutes in a simulation; the calls alone would allow 112 and 90. With 90
  shops of more than a hundred of a kind every third one waited longer now and then, up
  to four minutes, and public lists were read up to half an hour apart. An answer costs
  two or three calls, and up to eight within three days while Rozetka's check has not
  decided.
- **Of OLX the server's address is shared** by all its accounts, and with every other
  program behind it. The helpdesk counts only its own calls, so give such a program
  another address ([marketplaces.md](marketplaces.md), section 11).
- **Bigl costs the third call.** A shop Prom gives no dialogs of Bigl for is asked for
  them every 15 minutes only, so of such shops 200 fit.
- **Corrected messages cost the rest.** With every tenth list of a site begins a look a
  day back: one call more, and with each of the next lists another one where the shop
  has more than 100 messages in a day. New messages do not wait for it.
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
  say whether it took it. On OLX the files go in one call with the text, and each look
  into a chat costs two. On Rozetka a reply costs one more also to see whether its check
  let it through, and up to nine within a day while the check has not decided. A file
  holds its worker thread until it is sent, sixty seconds at most. A reply is not put
  off: when the minute is used up, or the platform asks to slow down, it fails with that
  reason and a person sends it again. So keep well under the table where a team answers
  a lot. Only on monomarket, where the helpdesk counts the calls of each shop, does a reply
  come again by itself when they are used up, ten times at most, twenty seconds to a minute
  apart.
- **Another address.** The calls are counted in Redis by the platform and the name
  of the address, `INCLAMO_MARKETPLACE_EGRESS`, for the whole installation. Workers
  behind an outgoing address of their own get a name of their own there and with it
  a count of their own; without a name all share `default`. Two names behind one
  address would ask twice as much of the platform as the limit allows.
- **After failures** a shop is asked less and less often, every 15 minutes at the
  longest. A time the platform names is kept to; where it shuts the address out
  without naming one, nothing is asked of it from there for 30 minutes. The page then
  says until when, for every shop on that platform, also for those another address
  still reads.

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
