// Whether the member has a shop whose public questions and reviews are read
// here. A yes gives the menu the line of their page. The operator switches them on
// for some platforms only, and a member sees the shops of their inboxes, so the
// helpdesk is asked, and only where a yes could be. A new inbox may be a new
// shop's, so after a no it is asked again.
import { computed, reactive, watch } from 'vue';
import { INBOX_TYPES } from 'dashboard/helper/inbox';
import { commentsApi } from '../comments/comments';

export function usePublicTextsOffered({ accountId, inboxes }) {
  // By account; an account is in it from the moment it is asked about.
  const offered = reactive({});
  // A shop's conversations come through an API inbox.
  const shops = computed(() => inboxes.value.filter(inbox => inbox.channel_type === INBOX_TYPES.API).length);
  const possible = computed(() => window.globalConfig?.INCLAMO_MARKETPLACE_PUBLIC === true && shops.value > 0);

  watch(
    [accountId, possible, shops],
    async ([account]) => {
      if (!account || !possible.value || offered[account] === true) return;
      offered[account] ??= false;
      try {
        const { data } = await commentsApi.offered(account);
        // An earlier no may arrive after the yes.
        offered[account] ||= data.marketplace_public_texts === true;
      } catch (error) {
        // Not known: asked again when the account or its inboxes change.
      }
    },
    { immediate: true }
  );

  return computed(() => possible.value && offered[accountId.value] === true);
}
