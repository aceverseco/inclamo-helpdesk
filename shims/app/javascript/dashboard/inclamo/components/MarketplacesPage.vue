<script setup>
// Settings → Marketplaces: the account's shops on the marketplaces this helpdesk
// offers (capability marketplace-connection). A shop is connected with a key
// made in the marketplace's cabinet, or by signing in at the marketplace, and
// gets an inbox of its own. A sign-in leaves this page and comes back to it with
// its result in the address. A shop of a marketplace that is offered no longer
// stays here and can be managed. Who answers in the inbox is not this page's
// matter.
import { computed, nextTick, onActivated, onDeactivated, onMounted, ref } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import SettingsLayout from 'dashboard/routes/dashboard/settings/SettingsLayout.vue';
import BaseSettingsHeader from 'dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { useStore } from 'dashboard/composables/store';
import MarketplaceConnectDialog from './MarketplaceConnectDialog.vue';
import MarketplaceSignInDialog from './MarketplaceSignInDialog.vue';
import { Button } from '../ui/button';
import {
  counterpartText,
  dayText,
  endNotice,
  explain,
  explainProblem,
  keyAction,
  marketplacesApi,
  notGiven,
  platformName,
  signInResult,
  siteState,
  takeSignIn,
} from '../marketplaces';
import { has, t } from '../i18n';

const CONFIRM_TITLE_ID = 'inclamo-marketplaces-confirm-title';
const DOTS = { connected: 'bg-n-teal-9', refused: 'bg-n-ruby-9', disconnected: 'bg-n-slate-8' };
// Of a site whose dialogs come with the same key; any other state is a trouble.
const SITE_DOTS = { working: 'bg-n-teal-9', not_read: 'bg-n-slate-8', not_given: 'bg-n-slate-8' };

const store = useStore();
const route = useRoute();
const router = useRouter();
const page = ref(null);
const loading = ref(true);
const failed = ref(false);
// What the last action came to; `undone` is a sign-in that connected nothing.
const done = ref('');
const undone = ref('');
const notice = ref(null);
const root = ref(null);
const keyDialog = ref(null);
const signInDialog = ref(null);
const confirmDialog = ref(null);
const confirmFrame = ref(null);
const leaving = ref(null);
const disconnecting = ref(false);
const disconnectError = ref('');
let reads = 0;

const connections = computed(() => page.value?.connections || []);
const platforms = computed(() => page.value?.platforms || []);
const encrypted = computed(() => Boolean(page.value?.encryption_configured));
const offered = computed(() => platforms.value.filter(platform => platform.offered));
const withKey = computed(() => platforms.value.filter(platform => !platform.oauth));
const withSignIn = computed(() => offered.value.filter(platform => platform.oauth));
const platformOf = connection => platforms.value.find(({ key }) => key === connection.platform);
// Whether its marketplace is still offered or not. A key cannot be kept without
// encryption, nor asked for without the fields of a marketplace this version
// knows; a sign-in needs the marketplace's site of that country.
const canReturn = connection => {
  const platform = platformOf(connection);
  if (!encrypted.value || !platform) return false;
  return !platform.oauth || platform.countries.some(({ code }) => code === connection.country);
};
const idOf = (connection, part) => `inclamo-marketplaces-${connection.id}-${part}`;
const stopped = connection => {
  if (!canReturn(connection)) return t('MARKETPLACES.STOPPED.PLAIN');
  return t(platformOf(connection).oauth ? 'MARKETPLACES.SIGN_IN.STOPPED' : 'MARKETPLACES.STOPPED.RETURN');
};
// How to end the access on the platform's side, where disconnecting here does not.
const platformSide = computed(() => {
  const key = `MARKETPLACES.PLATFORMS.${leaving.value?.platform}.DISCONNECTING`;
  return has(key) ? t(key) : '';
});

// Of two readings under way only the later one counts.
const load = async () => {
  reads += 1;
  const read = reads;
  try {
    const { data } = await marketplacesApi.connections();
    if (read !== reads) return;
    page.value = data;
    failed.value = false;
  } catch (error) {
    if (read === reads) failed.value = true;
  } finally {
    if (read === reads) loading.value = false;
  }
};

