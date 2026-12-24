# meta-human-agent

Behavior contract for this source revision.

A person of the team can still answer a customer of Messenger or Instagram after the ordinary 24 hours, until the seventh day, once Meta has approved it. Nothing automatic can. The operator's part is in [install.md](../../install.md#late-replies-in-messenger-and-instagram).

It covers Messenger, and Instagram connected through a Facebook Page. Other channels, among them WhatsApp and Instagram connected with its own login, keep their own rules. Approval is the operator's list of accounts; the installation cannot ask Meta whether it still stands.

### Requirement: A limited support extension requires approval and a human

The server SHALL decide by its own clock and by the customer's last message in the same inbox, whichever conversation it is in. Up to and including 24 hours everything SHALL be sent as before. After that and before seven days have passed, a public reply that a signed-in member typed in the dashboard SHALL be sent, marked for Meta as a person's reply, when the account is approved. Everything else SHALL be refused with a reason: no approval, seven days passed, or a customer who has never written. The decision SHALL be made when the message is created, where a refused request stores nothing, and again when it is about to be sent, where a refused message fails with the reason and Meta is not called.

The composer SHALL stay open for a late reply and say until when it is possible and that automatic messages are not sent; when it is closed it SHALL say why. It SHALL change by itself when the time runs out, without turning a typed reply into a note, and leave a note that is being written, with its files, as it is. It SHALL be ordinary again when the customer writes: at once in this conversation, within a minute when they write in another one of the same inbox. A note typed while the composer was closed SHALL stay a note. Within the 24 hours it says nothing.

#### Scenario: Same issue on day two

- **WHEN** an employee continues a buyer-initiated support issue after two days
- **THEN** the manual route is available with verified approval and unavailable without it

#### Scenario: Permission changes before submission

- **WHEN** approval is lost or seven days elapse after opening the composer
- **THEN** the send is refused and the operator sees the reason

### Requirement: Automation cannot use the exception

The exception SHALL NOT authorize AI, scheduled or marketing sends, extend WhatsApp, reopen a comment private reply entitlement or affect public comment eligibility. Whether a member typed a message SHALL be the server's own record of the dashboard's request, never what a client says. Messages of an AI agent, a macro, an automation rule or a campaign, satisfaction surveys, messages of an automatic closing and requests with an access token, also a member's own, SHALL have the 24 hours only. A macro's, a rule's or an AI agent's message that comes later SHALL be stored and fail with the reason, because nobody else would learn of it. A retry SHALL keep the record of the message it repeats, whoever retries it, and be decided again. A draft an AI suggested is the member's reply once the member sends it from the composer.

#### Scenario: Automated retry on day two

- **WHEN** an automated response is retried with an employee session or a supplied human tag
- **THEN** the service denies the extension regardless of the client flag
