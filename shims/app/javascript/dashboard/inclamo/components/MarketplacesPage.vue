<script setup>
// Settings → Marketplaces: the account's shops on the marketplaces this helpdesk
// offers (capability marketplace-connection). A shop is connected with a key
// made in the marketplace's cabinet, and gets an inbox of its own. A shop of a
// marketplace that is offered no longer stays here and can be managed. Who
// answers in the inbox is not this page's matter.
import { computed, nextTick, onActivated, onDeactivated, onMounted, ref } from 'vue';
import SettingsLayout from 'dashboard/routes/dashboard/settings/SettingsLayout.vue';
import BaseSettingsHeader from 'dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { useStore } from 'dashboard/composables/store';
import MarketplaceConnectDialog from './MarketplaceConnectDialog.vue';
import { Button } from '../ui/button';
import { dayText, endNotice, explain, explainProblem, keyAction, marketplacesApi } from '../marketplaces';
import { t } from '../i18n';

const CONFIRM_TITLE_ID = 'inclamo-marketplaces-confirm-title';
const DOTS = { connected: 'bg-n-teal-9', refused: 'bg-n-ruby-9', disconnected: 'bg-n-slate-8' };

const store = useStore();
const page = ref(null);
const loading = ref(true);
const failed = ref(false);
// What the last action came to.
const done = ref('');
const root = ref(null);
const keyDialog = ref(null);
const confirmDialog = ref(null);
const confirmFrame = ref(null);
const leaving = ref(null);
const disconnecting = ref(false);
const disconnectError = ref('');
let reads = 0;

const connections = computed(() => page.value?.connections || []);
const platforms = computed(() => page.value?.platforms || []);
const encrypted = computed(() => Boolean(page.value?.encryption_configured));
const offers = computed(() => platforms.value.some(platform => platform.offered));
const platformOf = connection => platforms.value.find(({ key }) => key === connection.platform);
// Whether its marketplace is still offered or not. A key cannot be kept without
// encryption, nor asked for without the fields of a marketplace this version knows.
const takesKey = connection => encrypted.value && Boolean(platformOf(connection));
const idOf = (connection, part) => `inclamo-marketplaces-${connection.id}-${part}`;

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

const askForKey = connection => {
  done.value = '';
  keyDialog.value.open(connection);
};

const askToDisconnect = async connection => {
  done.value = '';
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
    if (waited) (document.getElementById(idOf(connection, 'key')) || root.value)?.focus();
  } catch (error) {
    const reason = explain(error, platformOf(connection));
    if (leaving.value === connection) disconnectError.value = reason;
    else useAlert(reason);
    load();
  } finally {
    disconnecting.value = false;
  }
};

onMounted(load);
// The settings frame keeps the page while another one is open: an inbox deleted
// there takes its shop along.
onActivated(() => loading.value || load());
onDeactivated(() => {
  done.value = '';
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
          <p v-if="done" class="mb-0 break-words rounded-lg bg-n-teal-3 px-3 py-2.5 leading-5 text-n-teal-11" data-testid="inclamo-marketplaces-done">{{ done }}</p>
        </div>

        <div v-if="page" class="flex flex-col gap-4" data-testid="inclamo-marketplaces-page">
          <p v-if="!encrypted" class="mb-0 rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-no-encryption">{{ t('MARKETPLACES.ERRORS.encryption_missing') }}</p>
          <p v-else-if="!offers" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-not-offered">{{ t('MARKETPLACES.NOT_OFFERED') }}</p>
          <Button v-else type="button" class="self-start" data-testid="inclamo-marketplaces-connect" @click="askForKey()">{{ t('MARKETPLACES.CONNECT') }}</Button>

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
                  <span class="text-n-slate-11" data-testid="inclamo-marketplaces-platform-title">{{ connection.title }}</span>
                  <span class="inline-flex items-center gap-1.5 text-n-slate-11" data-testid="inclamo-marketplaces-status">
                    <span class="size-2 shrink-0 rounded-full" :class="DOTS[connection.status]" aria-hidden="true" />
                    {{ t(`MARKETPLACES.STATUS.${connection.status}`) }}
                  </span>
                </div>
                <p v-if="connection.status === 'refused'" class="mb-0 max-w-2xl break-words leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-problem">{{ explainProblem(connection) }}</p>
                <p v-else-if="connection.status === 'disconnected'" class="mb-0 max-w-2xl leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-stopped">{{ t(takesKey(connection) ? 'MARKETPLACES.STOPPED.RETURN' : 'MARKETPLACES.STOPPED.PLAIN') }}</p>
                <template v-else>
                  <p v-if="endNotice(connection.credential_expires_on)" class="mb-0 max-w-2xl rounded-lg bg-n-amber-3 px-3 py-2 leading-5" data-testid="inclamo-marketplaces-ends">{{ endNotice(connection.credential_expires_on) }}</p>
                  <p v-if="connection.credential_expires_on" class="mb-0 leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-valid-until">
                    {{ t('MARKETPLACES.VALID_UNTIL', { date: dayText(connection.credential_expires_on) }) }}
                  </p>
                </template>
                <p v-if="connection.counterpart" class="mb-0 leading-5 text-n-slate-11" data-testid="inclamo-marketplaces-counterpart">{{ t(`MARKETPLACES.COUNTERPART.${connection.counterpart}`) }}</p>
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
                  v-if="takesKey(connection)"
                  :id="idOf(connection, 'key')"
                  type="button"
                  size="sm"
                  :variant="connection.status === 'refused' ? 'default' : 'outline'"
                  class="border-solid"
                  :aria-labelledby="`${idOf(connection, 'key')} ${idOf(connection, 'name')}`"
                  data-testid="inclamo-marketplaces-key"
                  @click="askForKey(connection)"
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

      <MarketplaceConnectDialog ref="keyDialog" :platforms="platforms" @done="connected" @unsure="load" />
      <Dialog ref="confirmDialog" width="md" :show-cancel-button="false" :show-confirm-button="false" @confirm="disconnect" @close="leaving = null">
        <div v-if="leaving" ref="confirmFrame" class="flex flex-col gap-3 text-sm text-n-slate-12" data-testid="inclamo-marketplaces-confirm">
          <h3 :id="CONFIRM_TITLE_ID" class="m-0 break-words text-base font-semibold">{{ t('MARKETPLACES.CONFIRM.TITLE', { shop: leaving.name }) }}</h3>
          <p class="mb-0 leading-5">{{ t('MARKETPLACES.CONFIRM.TEXT') }}</p>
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
