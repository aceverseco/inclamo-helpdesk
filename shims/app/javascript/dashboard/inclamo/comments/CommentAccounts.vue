<script setup>
// The Pages, Instagram and TikTok accounts of the Comments section
// (docs/social-comments.md): whether the comments of each are received and, when
// not, why and since when. An administrator turns one on or off and has it
// checked, goes to the setup of comments, where the Page is signed in again, and says where to buy for a TikTok account. One that needs attention is always on screen, the
// others are a click away.
import { computed, ref } from 'vue';
import { ChevronDown } from 'lucide-vue-next';
import { useAccount } from 'dashboard/composables/useAccount';
import { useAdmin } from 'dashboard/composables/useAdmin';
import { t, has } from '../i18n';
import { dateTime } from '../format';
import { commentsApi } from './api';
import { commentAccounts, isConnectedTiktok, loadComments } from './state';
import TiktokDisconnect from './TiktokDisconnect.vue';
import WhereToBuy from './WhereToBuy.vue';
import { META_COMMENTS_ROUTE } from '../routes';

// What the switch does not decide: the installation's own switch, a Page nobody
// has set up, one that another store holds, and a disconnected TikTok account,
// which is connected again (TiktokConnect).
const NO_SWITCH = ['not_offered', 'not_set_up', 'held_elsewhere', 'disconnected'];
// The setup of comments takes these away: a Page is set up there, and signed in
// again with the permission for comments.
const SETUP_HELPS = ['not_set_up', 'page_sign_in', 'permission_missing', 'instagram_unlinked'];

const { accountId, accountScopedRoute } = useAccount();
const { isAdmin } = useAdmin();
const busy = ref(null);
const problem = ref({});
const opened = ref(false);

// What is wrong now: the reason it stopped, else the last failed reading, else a refused subscription.
const trouble = account => {
  if (!account.enabled) return null;
  if (account.stopped_reason || !account.receiving) return { group: 'STOPPED', code: account.stopped_reason };
  if (account.unread_since && account.read_error) return { group: 'NOT_READ', code: account.read_error };
  if (account.unread_since || account.subscription === 'refused') return { group: 'NOT_SUBSCRIBED', code: account.subscription_error };
  return null;
};
const state = account => {
  if (!account.enabled) return 'OFF';
  return trouble(account)?.group || 'RECEIVING';
};
const reason = account => {
  const { group, code } = trouble(account);
  if (!code) return '';
  const words = group === 'STOPPED' ? `SOCIAL_COMMENTS.ACCOUNTS.REASONS.${code}` : `SOCIAL_COMMENTS.ACCOUNTS.ERRORS.${code}`;
  return has(words) ? t(words) : t('SOCIAL_COMMENTS.ACCOUNTS.ERRORS.other', { code });
};
const working = computed(() => commentAccounts.value.filter(account => state(account) === 'RECEIVING'));
const listed = computed(() => (opened.value ? commentAccounts.value : commentAccounts.value.filter(account => !working.value.includes(account))));

const canSwitch = account => !NO_SWITCH.includes(account.stopped_reason);
const isTiktok = account => account.platform === 'tiktok';
const canCheck = account => account.enabled && (Boolean(account.direct_inbox_id) || isTiktok(account)) && canSwitch(account);
const canSetUp = account => !isTiktok(account) && SETUP_HELPS.includes(trouble(account)?.code);
const canConnect = account => account.enabled && account.stopped_reason === 'inbox_deleted';

// Each answers once the platform was asked, so the list is read again after it.
const run = async (account, call) => {
  busy.value = account.id;
  problem.value = {};
  // One that works again stays on screen, so that this is seen.
  opened.value = true;
  try {
    await call();
  } catch (error) {
    problem.value = { id: account.id, text: error.response?.data?.message || t('SOCIAL_COMMENTS.ACCOUNTS.FAILED') };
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
      {{ t('SOCIAL_COMMENTS.ACCOUNTS.TITLE') }}
      <ChevronDown :size="14" :class="{ 'rotate-180': opened }" aria-hidden="true" />
    </button>
    <h2 v-else class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.ACCOUNTS.TITLE') }}</h2>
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
            <span class="text-xs text-n-slate-11">{{ t(`SOCIAL_COMMENTS.ACCOUNTS.PLATFORMS.${account.platform}`) }}</span>
          </span>
          <span
            class="shrink-0 text-xs"
            :class="{ 'text-n-teal-11': state(account) === 'RECEIVING', 'text-n-slate-11': state(account) === 'OFF', 'text-n-ruby-11': trouble(account) }"
            data-testid="inclamo-comment-account-state"
          >
            {{ t(`SOCIAL_COMMENTS.ACCOUNTS.STATES.${state(account)}`) }}
          </span>
        </div>

        <p v-if="trouble(account)" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-comment-account-trouble">
          {{ reason(account) }}
          <template v-if="account.unread_since">{{ t('SOCIAL_COMMENTS.ACCOUNTS.SINCE', { time: dateTime(account.unread_since) }) }}</template>
        </p>
        <p v-if="account.inbox_name" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-comment-account-inbox">{{ t('SOCIAL_COMMENTS.ACCOUNTS.INBOX', { name: account.inbox_name }) }}</p>

        <WhereToBuy v-if="isAdmin && isConnectedTiktok(account) && account.enabled" :value="account.where_to_buy" :disabled="busy !== null" @change="where => sayWhereToBuy(account, where)" />
        <div v-if="isAdmin" class="flex flex-wrap gap-3 text-xs">
          <button v-if="canSwitch(account)" type="button" class="text-n-blue-text disabled:opacity-50" :disabled="busy !== null" data-testid="inclamo-comment-account-switch" @click="turn(account)">
            {{ account.enabled ? t('SOCIAL_COMMENTS.ACCOUNTS.TURN_OFF') : t('SOCIAL_COMMENTS.ACCOUNTS.TURN_ON') }}
          </button>
          <router-link v-if="canSetUp(account)" :to="accountScopedRoute(META_COMMENTS_ROUTE)" class="text-n-blue-text" data-testid="inclamo-comment-account-setup">
            {{ t('SOCIAL_COMMENTS.ACCOUNTS.OPEN_SETUP') }}
          </router-link>
          <router-link v-if="canConnect(account)" :to="accountScopedRoute('settings_inbox_new')" class="text-n-blue-text" data-testid="inclamo-comment-account-connect">
            {{ t('SOCIAL_COMMENTS.ACCOUNTS.CONNECT_PAGE') }}
          </router-link>
          <button v-if="canCheck(account)" type="button" class="text-n-blue-text disabled:opacity-50" :disabled="busy !== null" data-testid="inclamo-comment-account-check" @click="check(account)">
            {{ busy === account.id ? t('SOCIAL_COMMENTS.ACCOUNTS.CHECKING') : t('SOCIAL_COMMENTS.ACCOUNTS.CHECK') }}
          </button>
          <TiktokDisconnect v-if="isConnectedTiktok(account)" :name="account.name" :disabled="busy !== null" @confirmed="disconnect(account)" />
        </div>
        <p v-if="problem.id === account.id" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-comment-account-problem">{{ problem.text }}</p>
      </li>
    </ul>
  </section>
</template>
