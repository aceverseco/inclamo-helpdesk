<script setup>
// Settings → TikTok Shop: the account's TikTok Shops (capability
// tiktok-shop-channel). Connect takes the administrator to TikTok Shop's own
// authorization page; TikTok then sends the browser back here, through the
// helpdesk's callback, with the result in the address. Nothing is copied by
// hand. Each shop has its own inbox; Disconnect stops it and keeps its
// conversations. An installation without the TikTok Shop app offers nothing
// to connect.
import { ref, computed, onMounted, onDeactivated } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import SettingsLayout from 'dashboard/routes/dashboard/settings/SettingsLayout.vue';
import BaseSettingsHeader from 'dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue';
import { tiktokShopApi } from '../tiktokShop';
import { AI_AGENT_ROUTE } from '../routes';
import { t, has } from '../i18n';
import { date } from '../format';

// What the callback can say (Inclamo::TiktokShop::CallbacksController).
const RESULTS = ['connected', 'connected_elsewhere', 'denied', 'expired', 'forbidden', 'not_seller', 'no_shops', 'authorization_failed', 'tiktok_unavailable', 'encryption_not_configured'];
// The authorization's end is shown once it is this close.
const EXPIRY_NOTICE_DAYS = 30;

const route = useRoute();
const router = useRouter();
const page = ref(null);
const loading = ref(true);
const failed = ref(false);
const busy = ref(false);
const actionError = ref('');
const disconnecting = ref(null);

const count = name => Number.parseInt(route.query[name], 10) || 0;
const outcome = RESULTS.includes(route.query.result) ? route.query.result : null;
const result = ref({
  outcome,
  ok: outcome === 'connected',
  connected: count('connected'),
  elsewhere: count('elsewhere'),
});

const connections = computed(() => page.value?.connections || []);
const offered = computed(() => Boolean(page.value?.configured && page.value?.encryption_configured));
// Why the server refused, by its code and in the interface's language; a code
// without a text here gets the general one.
const refusal = (error, general) => {
  const code = error?.response?.data?.error;
  return code && has(`TIKTOK_SHOP.SETTINGS.ERRORS.${code}`) ? t(`TIKTOK_SHOP.SETTINGS.ERRORS.${code}`) : general;
};
const shopName = connection => connection.shop_name || connection.shop_id;
const expiresSoon = connection => {
  if (connection.status !== 'connected' || !connection.authorization_expires_at) return false;
  const left = new Date(connection.authorization_expires_at).getTime() - Date.now();
  return left < EXPIRY_NOTICE_DAYS * 86400000;
};

const load = async () => {
  try {
    page.value = (await tiktokShopApi.connections()).data;
    failed.value = false;
  } catch (error) {
    failed.value = true;
  } finally {
    loading.value = false;
  }
};

// TikTok's page opens in this tab: the callback's cookie belongs to this browser.
const connect = async () => {
  busy.value = true;
  actionError.value = '';
  try {
    const { data } = await tiktokShopApi.connect();
    window.open(data.authorize_url, '_self');
  } catch (error) {
    actionError.value = refusal(error, t('TIKTOK_SHOP.SETTINGS.CONNECT_FAILED'));
    busy.value = false;
  }
};

const disconnect = async connection => {
  busy.value = true;
  actionError.value = '';
  try {
    await tiktokShopApi.disconnect(connection.id);
    disconnecting.value = null;
    await load();
  } catch (error) {
    actionError.value = refusal(error, t('TIKTOK_SHOP.SETTINGS.DISCONNECT_FAILED'));
  } finally {
    busy.value = false;
  }
};

onMounted(() => {
  // The result is shown once: a reload of the page does not repeat it.
  if (route.query.result) router.replace({ query: {} });
  load();
});
// Nor does coming back from another settings page: the frame keeps this one alive.
onDeactivated(() => {
  result.value = { outcome: null };
});
</script>

