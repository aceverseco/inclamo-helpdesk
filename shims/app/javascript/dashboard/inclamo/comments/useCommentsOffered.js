// Whether comments are offered to the account. A yes gives the menu the line
// of the comments, for every member, and that of their settings, which only an
// administrator may open: the menu leaves out what a member may not. The
// operator opens comments to some accounts only, so the helpdesk is asked, once
// for an account, and only where a yes would show a line.
import { computed, reactive, watch } from 'vue';
import { INBOX_TYPES } from 'dashboard/helper/inbox';
import { commentsApi } from './comments';

export function useCommentsOffered({ accountId, inboxes }) {
  // By account; an account is in it from the moment it is asked about.
  const offered = reactive({});
  const possible = computed(() => window.globalConfig?.INCLAMO_META_COMMENTS === true && inboxes.value.some(inbox => inbox.channel_type === INBOX_TYPES.FB));

  watch(
    // A new inbox joins the same list, so its length is looked at too.
    [accountId, possible, inboxes, () => inboxes.value.length],
    async ([account]) => {
      if (!account || !possible.value || account in offered) return;
      offered[account] = false;
      try {
        const { data } = await commentsApi.offered(account);
        offered[account] = data.meta_comments === true;
      } catch (error) {
        // Not known: asked again when the account or its inboxes change.
        delete offered[account];
      }
    },
    { immediate: true }
  );

  return computed(() => possible.value && offered[accountId.value] === true);
}
