<script setup>
// Settings → Comments: for each Facebook Page and linked Instagram account,
// whether its new comments come in, and what is needed for it. Access is given
// through Facebook's login and changes nothing in a setup; a setup changes
// nothing in private messages. An operator opens this to some accounts only.
import { computed, nextTick, onActivated, onBeforeUnmount, onMounted, ref } from 'vue';
import SettingsLayout from 'dashboard/routes/dashboard/settings/SettingsLayout.vue';
import BaseSettingsHeader from 'dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue';
import { useAlert } from 'dashboard/composables';
import { useAccount } from 'dashboard/composables/useAccount';
import { buildFacebookLoginScopes } from 'dashboard/helper/facebookScopes';
import { usePageReconnect } from '../publications/usePageReconnect';
import { Button } from '../ui/button';
import CommentSource from './CommentSource.vue';
import CommentWizard from './CommentWizard.vue';
import { commentsApi } from './comments';
import { explain, loginFor, stateOf } from './source';
import { t } from '../i18n';

const { accountId } = useAccount();
// { app, receiver, ai, sources }, as the helpdesk gave it last.
const page = ref(null);
const loading = ref(false);
const failed = ref('');
const root = ref(null);
const wizard = ref(null);
// { action, id }: what was pressed and is under way, a login apart.
const working = ref(null);
// { id, text }: what came of the last press, beside the source it was for.
const notice = ref({});
let asked = 0;
let left = false;

const sources = computed(() => page.value?.sources || []);
// An inbox is a Page, and an Instagram account linked to it is in the same one.
const pages = computed(() => {
  const inboxes = new Map();
  sources.value.forEach(source => inboxes.set(source.inbox_id, [...(inboxes.get(source.inbox_id) || []), source]));
  return [...inboxes].map(([id, its]) => ({ id, name: its[0].name, nameId: `inclamo-comments-page-${id}`, sources: its }));
});

const load = async ({ fresh = false } = {}) => {
  asked += 1;
  const mine = asked;
  loading.value = true;
  try {
    const { data } = await commentsApi.list({ fresh });
    if (mine !== asked) return;
    page.value = data;
    failed.value = '';
  } catch (error) {
    if (mine === asked) failed.value = t(error.response?.data?.error === 'not_offered' ? 'COMMENTS.ERRORS.not_offered' : 'COMMENTS.FAILED');
  } finally {
    if (mine === asked) loading.value = false;
  }
};

// Puts in what the helpdesk said of some sources. A list asked for before that
// may arrive after it, and is dropped.
const put = change => {
  asked += 1;
  loading.value = false;
  page.value = { ...page.value, sources: change(sources.value) };
};
const putSource = source => put(all => all.map(one => (one.id === source.id ? source : one)));
// A login may bring another Instagram account, or none.
const putInbox = (inboxId, its) =>
  put(all => {
    const at = all.findIndex(one => one.inbox_id === inboxId);
    return [...all.slice(0, at), ...its, ...all.slice(at).filter(one => one.inbox_id !== inboxId)];
  });

// The button that was pressed may be gone with what it was for: the keyboard
// goes on from its source. Whoever has moved on is left where they are.
const keepFocus = async id => {
  await nextTick();
  if (document.activeElement !== document.body) return;
  const card = [...(root.value?.querySelectorAll('[data-source]') || [])].find(element => element.dataset.source === id);
  (card || root.value)?.focus();
};
const reload = async () => {
  if (loading.value) return;
  await load();
  keepFocus();
};
// Beside the source; whoever has left the page is told where they are.
const say = (text, { id }) => {
  if (left) useAlert(text);
  else notice.value = { id, text };
};

const renew = async (token, { id, inbox_id: inboxId }) => {
  notice.value = {};
  const { data } = await commentsApi.renewAccess(id, token);
  putInbox(inboxId, data.sources);
  keepFocus(id);
  const renewed = data.sources.find(one => one.id === id);
  if (renewed && loginFor(renewed)) return t('COMMENTS.STILL_REFUSED');
  if (renewed && stateOf(renewed) === 'unread') return t('COMMENTS.NOT_SAID');
  useAlert(t(renewed ? 'COMMENTS.GIVEN' : 'COMMENTS.ERRORS.source_not_found'));
  return '';
};
const { canConnect, connecting, reconnect } = usePageReconnect({
  needed: computed(() => Boolean(page.value?.app) && sources.value.some(loginFor)),
  scopes: buildFacebookLoginScopes({ includeCommentScopes: true }),
  renew,
  explain,
  say,
});
const app = computed(() => Boolean(page.value?.app) && canConnect);
// What stands in the way of every source. The receiver is there with the
// installation's Facebook app and its secret; a login only needs the app.
const note = computed(() => {
  if (!page.value.receiver) return t('COMMENTS.NOTES.NO_RECEIVER');
  return app.value ? '' : t('COMMENTS.NOTES.NO_APP');
});

