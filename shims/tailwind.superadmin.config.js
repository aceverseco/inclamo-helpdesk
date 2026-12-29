// Stands in for Chatwoot's tailwind.superadmin.config.js (kept as
// tailwind.superadmin.config.chatwoot.js): the administration stylesheet is
// also built from the overlay's templates that stand in for Chatwoot's, and
// from the sign-up page, which is drawn with its parts.
const chatwoot = require('./tailwind.superadmin.config.chatwoot');

module.exports = {
  ...chatwoot,
  content: [
    ...chatwoot.content,
    './custom/app/views/layouts/super_admin/**/*.erb',
    './custom/app/views/super_admin/**/*.erb',
    './custom/app/views/installation/**/*.erb',
    './custom/app/views/inclamo/website_sign_up/**/*.erb',
  ],
};
