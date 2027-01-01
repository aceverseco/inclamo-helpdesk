// Whether an account is one without a store (capability account-without-store):
// made for a website, with no store. What is about a store is not shown to it.
// The helpdesk decides that (Inclamo::WithoutStore); here it is asked once for
// an account. Until it has answered, and when it did not, the answer is no and
// everything is shown as before; it is asked again when something that wants
// to know opens next. A store that comes to the account while the page is open
// ends it there too: the answers about the orders of its conversations tell.
import { computed, reactive, watch } from 'vue';
import { useRoute } from 'vue-router';
import InclamoAPI from './api';

// By account: true or false, or null while the helpdesk is being asked.
const answers = reactive({});

const ask = async account => {
  if (!account || account in answers) return;
  answers[account] = null;
  try {
    const { data } = await InclamoAPI.getStatus(account);
    // Setup may have told more recently.
    if (answers[account] === null) answers[account] = data.without_store === true;
  } catch {
    if (answers[account] === null) delete answers[account];
  }
};

// Setup's answer says the same of the moment it was given, so that the rest of
// the dashboard follows when a website account gets a store.
export const noteWithoutStore = (account, answer) => {
  if (account && typeof answer === 'boolean') answers[account] = answer;
};

// An answer about the orders of a conversation (Inclamo::Shopify::Panel), read at
// `accountUrl`, tells of the store as it is now: its connection, working or
// broken, or that the account is tied to one. One that tells of no store says
// nothing here: an account that may still get one has the same.
export const noteStore = (accountUrl, panel) => {
  const { connected, managed_by_app: tied } = panel?.connection || {};
  if (connected || tied) noteWithoutStore(accountUrl.match(/\/accounts\/([^/]+)/)?.[1], false);
};

// `accountId` is a ref; without one it is the account of the page's address.
export function useWithoutStore(accountId) {
  const route = accountId ? null : useRoute();
  const account = computed(() => (accountId ? accountId.value : route?.params?.accountId));
  watch(account, value => ask(value), { immediate: true });
  return computed(() => answers[account.value] === true);
}
