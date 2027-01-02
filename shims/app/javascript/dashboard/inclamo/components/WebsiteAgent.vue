<script setup>
// What the AI agent page shows an account of a website in place of the connection
// code (capability website-account-agent-connection): what became of its site, why
// the agent answers or is silent and how many articles it has, what is used of the
// month, and who can read them. The helpdesk puts the facts in order
// (Inclamo::WebsiteAgentPage); here they get their words. With the status `off`
// the store app does not serve the account, and nothing is said of the AI.
import { ref, computed } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { buildPortalURL } from 'dashboard/helper/portalHelper';
import InclamoAPI from '../api';
import ArticleNames from './ArticleNames.vue';
import { t } from '../i18n';
import { date, time } from '../format';

const facts = defineModel('facts', { type: Object, required: true });

const TEXTS = 'SETTINGS.AI_AGENT.WEBSITE';
const text = (key, params) => t(`${TEXTS}.${key}`, params);
// English has a text of its own for one.
const counted = (key, count, more = {}) => text(count === 1 ? `${key}_ONE` : key, { count, ...more });
const sentences = (...all) => all.filter(Boolean).join(' ');
const day = moment => date(moment, { year: undefined, month: 'long' });

const busy = ref(false);
const failed = ref(false);
const dialog = ref(null);
// What the dialog asks about: 'open' or 'move'.
const asked = ref('open');

const status = computed(() => facts.value.status);
const off = computed(() => status.value === 'off');
const helpCenter = computed(() => facts.value.help_center);
const site = computed(() => facts.value.site);
const move = computed(() => facts.value.move || {});
const reading = computed(() => move.value.state === 'reading');
// Somebody asked to move the site, and its pages are still to come.
const waiting = computed(() => reading.value || move.value.state === 'late');
// The app takes no wish of an account it does not serve: this one waits until it
// does, and another try would change nothing.
const held = computed(() => off.value && waiting.value);

const moveText = computed(() => {
  const { state, host, leads_to: address, articles, kept, no_room: noRoom } = move.value;
  if (waiting.value) return held.value || !site.value ? '' : text(reading.value ? 'READING' : 'LATE', { site: site.value });
  if (state === 'moved') return text('MOVED', { site: host, address });
  if (state === 'unreadable') return host ? text('UNREADABLE', { site: host }) : '';
  if (state !== 'read') return '';
  return sentences(
    articles > 0 && text('DONE', { count: articles }),
    kept > 0 && text('KEPT', { count: kept }),
    noRoom.length > 0 && text('NOT_FIT', { names: noRoom.join(', ') })
  );
});
const notFound = computed(() => move.value.not_found || []);
const movedEnough = computed(() => {
  const at = facts.value.move_again_at;
  return !at || reading.value || held.value ? '' : text('AGAIN', { date: day(at), time: time(at) });
});

// Whose limit a pause comes from: an app that names none, or one unknown here, gets
// the words for any pause.
const PAUSED = { account: 'PAUSED_ACCOUNT', replies: 'PAUSED_REPLIES', everyone: 'PAUSED_EVERYONE' };
const SILENT = { disconnected: 'DISCONNECTED', no_chat: 'NO_CHAT', in_no_chat: 'IN_NO_CHAT', failing: 'FAILING', starting: 'STARTING' };
const statusText = computed(() => {
  if (status.value === 'paused') return text(PAUSED[facts.value.paused_by] || 'PAUSED', { date: day(facts.value.paused_until) });
  return SILENT[status.value] ? text(SILENT[status.value]) : '';
});

const unpublished = computed(() => {
  const { drafts, changed } = facts.value.articles;
  const parts = [drafts > 0 && counted('DRAFTS', drafts), changed > 0 && counted('CHANGED', changed)].filter(Boolean);
  return parts.length === 2 ? text('DRAFTS_AND_CHANGED', { drafts: parts[0], changed: parts[1] }) : parts[0] || '';
});
const unused = computed(() => {
  const { drafts, changed } = facts.value.articles;
  return unpublished.value && text(drafts + changed === 1 ? 'NOT_USED_ONE' : 'NOT_USED', { what: unpublished.value });
});
const articlesText = computed(() => {
  const { used, left_out: leftOut } = facts.value.articles;
  if (status.value === 'disconnected') return '';
  // Nothing is known of an agent: the articles alone are counted.
  if (!status.value) return sentences(counted('PUBLISHED', used + leftOut.length), unpublished.value && `${unpublished.value}.`);
  // Said of an agent that is silent too, so it says what it can answer from, not that it does.
  if (used > 0) return sentences(text('ANSWERS', { count: used }), unused.value);
  // While the site is read, or could not be, the sentence about that tells what to do.
  const told = moveText.value && ['reading', 'late', 'unreadable'].includes(move.value.state);
  return told && !unused.value ? '' : sentences(text('WRITE'), unused.value);
});

const allowance = computed(() => {
  const { tickets, replies, voice_minutes: voice } = facts.value.allowance || {};
  // Without a website nobody can use the minutes, and none of them are counted.
  const noVoice = !site.value && voice?.used === 0;
  return tickets ? sentences(text('TICKETS', tickets), replies && text('REPLIES', replies), noVoice ? text('VOICE_NO_SITE') : text('VOICE', voice)) : '';
});

const toldOfAgent = computed(() => !off.value && !!(statusText.value || articlesText.value || facts.value.articles.left_out.length > 0 || allowance.value));