<template>
  <SettingsLayout :is-loading="loading" :loading-message="t('TIKTOK_SHOP.SETTINGS.LOADING')">
    <template #header>
      <BaseSettingsHeader :title="t('TIKTOK_SHOP.SETTINGS.TITLE')" :description="t('TIKTOK_SHOP.SETTINGS.INTRO')" />
    </template>
    <template #body>
      <p v-if="failed" class="text-sm text-n-ruby-11" data-testid="inclamo-tiktok-shop-failed">{{ t('TIKTOK_SHOP.SETTINGS.FAILED') }}</p>
      <div v-else-if="page" class="flex flex-col gap-4 text-sm text-n-slate-12" data-testid="inclamo-tiktok-shop-page">
        <div
          v-if="result.outcome"
          :role="result.ok ? 'status' : 'alert'"
          class="flex flex-col gap-1 rounded-md p-3"
          :class="result.ok ? 'bg-n-teal-3 text-n-teal-11' : 'bg-n-ruby-3 text-n-ruby-11'"
          data-testid="inclamo-tiktok-shop-result"
        >
          <span>{{ t(`TIKTOK_SHOP.SETTINGS.RESULTS.${result.outcome}`, { count: result.connected }) }}</span>
          <span v-if="result.ok && result.elsewhere" data-testid="inclamo-tiktok-shop-result-elsewhere">
            {{ t('TIKTOK_SHOP.SETTINGS.RESULTS.ELSEWHERE_TOO', { count: result.elsewhere }) }}
          </span>
        </div>

        <p v-if="!page.configured" class="text-n-slate-11" data-testid="inclamo-tiktok-shop-not-configured">{{ t('TIKTOK_SHOP.SETTINGS.NOT_CONFIGURED') }}</p>
        <p v-else-if="!page.encryption_configured" class="text-n-ruby-11" data-testid="inclamo-tiktok-shop-no-encryption">{{ t('TIKTOK_SHOP.SETTINGS.NO_ENCRYPTION') }}</p>
        <p v-if="actionError" role="alert" class="text-n-ruby-11" data-testid="inclamo-tiktok-shop-error">{{ actionError }}</p>

        <template v-if="offered">
          <div class="flex flex-col gap-1">
            <button
              type="button"
              class="self-start rounded-md bg-n-brand px-3 py-1.5 text-white disabled:opacity-50"
              :disabled="busy"
              data-testid="inclamo-tiktok-shop-connect"
              @click="connect"
            >
              {{ t('TIKTOK_SHOP.SETTINGS.CONNECT') }}
            </button>
            <span class="text-xs text-n-slate-11">{{ t('TIKTOK_SHOP.SETTINGS.CONNECT_NOTE') }}</span>
          </div>
        </template>

        <p v-if="!connections.length" class="text-n-slate-11" data-testid="inclamo-tiktok-shop-none">{{ t('TIKTOK_SHOP.SETTINGS.NONE') }}</p>
        <ul v-else class="flex flex-col gap-2">
          <li
            v-for="connection in connections"
            :key="connection.id"
            class="flex flex-col gap-1 rounded-md outline outline-1 outline-n-weak p-3"
            data-testid="inclamo-tiktok-shop-connection"
            :data-connection-id="connection.id"
          >
            <div class="flex items-start justify-between gap-3">
              <span class="flex flex-col">
                <span class="font-medium" data-testid="inclamo-tiktok-shop-name">{{ shopName(connection) }}</span>
                <span class="text-xs" :class="connection.status === 'connected' ? 'text-n-teal-11' : 'text-n-ruby-11'" data-testid="inclamo-tiktok-shop-status">
                  {{ t(`TIKTOK_SHOP.SETTINGS.STATUS.${connection.status}`) }}
                </span>
              </span>
              <span v-if="connection.status === 'connected' && disconnecting !== connection.id" class="shrink-0 text-xs">
                <button type="button" class="text-n-ruby-11 disabled:opacity-50" :disabled="busy" data-testid="inclamo-tiktok-shop-disconnect" @click="disconnecting = connection.id">
                  {{ t('TIKTOK_SHOP.SETTINGS.DISCONNECT') }}
                </button>
              </span>
              <button
                v-else-if="connection.status !== 'connected' && offered"
                type="button"
                class="shrink-0 text-xs text-n-blue-text disabled:opacity-50"
                :disabled="busy"
                data-testid="inclamo-tiktok-shop-connect-again"
                @click="connect"
              >
                {{ t('TIKTOK_SHOP.SETTINGS.CONNECT_AGAIN') }}
              </button>
            </div>

            <div v-if="disconnecting === connection.id" class="flex flex-wrap items-center gap-3 text-xs" data-testid="inclamo-tiktok-shop-disconnect-confirm">
              <span>{{ t('TIKTOK_SHOP.SETTINGS.DISCONNECT_CONFIRM', { shop: shopName(connection) }) }}</span>
              <button type="button" class="text-n-ruby-11 disabled:opacity-50" :disabled="busy" data-testid="inclamo-tiktok-shop-disconnect-yes" @click="disconnect(connection)">
                {{ t('TIKTOK_SHOP.SETTINGS.DISCONNECT') }}
              </button>
              <button type="button" class="text-n-slate-11" @click="disconnecting = null">{{ t('DIALOG.BACK') }}</button>
            </div>

            <span v-if="connection.inbox_name" class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-inbox">
              {{ t('TIKTOK_SHOP.SETTINGS.INBOX', { name: connection.inbox_name }) }}
            </span>
            <template v-if="connection.status === 'connected'">
              <span v-if="connection.ai_agent" class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-ai-agent">{{ t('TIKTOK_SHOP.SETTINGS.AI_AGENT') }}</span>
              <span v-else class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-team">
                {{ t('TIKTOK_SHOP.SETTINGS.TEAM') }}
                <router-link :to="{ name: AI_AGENT_ROUTE }" class="text-n-blue-text">{{ t('TIKTOK_SHOP.SETTINGS.AI_AGENT_LINK') }}</router-link>
              </span>
              <span v-if="expiresSoon(connection)" class="text-xs text-n-amber-11" data-testid="inclamo-tiktok-shop-expires">
                {{ t('TIKTOK_SHOP.SETTINGS.EXPIRES', { date: date(connection.authorization_expires_at) }) }}
              </span>
            </template>
            <span v-else class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-stopped">{{ t('TIKTOK_SHOP.SETTINGS.STOPPED') }}</span>
          </li>
        </ul>
      </div>
    </template>
  </SettingsLayout>
</template>
