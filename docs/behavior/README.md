# Behavior contracts

These contracts describe expected behavior for this source revision. They are
part of the public test interface and contain no development task state.
Update the corresponding contract and end-to-end tests together when behavior
changes. A contract describes an expectation; it is not a release certification.

Run `node scripts/check-e2e-coverage.mjs` from the repository root to check that
each scenario has a matching test and each mapped test names a scenario.
The checker fails if contracts are missing or empty. Explicit exceptions name
the alternative coverage in the checker. No private workspace is required.

- [acceptance-ux-corrections](acceptance-ux-corrections/spec.md)
- [agent-inbox-selection](agent-inbox-selection/spec.md)
- [agent-personas](agent-personas/spec.md)
- [ai-agent-connection](ai-agent-connection/spec.md)
- [ai-order-authority](ai-order-authority/spec.md)
- [ai-reply-ownership](ai-reply-ownership/spec.md)
- [app-admin-entry](app-admin-entry/spec.md)
- [app-agent-auto-connection](app-agent-auto-connection/spec.md)
- [app-provisioned-account](app-provisioned-account/spec.md)
- [app-store-access](app-store-access/spec.md)
- [app-store-erasure](app-store-erasure/spec.md)
- [app-storefront-chat](app-storefront-chat/spec.md)
- [call-conversations](call-conversations/spec.md)
- [conversation-order-panel](conversation-order-panel/spec.md)
- [default-website-widget](default-website-widget/spec.md)
- [helpdesk-onboarding](helpdesk-onboarding/spec.md)
- [helpdesk-visual-theme](helpdesk-visual-theme/spec.md)
- [in-product-support](in-product-support/spec.md)
- [inclamo-product-design](inclamo-product-design/spec.md)
- [instance-installation](instance-installation/spec.md)
- [interface-language](interface-language/spec.md)
- [macro-order-actions](macro-order-actions/spec.md)
- [meta-comment-access](meta-comment-access/spec.md)
- [meta-comment-actions](meta-comment-actions/spec.md)
- [meta-comment-agent](meta-comment-agent/spec.md)
- [meta-comment-dispatch](meta-comment-dispatch/spec.md)
- [meta-comment-drafts](meta-comment-drafts/spec.md)
- [meta-comment-handoff](meta-comment-handoff/spec.md)
- [meta-comment-intake](meta-comment-intake/spec.md)
- [meta-comment-workspace](meta-comment-workspace/spec.md)
- [meta-human-agent](meta-human-agent/spec.md)
- [meta-page-connection](meta-page-connection/spec.md)
- [meta-post-bindings](meta-post-bindings/spec.md)
- [order-creation](order-creation/spec.md)
- [order-item-editing](order-item-editing/spec.md)
- [order-tags-and-notes](order-tags-and-notes/spec.md)
- [ready-replies](ready-replies/spec.md)
- [reply-inserts](reply-inserts/spec.md)
- [reply-order-variables](reply-order-variables/spec.md)
- [shopify-connection](shopify-connection/spec.md)
- [sla-timers](sla-timers/spec.md)
- [staff-action-permissions](staff-action-permissions/spec.md)
- [store-data-rules](store-data-rules/spec.md)
- [team-queues](team-queues/spec.md)
- [tiktok-shop-channel](tiktok-shop-channel/spec.md)
- [website-account](website-account/spec.md)
- [website-widget-experience](website-widget-experience/spec.md)
- [website-widget-settings](website-widget-settings/spec.md)
- [whatsapp-cloud-support](whatsapp-cloud-support/spec.md)
- [widget-voice-availability](widget-voice-availability/spec.md)
- [workspace-brand-logo](workspace-brand-logo/spec.md)
- [workspace-widgets](workspace-widgets/spec.md)
