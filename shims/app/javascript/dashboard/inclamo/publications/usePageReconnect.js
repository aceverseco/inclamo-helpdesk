// Connects a Facebook Page again when Meta no longer gives the helpdesk its
// posts or those of its Instagram account: Facebook's login, asking for what a
// new connection asks for, then Chatwoot's own renewal of the inbox's access.
// The inbox is not marked as broken: its messages may be arriving all the same.
import { onBeforeUnmount, ref, watch } from 'vue';
import { useAlert } from 'dashboard/composables';
import { useStore } from 'dashboard/composables/store';
import { buildFacebookLoginScopes } from 'dashboard/helper/facebookScopes';
import { setupFacebookSdk } from 'dashboard/routes/dashboard/settings/inbox/channels/whatsapp/utils';
import { t } from '../i18n';

// What helps against a refusal: a new consent, or being asked again for a
// permission declined before, which Facebook does not do by itself.
const LOGINS = { reconnect: 'reauthorize', permission: 'rerequest' };
// Seconds a window may take to open and to take the focus.
const WINDOW_OPENS_IN = 4;
export const needsReconnecting = ({ status }) => Boolean(LOGINS[status]);

// needed: a ref, whether a source on screen waits for this person's login;
// connected: called with the inbox once Facebook has given a new access; reads
// its Page again and answers whether that is still refused.
export function usePageReconnect({ needed, connected }) {
  const store = useStore();
  const { fbAppId, fbApiVersion } = window.chatwootConfig || {};
  // The inbox being connected: a Page and its Instagram account share it.
  const connecting = ref(null);
  let asked = false;
  let loaded = false;
  let left = false;
  let logins = 0;
  let watching = null;

  // Before the click: a browser opens a window only at once after one.
  watch(
    needed,
    async value => {
      if (!value || !fbAppId || asked) return;
      asked = true;
      try {
        await setupFacebookSdk(fbAppId, fbApiVersion);
        loaded = true;
      } catch (error) {
        // Said on the click, to whoever wants to log in.
      }
    },
    { immediate: true }
  );
  onBeforeUnmount(() => {
    left = true;
    clearInterval(watching);
  });

  // The person's token, or null. When the window was closed Facebook may give
  // the token of an earlier login: only reading the Page shows what it is worth.
  const login = authType =>
    new Promise(resolve => {
      window.FB.login(({ status, authResponse }) => resolve((status === 'connected' && authResponse?.accessToken) || null), { scope: buildFacebookLoginScopes(), auth_type: authType });
    });

  // Facebook's SDK never answers when the browser stopped its window: the page
  // then keeps the focus that an open window would have taken. An answer that
  // comes after all still counts, unless another login was begun.
  const watchForBlocked = () => {
    clearInterval(watching);
    let seconds = 0;
    watching = setInterval(() => {
      seconds += 1;
      if (seconds < WINDOW_OPENS_IN || !document.hasFocus()) return;
      clearInterval(watching);
      connecting.value = null;
      useAlert(t('PUBLICATIONS.RECONNECT.BLOCKED'));
    }, 1000);
  };

  const reconnect = async ({ inbox_id: inboxId, status }) => {
    if (connecting.value) return;
    if (!loaded) {
      useAlert(t('PUBLICATIONS.RECONNECT.NOT_LOADED'));
      return;
    }
    logins += 1;
    const mine = logins;
    connecting.value = inboxId;
    watchForBlocked();
    try {
      const omniauthToken = await login(LOGINS[status]);
      if (mine !== logins) return;
      clearInterval(watching);
      if (!omniauthToken) {
        useAlert(t('PUBLICATIONS.RECONNECT.NOT_FINISHED'));
        return;
      }
      connecting.value = inboxId;
      await store.dispatch('inboxes/reauthorizeFacebookPage', { omniauthToken, inboxId });
      const refused = !left && (await connected(inboxId));
      useAlert(t(refused ? 'PUBLICATIONS.RECONNECT.STILL_REFUSED' : 'PUBLICATIONS.RECONNECT.DONE'));
    } catch (error) {
      if (mine === logins) useAlert(t('PUBLICATIONS.RECONNECT.FAILED'));
    } finally {
      if (mine === logins) connecting.value = null;
    }
  };

  return { canConnect: Boolean(fbAppId), connecting, reconnect };
}
