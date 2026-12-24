// Stands in for Chatwoot's spec of the same name (kept beside this file) and
// runs it as it is, against Chatwoot's own component, which our stand-in
// renders below its notice. What ours does is checked in
// inclamo/specs/WhatsappHealth.spec.js.
vi.mock('../AccountHealth.vue', () => import('../AccountHealth.chatwoot.vue'));

import './AccountHealth.spec.chatwoot.js';
