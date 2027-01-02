<script setup>
// One question or review with all that stands under it, and the public answer
// being written. What an answer means stays in view beside the field, and is said
// once more before it leaves; the text stays until the helpdesk has it. Text and
// attempt are the page's (usePublicAnswers): this goes with the entry that is open.
import { computed, nextTick, ref } from 'vue';
import { Button } from '../ui/button';
import ConfirmDialog from '../comments/threads/ConfirmDialog.vue';
import PublicTextItem from './PublicTextItem.vue';
import { notAnswerable, titleOf } from './publicTexts';
import { t } from '../i18n';

const props = defineProps({
  entry: { type: Object, required: true },
  text: { type: String, default: '' },
  // The last press of the button: { sending, problem }.
  attempt: { type: Object, default: null },
  // The entry is no longer this member's: it stays only to be read.
  gone: { type: Boolean, default: false },
  // Not an event: its end is waited for. publish(entry, text)
  publish: { type: Function, required: true },
});
const emit = defineEmits(['write', 'back']);

const NOTES_ID = 'inclamo-public-answer-notes';
const field = ref(null);
const texts = ref(null);
const dialog = ref(null);
const sending = computed(() => Boolean(props.attempt?.sending));
const problem = computed(() => props.attempt?.problem || '');
const platform = computed(() => props.entry.shop.title);
const title = computed(() => titleOf(props.entry));
// While the person's own answer is under way the helpdesk calls it unconfirmed, as it
// is for everybody else: here it is said to be under way.
const barrier = computed(() => (props.gone || sending.value ? '' : notAnswerable(props.entry)));
const notice = computed(() => t('PUBLIC_TEXTS.ANSWER.NOTICE', { platform: platform.value, title: title.value }));
const ready = computed(() => Boolean(props.text.trim()) && !sending.value);

const send = async () => {
  if (!ready.value) return;
  // What was on screen when the button was pressed: more may come in behind
  // the question.
  const { entry, text } = props;
  if (!(await dialog.value.ask()) || sending.value) return;
  await props.publish(entry, text.trim());
  await nextTick();
  if (document.activeElement === document.body) (field.value || texts.value)?.focus();
};
</script>

<template>
  <div class="flex h-full min-h-0 flex-col" data-testid="public-detail" :data-entry="entry.id">
    <header class="flex shrink-0 items-center gap-3 border-b border-n-weak px-4 py-3 lg:px-5">
      <Button type="button" variant="ghost" size="icon-sm" class="lg:hidden" :title="t('PUBLIC_TEXTS.BACK')" :aria-label="t('PUBLIC_TEXTS.BACK')" data-testid="public-back" @click="emit('back')">
        <span class="i-lucide-arrow-left size-4 rtl:rotate-180" aria-hidden="true" />
      </Button>
      <div class="flex min-w-0 flex-1 flex-col gap-0.5">
        <h2 class="m-0 truncate text-base font-semibold leading-5" data-testid="public-title">
          <a v-if="entry.subject?.url" :href="entry.subject.url" target="_blank" rel="noopener noreferrer nofollow" class="text-n-slate-12 hover:underline">{{ title }}</a>
          <template v-else>{{ title }}</template>
        </h2>
        <span class="truncate text-xs text-n-slate-11">{{ t(`PUBLIC_TEXTS.KINDS.${entry.kind}`) }} · {{ entry.shop.name }} · {{ platform }}</span>
      </div>
      <span v-if="entry.waits" class="shrink-0 rounded bg-n-blue-3 px-1.5 py-0.5 text-xs font-medium text-n-blue-11" data-testid="public-detail-waits">{{ t('PUBLIC_TEXTS.WAITING') }}</span>
    </header>

    <div class="min-h-0 flex-1 overflow-y-auto px-4 py-4 lg:px-5">
      <ul ref="texts" tabindex="-1" class="reset-base m-0 flex list-none flex-col gap-2 p-0 outline-none">
        <PublicTextItem v-for="item in entry.texts" :key="item.id" :item="item" :platform="platform" />
      </ul>
    </div>

    <footer class="flex shrink-0 flex-col gap-2 border-t border-n-weak px-4 py-3 max-md:pb-20 lg:px-5">
      <p v-if="gone" role="status" class="mb-0 text-n-slate-11">{{ t('PUBLIC_TEXTS.GONE') }}</p>
      <!-- What was answered to the last press stays in view, also where the field went. -->
      <p v-if="problem && problem !== barrier" role="alert" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="public-problem">{{ problem }}</p>
      <p v-if="barrier" role="status" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="public-not-answerable" :data-problem="entry.answer.problem">{{ barrier }}</p>
      <template v-else-if="!gone">
        <div :id="NOTES_ID" class="flex flex-col gap-1 text-xs leading-5 text-n-slate-11">
          <p class="mb-0" data-testid="public-notice">{{ notice }}</p>
          <p class="mb-0" data-testid="public-reminder">{{ t('PUBLIC_TEXTS.ANSWER.REMINDER', { platform }) }}</p>
        </div>
        <textarea
          ref="field"
          rows="3"
          class="!mb-0 !h-auto resize-none"
          :value="text"
          :readonly="sending"
          :placeholder="t('PUBLIC_TEXTS.ANSWER.PLACEHOLDER')"
          :aria-label="t('PUBLIC_TEXTS.ANSWER.LABEL')"
          :aria-describedby="NOTES_ID"
          data-testid="public-answer"
          @input="emit('write', $event.target.value)"
        />
        <!-- On a phone the button of the menu lies over the lower corner. -->
        <div class="flex items-center justify-end max-md:ps-16">
          <Button type="button" class="aria-disabled:opacity-50" :aria-disabled="!ready" data-testid="public-publish" @click="send">
            {{ t(`PUBLIC_TEXTS.ANSWER.${sending ? 'PUBLISHING' : 'PUBLISH'}`) }}
          </Button>
        </div>
      </template>
    </footer>

    <ConfirmDialog
      ref="dialog"
      :title="t('PUBLIC_TEXTS.ANSWER.CONFIRM')"
      :text="notice"
      :quote="text"
      :yes="t('PUBLIC_TEXTS.ANSWER.PUBLISH')"
      :no="t('PUBLIC_TEXTS.ANSWER.NO')"
    />
  </div>
</template>
