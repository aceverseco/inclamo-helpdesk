// A new account's first steps have no navigation, which is what asks for the
// account's comments (state.js) everywhere else. One of them connects a
// Facebook Page, and Meta's window is to ask there for the same permissions.
import { watch } from 'vue';
import { useRoute } from 'vue-router';
import { loadComments } from './state';

const STEPS = ['onboarding_account_details', 'onboarding_inbox_setup'];

export function useOnboardingComments() {
  const route = useRoute();
  watch(
    () => (STEPS.includes(route.name) ? route.params.accountId : null),
    accountId => accountId && loadComments(accountId),
    { immediate: true }
  );
}
