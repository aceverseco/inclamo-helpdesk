// Stands in for Chatwoot's spec of the same name (kept beside this file) and
// runs it as it is, against Chatwoot's own page, which our stand-in renders for
// every inbox but a WhatsApp number that is already set up at Meta. What ours
// does is checked in inclamo/specs/WhatsappSetupPages.spec.js.
vi.mock('../FinishSetup.vue', () => import('../FinishSetup.chatwoot.vue'));

import './FinishSetup.spec.chatwoot.js';
