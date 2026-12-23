<script setup>
// The Pages, Instagram and TikTok accounts of the Comments section
// (docs/social-comments.md): whether the comments of each are received and, when
// not, why and since when. An administrator turns one on or off, signs the Page
// in again and has it checked, and says where to buy for a TikTok account. One that needs attention is always on screen, the
// others are a click away.
import { computed, ref } from 'vue';
import { ChevronDown } from 'lucide-vue-next';
import { useAccount } from 'dashboard/composables/useAccount';
import { useAdmin } from 'dashboard/composables/useAdmin';
import { t, has } from '../i18n';
import { dateTime } from '../format';
import { commentsApi } from './api';
import { commentAccounts, loadComments } from './state';
import PageSignIn from './PageSignIn';
import TiktokDisconnect from './TiktokDisconnect.vue';
import WhereToBuy from './WhereToBuy.vue';

// Instagram's own sign-in gives no comments; the installation's switch is not
// the store's, and neither is what another store holds; a disconnected TikTok account is connected again (TiktokConnect).
const NO_SWITCH = ['instagram_sign_in', 'not_offered', 'held_elsewhere', 'disconnected'];
// Signing the Page in again, with the permission for comments, takes these away.
const SIGN_IN_HELPS = ['page_sign_in', 'permission_missing'];

const { accountId, accountScopedRoute } = useAccount();
const { isAdmin } = useAdmin();
const busy = ref(null);
const problem = ref({});
const opened = ref(false);

// What is wrong now: the reason it stopped, else the last failed reading, else a refused subscription.
const trouble = account => {
  if (!account.enabled) return null;
  if (account.stopped_reason || !account.receiving) return { group: 'STOPPED', code: account.stopped_reason };
  if (!account.unread_since) return null;
  if (account.read_error) return { group: 'NOT_READ', code: account.read_error };
  return { group: 'NOT_SUBSCRIBED', code: account.subscription_error };
};
const state = account => {
  if (!account.enabled) return 'OFF';
  return trouble(account)?.group || 'RECEIVING';
};
const reason = account => {
  const { group, code } = trouble(account);
  if (!code) return '';
  const words = group === 'STOPPED' ? `COMMENTS.ACCOUNTS.REASONS.${code}` : `COMMENTS.ACCOUNTS.ERRORS.${code}`;
  return has(words) ? t(words) : t('COMMENTS.ACCOUNTS.ERRORS.other', { code });
};
const working = computed(() => commentAccounts.value.filter(account => state(account) === 'RECEIVING'));
const listed = computed(() => (opened.value ? commentAccounts.value : commentAccounts.value.filter(account => !working.value.includes(account))));

const canSwitch = account => !NO_SWITCH.includes(account.stopped_reason);
const isTiktok = account => account.platform === 'tiktok';
const canCheck = account => account.enabled && (Boolean(account.direct_inbox_id) || isTiktok(account)) && canSwitch(account);
const canDisconnect = account => isTiktok(account) && !['disconnected', 'authorization_revoked', 'authorization_expired'].includes(account.stopped_reason);
const canSignIn = account => Boolean(account.direct_inbox_id) && canCheck(account) && [account.stopped_reason, account.subscription_error, account.read_error].some(code => SIGN_IN_HELPS.includes(code));
const canConnect = account => account.enabled && ['inbox_deleted', 'instagram_sign_in'].includes(account.stopped_reason);

// Each answers once the platform was asked, so the list is read again after it.
const run = async (account, call) => {
  busy.value = account.id;
  problem.value = {};
  // One that works again stays on screen, so that this is seen.
  opened.value = true;
  try {
    await call();
  } catch (error) {
    problem.value = { id: account.id, text: error.response?.data?.message || t('COMMENTS.ACCOUNTS.FAILED') };
  }
  await loadComments(accountId.value);
  busy.value = null;
};
const turn = account => run(account, () => commentsApi.switchAccount(account.id, !account.enabled));
const sayWhereToBuy = (account, where) => run(account, () => commentsApi.setWhereToBuy(account.id, where));
const check = account => run(account, () => commentsApi.recheckAccount(account.id));
const disconnect = account => run(account, () => commentsApi.disconnectTiktok(account.id));
</script>

