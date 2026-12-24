// Chatwoot's own sign-in of a connected Facebook Page again, behind a button of
// ours: its banner says that messages stopped, which is not so when only the
// permission for comments is missing. `done` comes once the attempt is over.
import { h } from 'vue';
import Reauthorize from 'dashboard/routes/dashboard/settings/inbox/facebook/Reauthorize.vue';
import { t } from '../i18n';

export default {
  name: 'PageSignIn',
  extends: Reauthorize,
  emits: ['done'],
  methods: {
    async reauthorizeFBPage(token) {
      await Reauthorize.methods.reauthorizeFBPage.call(this, token);
      this.$emit('done');
    },
  },
  render() {
    return h('button', { type: 'button', class: 'text-n-blue-text', 'data-testid': 'inclamo-comment-account-sign-in', onClick: this.startLogin }, t('SOCIAL_COMMENTS.ACCOUNTS.SIGN_IN_AGAIN'));
  },
};
