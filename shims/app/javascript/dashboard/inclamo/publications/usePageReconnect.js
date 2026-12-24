// Connects a Facebook Page again when Meta no longer gives the helpdesk its
// posts or those of its Instagram account: Facebook's login, asking for what a
// new connection asks for, then Chatwoot's own renewal of the inbox's access.
// The inbox is not marked as broken: its messages may be arriving all the same.
// The comments page logs in the same way, for more permissions and with a
// renewal of its own.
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
// Another page gives instead of `connected` what differs there: `scopes`, the
// permissions to ask for; `renew(token, source)`, which gives the Page its new
// access and answers what is to be said, if anything; `explain(error)`, the
// words for its failure; `say(text, source)`, where the words go.
export function usePageReconnect({ needed, connected, scopes = buildFacebookLoginScopes(), renew, explain = () => t('PUBLICATIONS.RECONNECT.FAILED'), say = text => useAlert(text) }) {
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
      window.FB.login(({ status, authResponse }) => resolve((status === 'connected' && authResponse?.accessToken) || null), { scope: scopes, auth_type: authType });
    });

  const renewInbox = async (omniauthToken, { inbox_id: inboxId }) => {
    await store.dispatch('inboxes/reauthorizeFacebookPage', { omniauthToken, inboxId });
    const refused = !left && (await connected(inboxId));
    return t(refused ? 'PUBLICATIONS.RECONNECT.STILL_REFUSED' : 'PUBLICATIONS.RECONNECT.DONE');
  };

  // Facebook's SDK never answers when the browser stopped its window: the page
  // then keeps the focus that an open window would have taken. An answer that
  // comes after all still counts, unless another login was begun.
  const watchForBlocked = source => {
    clearInterval(watching);
    let seconds = 0;
    watching = setInterval(() => {
      seconds += 1;
      if (seconds < WINDOW_OPENS_IN || !document.hasFocus()) return;
      clearInterval(watching);
      connecting.value = null;
      say(t('PUBLICATIONS.RECONNECT.BLOCKED'), source);
    }, 1000);
  };

  const reconnect = async source => {
    if (connecting.value) return;
    if (!loaded) {
      say(t('PUBLICATIONS.RECONNECT.NOT_LOADED'), source);
      return;
    }
    logins += 1;
    const mine = logins;
    connecting.value = source.inbox_id;
    watchForBlocked(source);
    try {
      const token = await login(LOGINS[source.status]);
      if (mine !== logins) return;
      clearInterval(watching);
      if (!token) {
        say(t('PUBLICATIONS.RECONNECT.NOT_FINISHED'), source);
        return;
      }
      connecting.value = source.inbox_id;
      const words = await (renew || renewInbox)(token, source);
      if (words) say(words, source);
    } catch (error) {
      if (mine === logins) say(explain(error), source);
    } finally {
      if (mine === logins) connecting.value = null;
    }
  };

  return { canConnect: Boolean(fbAppId), connecting, reconnect };
}
