<script setup>
import { computed, markRaw, ref, shallowRef } from 'vue';
import { useStore } from 'vuex';
import { useRouter } from 'vue-router';
import { useI18n } from 'vue-i18n';
import { PERSONA_ATTRIBUTE, personaOf, selectStarter } from './starters';
import { voiceWords } from './voiceWords';

const store = useStore();
const router = useRouter();
const { t, locale } = useI18n();
const config = computed(() => {
  const value = window.chatwootWebChannel.inclamoWidget;
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value
    : {};
});
// Only usable entries are shown; anything else leaves the native home screen.
const usable = (list, fields) =>
  (Array.isArray(list) ? list : []).filter(
    entry =>
      entry &&
      typeof entry === 'object' &&
      entry.enabled === true &&
      fields.every(field => typeof entry[field] === 'string' && entry[field])
  );
// At most three, as the helpdesk serves them; the editor's preview shows its
// draft the same way.
const starters = computed(() =>
  usable(config.value.starters, ['id', 'label', 'message']).slice(0, 3)
);
const links = computed(() =>
  usable(config.value.links, ['id', 'label', 'url'])
);
// The helpdesk sets `voice` only while someone can answer the call
// (Inclamo::WebsiteWidget::Voice). The panel, the media client and the orb
// are a chunk of their own, fetched on the first press and not before.
const voice = computed(() => config.value.voice === true);
const voiceText = computed(() => voiceWords(locale?.value));
const voicePanel = shallowRef(null);
const voiceOpen = ref(false);
const voiceLoading = ref(false);
const voiceFailed = ref(false);
async function talk() {
  if (voiceLoading.value || voiceOpen.value) return;
  if (window.inclamoWidgetPreview) {
    window.dispatchEvent(new CustomEvent('inclamo-preview-voice'));
    return;
  }
  voiceFailed.value = false;
  voiceLoading.value = true;
  try {
    if (!voicePanel.value)
      voicePanel.value = markRaw((await import('./VoicePanel.vue')).default);
    voiceOpen.value = true;
  } catch {
    voiceFailed.value = true;
  } finally {
    voiceLoading.value = false;
  }
}
const pending = ref(false);
const error = ref(false);
async function start(entry) {
  if (pending.value) return;
  error.value = false;
  const existing =
    store.getters['conversationAttributes/getConversationParams'];
  if (
    existing.status === 'resolved' &&
    !window.chatwootWebChannel.allowMessagesAfterResolved
  ) {
    await router.push({ name: 'messages' });
    return;
  }
  // A starter's persona opens a new conversation only: the conversation is
  // created with it as an attribute, which the AI service reads on the first
  // message. A conversation that exists gets nothing.
  const persona = personaOf(entry);
  if (!existing.id && window.chatwootWebChannel.preChatFormEnabled) {
    selectStarter(entry.message, persona);
    await router.push({ name: 'prechat-form' });
    return;
  }
  pending.value = true;
  try {
    const sent = existing.id
      ? await store.dispatch('conversation/sendMessage', {
          content: entry.message,
        })
      : await store.dispatch('conversation/createConversation', {
          message: entry.message,
          ...(persona && {
            customAttributes: { [PERSONA_ATTRIBUTE]: persona },
          }),
        });
    if (sent === false) {
      error.value = true;
      return;
    }
    await router.push({ name: 'messages' });
  } catch {
    error.value = true;
  } finally {
    pending.value = false;
  }
}
function openLink(entry) {
  if (window.inclamoWidgetPreview) {
    window.dispatchEvent(
      new CustomEvent('inclamo-preview-link', { detail: entry })
    );
    return;
  }
  if (entry.kind === 'article') {
    const url = new URL(entry.url, window.location.origin);
    url.searchParams.set('show_plain_layout', 'true');
    router.push({ name: 'article-viewer', query: { link: url.href } });
  } else {
    const url = new URL(entry.url);
    if (url.protocol === 'https:')
      window.open(url.href, '_blank', 'noopener,noreferrer');
  }
}
</script>

<!-- eslint-disable-next-line vue/no-root-v-if -->
<template>
  <div
    v-if="starters.length || links.length || voice"
    class="inclamo-home-actions"
  >
    <component
      :is="voicePanel"
      v-if="voice && voiceOpen"
      @close="voiceOpen = false"
    />
    <button
      v-else-if="voice"
      type="button"
      class="inclamo-voice-button"
      :disabled="voiceLoading"
      @click="talk"
    >
      <span>{{ voiceText.TALK }}</span>
      <span aria-hidden="true" class="voice-mark" />
    </button>
    <p v-if="voiceFailed" role="alert" class="text-sm text-n-ruby-10">
      {{ voiceText.UNAVAILABLE }}
    </p>
    <button
      v-for="entry in starters"
      :key="entry.id"
      type="button"
      :disabled="pending"
      @click="start(entry)"
    >
      <span>{{ entry.label }}</span>
      <span aria-hidden="true" class="starter-arrow" />
    </button>
    <p v-if="error" role="alert" class="text-sm text-n-ruby-10">
      {{ t('COMPONENTS.MESSAGE_BUBBLE.ERROR_MESSAGE') }}
    </p>
    <button
      v-for="entry in links"
      :key="entry.id"
      type="button"
      class="inclamo-help-link"
      @click="openLink(entry)"
    >
      <span>{{ entry.label }}</span>
      <span aria-hidden="true" class="link-arrow" />
    </button>
  </div>
</template>

<style scoped>
.starter-arrow::after {
  content: '\2192';
}
.link-arrow::after {
  content: '\2197';
}
.voice-mark {
  width: 10px;
  height: 10px;
  border-radius: 50%;
  background: var(--widget-color, #1f93ff);
  box-shadow: 0 0 0 4px
    color-mix(in srgb, var(--widget-color, #1f93ff) 22%, transparent);
}
.inclamo-home-actions {
  display: grid;
  gap: 8px;
}
button {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  border: 1px solid
    color-mix(in srgb, var(--widget-color, #1f93ff) 28%, transparent);
  border-radius: 12px;
  padding: 12px 14px;
  background: color-mix(in srgb, var(--widget-color, #1f93ff) 7%, transparent);
  text-align: start;
  font-size: 14px;
  color: inherit;
  overflow-wrap: anywhere;
}
button:hover {
  background: color-mix(in srgb, var(--widget-color, #1f93ff) 15%, transparent);
}
button:focus-visible {
  outline: 2px solid var(--widget-color, #1f93ff);
  outline-offset: 2px;
}
button:disabled {
  opacity: 0.6;
  cursor: wait;
}
.inclamo-help-link {
  background: transparent;
  border-color: transparent;
  text-decoration: underline;
  text-underline-offset: 3px;
}
</style>