<template>
  <section v-if="commentAccounts.length" class="flex flex-col gap-2 text-sm text-n-slate-12" data-testid="inclamo-comment-accounts">
    <button
      v-if="working.length"
      type="button"
      class="flex items-center gap-1 self-start p-0 text-xs text-n-slate-11"
      :aria-expanded="opened"
      data-testid="inclamo-comment-accounts-toggle"
      @click="opened = !opened"
    >
      {{ t('COMMENTS.ACCOUNTS.TITLE') }}
      <ChevronDown :size="14" :class="{ 'rotate-180': opened }" aria-hidden="true" />
    </button>
    <h2 v-else class="mb-0 text-xs text-n-slate-11">{{ t('COMMENTS.ACCOUNTS.TITLE') }}</h2>
    <ul v-if="listed.length" class="flex max-h-[40vh] flex-col gap-2 overflow-y-auto p-px">
      <li
        v-for="account in listed"
        :key="account.id"
        class="flex flex-col gap-1 rounded-md p-3 outline outline-1 outline-n-weak"
        data-testid="inclamo-comment-account"
        :data-account-id="account.id"
      >
        <div class="flex items-start justify-between gap-3">
          <span class="flex min-w-0 flex-col">
            <span class="truncate font-medium" data-testid="inclamo-comment-account-name">{{ account.name }}</span>
            <span class="text-xs text-n-slate-11">{{ t(`COMMENTS.ACCOUNTS.PLATFORMS.${account.platform}`) }}</span>
          </span>
          <span
            class="shrink-0 text-xs"
            :class="{ 'text-n-teal-11': state(account) === 'RECEIVING', 'text-n-slate-11': state(account) === 'OFF', 'text-n-ruby-11': trouble(account) }"
            data-testid="inclamo-comment-account-state"
          >
            {{ t(`COMMENTS.ACCOUNTS.STATES.${state(account)}`) }}
          </span>
        </div>

        <p v-if="trouble(account)" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-comment-account-trouble">
          {{ reason(account) }}
          <template v-if="account.unread_since">{{ t('COMMENTS.ACCOUNTS.SINCE', { time: dateTime(account.unread_since) }) }}</template>
        </p>
        <p v-if="account.inbox_name" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-comment-account-inbox">{{ t('COMMENTS.ACCOUNTS.INBOX', { name: account.inbox_name }) }}</p>

        <WhereToBuy v-if="isAdmin && isTiktok(account) && account.enabled" :value="account.where_to_buy" :disabled="busy !== null" @change="where => sayWhereToBuy(account, where)" />
        <div v-if="isAdmin" class="flex flex-wrap gap-3 text-xs">
          <button v-if="canSwitch(account)" type="button" class="text-n-blue-text disabled:opacity-50" :disabled="busy !== null" data-testid="inclamo-comment-account-switch" @click="turn(account)">
            {{ account.enabled ? t('COMMENTS.ACCOUNTS.TURN_OFF') : t('COMMENTS.ACCOUNTS.TURN_ON') }}
          </button>
          <PageSignIn v-if="canSignIn(account)" :inbox="{ id: account.direct_inbox_id }" @done="check(account)" />
          <router-link v-if="canConnect(account)" :to="accountScopedRoute('settings_inbox_new')" class="text-n-blue-text" data-testid="inclamo-comment-account-connect">
            {{ t('COMMENTS.ACCOUNTS.CONNECT_PAGE') }}
          </router-link>
          <button v-if="canCheck(account)" type="button" class="text-n-blue-text disabled:opacity-50" :disabled="busy !== null" data-testid="inclamo-comment-account-check" @click="check(account)">
            {{ busy === account.id ? t('COMMENTS.ACCOUNTS.CHECKING') : t('COMMENTS.ACCOUNTS.CHECK') }}
          </button>
          <TiktokDisconnect v-if="canDisconnect(account)" :name="account.name" :disabled="busy !== null" @confirmed="disconnect(account)" />
        </div>
        <p v-if="problem.id === account.id" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-comment-account-problem">{{ problem.text }}</p>
      </li>
    </ul>
  </section>
</template>