const address = computed(() => buildPortalURL(helpCenter.value.portal, helpCenter.value.domain));
const shownAddress = computed(() => address.value.replace(/^https?:\/\//, ''));
const question = computed(() => {
  if (asked.value === 'move') return text('MOVE_QUESTION', { site: site.value });
  return sentences(
    counted('OPEN_QUESTION', helpCenter.value.published, { address: shownAddress.value }),
    waiting.value && site.value && text('OPEN_QUESTION_SITE', { site: site.value })
  );
});
const title = computed(() => (asked.value === 'move' ? text('MOVE', { site: site.value }) : text('OPEN')));
// The name of a site does not fit on the dialog's button.
const yes = computed(() => text(asked.value === 'move' ? 'MOVE_YES' : 'OPEN'));

const act = async request => {
  busy.value = true;
  failed.value = false;
  try {
    const { data } = await request();
    facts.value = data;
  } catch {
    failed.value = true;
  } finally {
    dialog.value?.close();
    busy.value = false;
  }
};
const moveSite = () => act(() => InclamoAPI.moveSite());
const openHelpCenter = open => act(() => InclamoAPI.openHelpCenter(open));
const connectAgain = () => act(() => InclamoAPI.connectWebsiteAgent());

const ask = about => {
  asked.value = about;
  dialog.value.open();
};
// Into an open help center the pages would be public at once.
const askToMove = () => (helpCenter.value.open ? ask('move') : moveSite());
const turn = event => {
  // The switch shows what the helpdesk says, not the click.
  event.target.checked = helpCenter.value.open;
  if (helpCenter.value.open) openHelpCenter(false);
  else ask('open');
};
const confirm = () => (asked.value === 'move' ? moveSite() : openHelpCenter(true));
</script>

<template>
  <section class="flex flex-col gap-5" data-testid="inclamo-website-agent" :data-status="status || ''" :data-move="move.state || ''">
    <p v-if="failed" role="alert" class="p-2 rounded-md bg-n-ruby-3 text-n-ruby-11" data-testid="inclamo-website-failed">{{ text('FAILED') }}</p>

    <div v-if="moveText || movedEnough || (site && !held)" class="flex flex-col gap-2" data-testid="inclamo-website-site">
      <p v-if="moveText" data-testid="inclamo-website-move">{{ moveText }}</p>
      <ArticleNames v-if="notFound.length > 0" :text-key="`${TEXTS}.NOT_FOUND`" :articles="notFound" data-testid="inclamo-website-not-found" />
      <p v-if="movedEnough" class="text-n-slate-11" data-testid="inclamo-website-again">{{ movedEnough }}</p>
      <div v-if="site && !reading && !held">
        <button
          type="button"
          class="rounded-lg bg-n-brand px-3 py-1.5 font-medium text-white break-words disabled:opacity-50"
          :disabled="busy || !!movedEnough"
          data-testid="inclamo-website-move-button"
          @click="askToMove"
        >
          {{ text('MOVE', { site }) }}
        </button>
      </div>
    </div>

    <div v-if="toldOfAgent" class="flex flex-col gap-2" data-testid="inclamo-website-status">
      <p v-if="statusText" class="font-medium" data-testid="inclamo-website-why">{{ statusText }}</p>
      <div v-if="status === 'disconnected'">
        <button
          type="button"
          class="rounded-lg bg-n-brand px-3 py-1.5 font-medium text-white disabled:opacity-50"
          :disabled="busy"
          data-testid="inclamo-website-connect-again"
          @click="connectAgain"
        >
          {{ text('CONNECT_AGAIN') }}
        </button>
      </div>
      <p v-if="articlesText" data-testid="inclamo-website-articles">{{ articlesText }}</p>
      <ArticleNames v-if="facts.articles.left_out.length > 0" :text-key="`${TEXTS}.NO_ROOM`" :articles="facts.articles.left_out" data-testid="inclamo-website-no-room" />
      <p v-if="allowance" class="text-n-slate-11" data-testid="inclamo-website-allowance">{{ allowance }}</p>
    </div>

    <div class="flex flex-col gap-2" data-testid="inclamo-website-help-center" :data-open="String(helpCenter.open)">
      <p v-if="!helpCenter.open && !off" data-testid="inclamo-website-closed">{{ text('CLOSED') }}</p>
      <label class="flex items-center gap-2 font-medium">
        <input type="checkbox" role="switch" :checked="helpCenter.open" :aria-checked="String(helpCenter.open)" :disabled="busy" data-testid="inclamo-website-open" @change="turn" />
        <span>{{ text('OPEN_SWITCH') }}</span>
      </label>
      <a v-if="helpCenter.open" :href="address" target="_blank" rel="noopener noreferrer" class="text-n-blue-text underline break-all" data-testid="inclamo-website-address">{{ shownAddress }}</a>
      <div>
        <RouterLink
          :to="{ name: 'portals_articles_index', params: { portalSlug: helpCenter.portal, locale: helpCenter.locale } }"
          class="inline-block rounded-lg border border-n-weak px-3 py-1.5 font-medium"
          data-testid="inclamo-website-edit"
        >
          {{ text('EDIT') }}
        </RouterLink>
      </div>
    </div>

    <Dialog ref="dialog" :title="title" :confirm-button-label="yes" :cancel-button-label="t('SETTINGS.AI_AGENT.CHANGE.CONFIRM_NO')" :is-loading="busy" @confirm="confirm">
      <p class="text-sm text-n-slate-12 break-words" data-testid="inclamo-website-question">{{ question }}</p>
    </Dialog>
  </section>
</template>