const busy = computed(() => Boolean(working.value || connecting.value));
const doing = source => {
  if (connecting.value === source.inbox_id) return 'login';
  return working.value?.action === 'check' || working.value?.id === source.id ? working.value.action : '';
};
const begin = (action, source) => {
  if (busy.value) return false;
  notice.value = {};
  if (action) working.value = { action, id: source.id };
  return true;
};

const login = source => {
  if (begin()) reconnect({ ...source, status: loginFor(source) });
};
const check = async source => {
  if (!begin('check', source)) return;
  await load({ fresh: true });
  working.value = null;
  const now = sources.value.find(one => one.id === source.id);
  // A helpdesk that did not answer has said so itself.
  if (!failed.value && now && stateOf(now) === 'unread') say(t('COMMENTS.STILL_UNREAD'), source);
  keepFocus(source.id);
};
const retry = async source => {
  if (!begin('retry', source)) return;
  try {
    const { data } = await commentsApi.subscribe(source.id);
    putSource(data.source);
    if (stateOf(data.source) === 'failed') say(t('COMMENTS.STILL_FAILED'), source);
  } catch (error) {
    say(explain(error), source);
    await load();
  } finally {
    working.value = null;
    keepFocus(source.id);
  }
};

const chooseNoAnswer = async (source, noAnswer) => {
  if (!begin('no_answer', source)) return;
  try {
    const { data } = await commentsApi.setNoAnswer(source.id, noAnswer);
    putSource(data.source);
    useAlert(t(`COMMENTS.NO_ANSWER.SAVED.${data.source.setup.no_answer}`));
  } catch (error) {
    say(explain(error), source);
    await load();
  } finally {
    working.value = null;
    keepFocus(source.id);
  }
};

// The source the wizard was opened for.
let inWizard = null;
const setUp = source => {
  if (!begin()) return;
  inWizard = source.id;
  wizard.value.open(source);
};
const settled = (source, refusal) => {
  putSource(source);
  if (refusal) say(refusal, source);
  else if (source.setup.subscription.status === 'active') useAlert(t('COMMENTS.STARTED'));
  // On the page the source says so itself.
  else if (left && stateOf(source) === 'failed') useAlert(t('COMMENTS.TEXT.failed'));
  keepFocus(source.id);
};

const press = { setup: setUp, login, retry, check };

onMounted(load);
onBeforeUnmount(() => {
  left = true;
});
// The settings frame keeps the page while another one is open: what it shows
// may have changed since.
onActivated(() => loading.value || load());
</script>

<template>
  <SettingsLayout :is-loading="loading && !page && !failed" :loading-message="t('COMMENTS.LOADING')">
    <template #header>
      <BaseSettingsHeader :title="t('COMMENTS.TITLE')" :description="t('COMMENTS.INTRO')" />
    </template>
    <template #body>
      <div ref="root" tabindex="-1" class="flex flex-col gap-4 text-sm text-n-slate-12 outline-none" data-testid="comments-page">
        <div v-if="failed" role="alert" class="flex flex-wrap items-center gap-3 rounded-lg bg-n-ruby-3 px-3 py-2.5 text-n-ruby-11" data-testid="comments-failed">
          {{ failed }}
          <Button type="button" variant="outline" size="sm" class="text-n-slate-12 aria-disabled:opacity-60" :aria-disabled="loading" @click="reload">{{ t('COMMENTS.RELOAD') }}</Button>
        </div>
        <template v-if="page">
          <p v-if="note" class="mb-0 flex items-start gap-2.5 rounded-lg bg-n-slate-3 px-3 py-2.5 leading-5" data-testid="comments-note">
            <span class="i-lucide-info mt-0.5 size-4 shrink-0 text-n-slate-11" aria-hidden="true" />
            {{ note }}
          </p>
          <div v-if="!pages.length" class="flex flex-col items-start gap-2 text-n-slate-11" data-testid="comments-empty">
            <p class="mb-0">{{ t('COMMENTS.EMPTY') }}</p>
            <RouterLink :to="{ name: 'settings_inbox_new', params: { accountId } }" class="font-medium text-n-blue-11 underline">{{ t('PUBLICATIONS.EMPTY.CONNECT') }}</RouterLink>
          </div>
          <section v-for="one in pages" :key="one.id" class="rounded-lg outline outline-1 outline-n-weak" :aria-labelledby="one.nameId">
            <h2 :id="one.nameId" class="m-0 break-words px-4 pt-3.5 text-base font-semibold">{{ one.name }}</h2>
            <ul class="reset-base m-0 list-none divide-y divide-n-weak p-0">
              <CommentSource
                v-for="source in one.sources"
                :key="source.id"
                :source="source"
                :page-name-id="one.nameId"
                :receiver="page.receiver"
                :app="app"
                :ai="page.ai"
                :busy="busy"
                :doing="doing(source)"
                :notice="notice.id === source.id ? notice.text : ''"
                @press="action => press[action](source)"
                @no-answer="choice => chooseNoAnswer(source, choice)"
              />
            </ul>
          </section>
        </template>
      </div>
      <CommentWizard ref="wizard" :ai="page?.ai" :settled="settled" @unsure="load()" @close="keepFocus(inWizard)" />
    </template>
  </SettingsLayout>
</template>
