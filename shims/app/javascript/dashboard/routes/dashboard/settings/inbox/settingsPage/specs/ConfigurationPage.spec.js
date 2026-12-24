// Stands in for Chatwoot's spec of the same name (kept beside this file) and
// runs it as it is, against Chatwoot's own page, which our stand-in renders for
// every inbox but a WhatsApp number of the shop's own Meta app. What ours does
// is checked in inclamo/specs/WhatsappConfiguration.spec.js.
vi.mock('../ConfigurationPage.vue', () => import('../ConfigurationPage.chatwoot.vue'));

import './ConfigurationPage.spec.chatwoot.js';
