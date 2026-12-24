<script setup>
// Connecting a TikTok account to the Comments section (docs/social-comments.md):
// Connect takes the administrator to TikTok's own page, where the owner of the
// account allows the helpdesk's app; TikTok then sends the browser back here,
// through the helpdesk's callback, with what happened in the address (`outcome`,
// said once: a reload does not repeat it).
import { onMounted, ref } from 'vue';
import { useRouter } from 'vue-router';
import { commentsApi } from './api';
import { canConnectTiktok } from './state';
import { t } from '../i18n';

const props = defineProps({
  outcome: { type: String, default: null },
});

// What the callback can say (Inclamo::Comments::Tiktok::CallbacksController).
const OUTCOMES = [
  'connected',
  'connected_elsewhere',
  'denied',
  'expired',
  'forbidden',
  'permissions_missing',
  'authorization_failed',
  'tiktok_unavailable',
  'encryption_not_configured',
];

const router = useRouter();
const said = OUTCOMES.includes(props.outcome) ? props.outcome : null;
const busy = ref(false);
const problem = ref('');

// TikTok's page opens in this tab: the callback's cookie belongs to this browser.
const connect = async () => {
  busy.value = true;
  problem.value = '';
  try {
    const { data } = await commentsApi.connectTiktok();
    window.open(data.authorize_url, '_self');
  } catch (error) {
    problem.value = error.response?.data?.message || t('SOCIAL_COMMENTS.ACCOUNTS.FAILED');
    busy.value = false;
  }
};

onMounted(() => {
  if (props.outcome) router.replace({ query: {} });
});
</script>

<template>
  <div class="flex flex-col gap-2 text-xs" data-testid="inclamo-comments-tiktok">
    <p
      v-if="said"
      :role="said === 'connected' ? 'status' : 'alert'"
      class="mb-0 rounded-md px-3 py-2"
      :class="said === 'connected' ? 'bg-n-teal-3 text-n-teal-11' : 'bg-n-ruby-3 text-n-ruby-11'"
      data-testid="inclamo-comments-tiktok-result"
    >
      {{ t(`SOCIAL_COMMENTS.ACCOUNTS.TIKTOK.RESULTS.${said}`) }}
    </p>
    <template v-if="canConnectTiktok">
      <button type="button" class="self-start p-0 text-n-blue-text disabled:opacity-50" :disabled="busy" data-testid="inclamo-comments-tiktok-connect" @click="connect">
        {{ t('SOCIAL_COMMENTS.ACCOUNTS.TIKTOK.CONNECT') }}
      </button>
      <span class="text-n-slate-11">{{ t('SOCIAL_COMMENTS.ACCOUNTS.TIKTOK.CONNECT_NOTE') }}</span>
    </template>
    <p v-if="problem" role="alert" class="mb-0 text-n-ruby-11" data-testid="inclamo-comments-tiktok-problem">{{ problem }}</p>
  </div>
</template>