const connected = async (connection, outcome) => {
  // Somebody else may have disconnected the shop meanwhile: then nothing was saved.
  const came = connection.status === 'disconnected' ? 'disconnected' : outcome;
  done.value = t(`MARKETPLACES.DONE.${came}`, { shop: connection.name });
  // The sidebar and the link to the inbox know only the inboxes read before.
  if (outcome === 'connected') store.dispatch('inboxes/get');
  await load();
};

const forgetNotices = () => {
  done.value = '';
  undone.value = '';
};

const askForKey = connection => {
  forgetNotices();
  keyDialog.value.open(connection);
};
const askToSignIn = (platform, connection) => {
  forgetNotices();
  signInDialog.value.open(platform, connection);
};
const renew = connection => {
  const platform = platformOf(connection);
  if (platform.oauth) askToSignIn(platform, connection);
  else askForKey(connection);
};

// The browser is back from a marketplace's sign-in. The page has been loaded
// anew, so nothing has the focus: it goes to the notice, above the buttons that
// start again. The notice comes after the list, into a place that is there
// already, or a screen reader would miss it.
const showSignInResult = async () => {
  // Gone, too, when the administrator has left for another page meanwhile.
  const code = route.query.result;
  if (!code) return;
  const signIn = takeSignIn();
  const shop = connections.value.find(({ id }) => id === signIn.connection_id);
  const result = signInResult(code, { platform: signIn.title || platforms.value.find(({ oauth }) => oauth)?.title, shop: shop?.name });
  await nextTick();
  if (result?.ok) done.value = result.text;
  else undone.value = result?.text || '';
  await nextTick();
  notice.value?.focus();
  // Shown once: a reload does not repeat it.
  router.replace({ query: {} });
};

const askToDisconnect = async connection => {
  forgetNotices();
  disconnectError.value = '';
  leaving.value = connection;
  confirmDialog.value.open();
  await nextTick();
  // Chatwoot's dialog has no name of its own for a screen reader.
  confirmFrame.value?.closest('dialog')?.setAttribute('aria-labelledby', CONFIRM_TITLE_ID);
  confirmFrame.value?.querySelector('button')?.focus();
};
const disconnect = async () => {
  if (disconnecting.value) return;
  const connection = leaving.value;
  disconnecting.value = true;
  disconnectError.value = '';
  try {
    await marketplacesApi.disconnect(connection.id);
    // Whoever has left the dialog meanwhile is busy with something else.
    const waited = leaving.value === connection;
    if (waited) confirmDialog.value?.close();
    done.value = t('MARKETPLACES.DONE.disconnected', { shop: connection.name });
    await load();
    await nextTick();
    // The button that was pressed is gone.
    if (waited) (document.getElementById(idOf(connection, 'renew')) || root.value)?.focus();
  } catch (error) {
    const reason = explain(error, platformOf(connection));
    if (leaving.value === connection) disconnectError.value = reason;
    else useAlert(reason);
    load();
  } finally {
    disconnecting.value = false;
  }
};

onMounted(async () => {
  await load();
  showSignInResult();
});
// The settings frame keeps the page while another one is open: an inbox deleted
// there takes its shop along.
onActivated(() => loading.value || load());
onDeactivated(() => {
  forgetNotices();
  confirmDialog.value?.close();
});
</script>

