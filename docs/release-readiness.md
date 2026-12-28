# Release capabilities and limitations

This source provides a Chatwoot Community Edition overlay with Shopify order
workflows, operation-specific staff permissions, AI action proposals and policy,
setup settings, order templates/macros/rules and SLA timers. Build and test the
source revision you intend to deploy; a development build does not establish
that a hosted service or its external dependencies are operational.

## Integrations

- The AI connector exposes the versioned [wire contract](ai-connector.md).
  The included deterministic simulator tests that contract; it is not a
  production model or proof of model quality.
- Validate receipt, reply threading and sender identity with the mailbox
  provider configured for your installation. Validate transaction-email
  delivery separately from inbox configuration.
- [Posts & Reels](posts-and-reels.md) reads the published posts of connected
  Facebook Pages and their linked Instagram accounts. The tests run it against
  the included stand-in for Meta; validate it with your own Page and Meta app.
- [Comments](meta-comments.md) on Facebook and Instagram are taken in and answered
  in the accounts the operator names, and are tested against the same stand-in.
  The guide says which calls were checked with Meta itself and which were not:
  the delivery of comments by Meta's webhooks was not.
- An AI service that knows the [calls about comments](ai-connector.md) can draft
  public replies and, within the limits the operator sets, send some by itself,
  only in the accounts the operator names for that; in the others people answer.
  This was run only with the included stand-ins, which write no text: how good a
  model's answers are, how much Meta takes from one Page, and how the checks of
  its texts do with real comments have not been established. Begin with drafts.
- [WhatsApp](whatsapp.md) numbers use the store's own business account and Meta app.
  The tests run them against the same stand-in; validate the setup, an incoming
  message and a template with your own number.
- A Phone inbox does not enable telephony. Finished-call ingestion, automated
  hosted provisioning, Shopify OAuth and Shopify sign-in are not provided by
  this source revision.
- Automatic tenant-count-based scaling and capacity at thousands of merchants
  have not been established. See [scaling guidance](scaling.md).

## Validation

[CI](../.github/workflows/ci.yml) checks the overlay and its upstream integration
points. [Behavior contracts](behavior/README.md) are matched to end-to-end tests.
Run service-specific integration tests before enabling an external AI service;
the procedure and recovery cases are in [service integration](service-integration.md).
Test backups, restores and rollback with your own storage and encryption setup.
