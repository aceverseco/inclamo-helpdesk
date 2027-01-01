<script>
// Stands in for Chatwoot's Index.vue (kept beside this file as
// Index.chatwoot.vue), the profile page, and is that page with another answer to
// a person who asks for a new e-mail address. On a hosted installation the old one
// stays until the link of the letter to the new one is opened where they are
// signed in (Inclamo::ChangedAddress), so the page does not sign them out: it
// says so, and shows the address they still have.
import { useAlert } from 'dashboard/composables';
import { parseAPIErrorResponse } from 'dashboard/store/utils/api';
import { t } from 'dashboard/inclamo/i18n';
import ProfilePage from './Index.chatwoot.vue';

// The words are more than a toast's usual time is enough for.
const READING_TIME = 15_000;

export default {
  name: 'InclamoProfilePage',
  extends: ProfilePage,
  // Vue's `extends` leaves this one out.
  setup: ProfilePage.setup,
  methods: {
    // Chatwoot's page signs out whoever has a new address once this answers true.
    async dispatchUpdate(payload, said, failed) {
      const { email } = payload;
      const asks = window.globalConfig?.INCLAMO_HOSTED === true && email && email !== this.currentUser.email;
      if (!asks) return ProfilePage.methods.dispatchUpdate.call(this, payload, said, failed);

      try {
        await this.$store.dispatch('updateProfile', payload);
        this.email = this.currentUser.email;
        useAlert(t('CHANGED_ADDRESS.LETTER_SENT', { email }), { duration: READING_TIME });
      } catch (error) {
        useAlert(parseAPIErrorResponse(error) || failed);
      }
      return false;
    },
  },
};
</script>