<template>
  <SettingsLayout :is-loading="loading" :loading-message="t('MARKETPLACES.LOADING')">
    <template #header>
      <BaseSettingsHeader :title="t('MARKETPLACES.TITLE')" :description="t('MARKETPLACES.INTRO')" />
    </template>
    <template #body>
      <div ref="root" tabindex="-1" class="flex flex-col text-sm text-n-slate-12 outline-none">
        <div v-if="failed" role="alert" class="mb-4 flex flex-wrap items-center gap-3 rounded-lg bg-n-ruby-3 px-3 py-2.5 text-n-ruby-11" data-testid="inclamo-marketplaces-failed">
          {{ t('MARKETPLACES.LOAD_FAILED') }}
          <Button type="button" variant="outline" size="sm" class="text-n-slate-12" data-testid="inclamo-marketplaces-reload" @click="load">{{ t('MARKETPLACES.RELOAD') }}</Button>
        </div>
        <!-- Always there, so that a screen reader hears what appears in it. -->
        <div role="status" :class="{ 'mb-4': done }">
          <p v-if="done" ref="notice" tabindex="-1" class="mb-0 break-words rounded-lg bg-n-teal-3 px-3 py-2.5 leading-5 text-n-teal-11 outline-none" data-testid="inclamo-marketplaces-done">{{ done }}</p>
        </div>
        <div role="alert" :class="{ 'mb-4': undone }">
          <p v-if="undone" ref="notice" tabindex="-1" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11 outline-none" data-testid="inclamo-marketplaces-undone">{{ undone }}</p>
        </div>

        <div v-if="page" class="flex flex-col gap-4" data-testid="inclamo-marketplaces-page">
          <p v-if="!encrypted" class="mb-0 rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-no-encryption">{{ t('MARKETPLACES.ERRORS.encryption_missing') }}</p>
          <p v-else-if="!offered.length" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-not-offered">{{ t('MARKETPLACES.NOT_OFFERED') }}</p>
          <div v-else class="flex flex-wrap gap-2">
            <Button v-if="withKey.some(platform => platform.offered)" type="button" data-testid="inclamo-marketplaces-connect" @click="askForKey()">{{ t('MARKETPLACES.CONNECT') }}</Button>
            <Button v-for="platform in withSignIn" :key="platform.key" type="button" :data-testid="`inclamo-marketplaces-connect-${platform.key}`" @click="askToSignIn(platform)">
              {{ t(`MARKETPLACES.PLATFORMS.${platform.key}.CONNECT`) }}
            </Button>
          </div>

          <p v-if="!connections.length" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-none">{{ t('MARKETPLACES.NONE') }}</p>
          <ul v-else class="reset-base m-0 list-none divide-y divide-n-weak rounded-lg p-0 outline outline-1 outline-n-weak">
            <li
              v-for="connection in connections"
              :key="connection.id"
              class="flex flex-col gap-3 px-4 py-3.5 md:flex-row md:items-start md:justify-between md:gap-6"
              :aria-labelledby="idOf(connection, 'name')"
              data-testid="inclamo-marketplaces-connection"
              :data-connection-id="connection.id"
              :data-status="connection.status"
            >
              <div class="flex min-w-0 flex-col gap-1.5">
                <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
                  <h2 :id="idOf(connection, 'name')" class="m-0 min-w-0 break-words text-sm font-semibold" data-testid="inclamo-marketplaces-name">{{ connection.name }}</h2>
                  <span class="text-n-slate-11" data-testid="inclamo-marketplaces-platform-title">{{ platformName({ key: connection.platform, title: connection.title }) }}</span>
                  <span class="inline-flex items-center gap-1.5 text-n-slate-11" data-testid="inclamo-marketplaces-status">
                    <span class="size-2 shrink-0 rounded-full" :class="DOTS[connection.status]" aria-hidden="true" />
                    {{ t(`MARKETPLACES.STATUS.${connection.status}`) }}
                  </span>
                </div>
                <p v-if="connection.status === 'refused'" class="mb-0 max-w-2xl break-words leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-problem">{{ explainProblem(connection, platformOf(connection)) }}</p>
                <p v-else-if="connection.status === 'disconnected'" class="mb-0 max-w-2xl leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-stopped">{{ stopped(connection) }}</p>
                <template v-else>
                  <ul v-if="connection.sites?.length" class="reset-base m-0 flex list-none flex-wrap gap-x-4 gap-y-1 p-0 text-n-slate-11" data-testid="inclamo-marketplaces-sites">
                    <li v-for="site in connection.sites" :key="site.key" class="inline-flex items-center gap-1.5" data-testid="inclamo-marketplaces-site" :data-site="site.key" :data-state="site.state">
                      <span class="size-2 shrink-0 rounded-full" :class="SITE_DOTS[site.state] || 'bg-n-amber-9'" aria-hidden="true" />
                      {{ site.title }}: {{ siteState(site) }}
                    </li>
                  </ul>
                  <div v-if="connection.problem" class="max-w-2xl break-words rounded-lg bg-n-amber-3 px-3 py-2 leading-5">
                    <p class="mb-0" data-testid="inclamo-marketplaces-problem">{{ explainProblem(connection, platformOf(connection)) }}</p>
                    <RouterLink
                      v-if="connection.problem_dialog"
                      :to="{ name: 'inbox_conversation', params: { conversation_id: connection.problem_dialog } }"
                      class="text-n-blue-11 underline"
                      data-testid="inclamo-marketplaces-problem-conversation"
                    >
                      {{ t('MARKETPLACES.TROUBLE_CONVERSATION', { id: connection.problem_dialog }) }}
                    </RouterLink>
                  </div>
                  <p v-if="notGiven(connection)" class="mb-0 max-w-2xl break-words leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-not-given">{{ notGiven(connection) }}</p>
                  <p v-if="endNotice(connection.credential_expires_on)" class="mb-0 max-w-2xl rounded-lg bg-n-amber-3 px-3 py-2 leading-5" data-testid="inclamo-marketplaces-ends">{{ endNotice(connection.credential_expires_on) }}</p>
                  <p v-if="connection.credential_expires_on" class="mb-0 leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-valid-until">
                    {{ t('MARKETPLACES.VALID_UNTIL', { date: dayText(connection.credential_expires_on) }) }}
                  </p>
                </template>
                <p v-if="connection.counterpart" class="mb-0 leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-counterpart">{{ counterpartText(connection.platform, connection.counterpart) }}</p>
                <RouterLink
                  v-if="connection.inbox_id"
                  :to="{ name: 'inbox_dashboard', params: { inbox_id: connection.inbox_id } }"
                  class="self-start break-words text-n-blue-11 underline"
                  data-testid="inclamo-marketplaces-inbox"
                >
                  {{ t('MARKETPLACES.INBOX', { name: connection.inbox_name }) }}
                </RouterLink>
              </div>
              <div class="flex shrink-0 flex-wrap gap-2">
                <Button
                  v-if="canReturn(connection)"
                  :id="idOf(connection, 'renew')"
                  type="button"
                  size="sm"
                  :variant="connection.status === 'refused' ? 'default' : 'outline'"
                  class="border-solid"
                  :aria-labelledby="`${idOf(connection, 'renew')} ${idOf(connection, 'name')}`"
                  :data-testid="`inclamo-marketplaces-${platformOf(connection).oauth ? 'sign-in-again' : 'key'}`"
                  @click="renew(connection)"
                >
                  {{ keyAction(connection, platformOf(connection)) }}
                </Button>
                <Button
                  v-if="connection.status !== 'disconnected'"
                  :id="idOf(connection, 'disconnect')"
                  type="button"
                  size="sm"
                  variant="ghost"
                  class="text-n-ruby-11"
                  :aria-labelledby="`${idOf(connection, 'disconnect')} ${idOf(connection, 'name')}`"
                  data-testid="inclamo-marketplaces-disconnect"
                  @click="askToDisconnect(connection)"
                >
                  {{ t('MARKETPLACES.DISCONNECT') }}
                </Button>
              </div>
            </li>
          </ul>
        </div>
      </div>

      <MarketplaceConnectDialog ref="keyDialog" :platforms="withKey" @done="connected" @unsure="load" />
      <MarketplaceSignInDialog ref="signInDialog" @refused="load" />
      <Dialog ref="confirmDialog" width="md" :show-cancel-button="false" :show-confirm-button="false" @confirm="disconnect" @close="leaving = null">
        <div v-if="leaving" ref="confirmFrame" class="flex flex-col gap-3 text-sm text-n-slate-12" data-testid="inclamo-marketplaces-confirm">
          <h3 :id="CONFIRM_TITLE_ID" class="m-0 break-words text-base font-semibold">{{ t('MARKETPLACES.CONFIRM.TITLE', { shop: leaving.name }) }}</h3>
          <p class="mb-0 leading-5">{{ t('MARKETPLACES.CONFIRM.TEXT') }}</p>
          <p v-if="platformSide" class="mb-0 leading-5" data-testid="inclamo-marketplaces-confirm-platform">{{ platformSide }}</p>
          <p v-if="disconnectError" role="alert" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-confirm-error">{{ disconnectError }}</p>
          <div class="flex flex-wrap justify-end gap-2 pt-2">
            <Button type="button" variant="ghost" data-testid="inclamo-marketplaces-confirm-no" @click="confirmDialog.close()">{{ t('MARKETPLACES.CONFIRM.NO') }}</Button>
            <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
            <Button type="submit" variant="destructive" class="aria-disabled:opacity-50" :aria-disabled="disconnecting" data-testid="inclamo-marketplaces-confirm-yes">
              {{ t(disconnecting ? 'MARKETPLACES.CONFIRM.DISCONNECTING' : 'MARKETPLACES.DISCONNECT') }}
            </Button>
          </div>
        </div>
      </Dialog>
    </template>
  </SettingsLayout>
</template>
