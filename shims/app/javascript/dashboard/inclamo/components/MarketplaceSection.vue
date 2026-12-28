<script setup>
// The orders section of a conversation on a marketplace, in place of the
// store's (OrdersSection): which marketplace it is, and the order or product
// the dialog is about, as the panel's answer names them. It asks for nothing by
// itself, and offers no order of the store and no order action: the
// marketplace's orders are handled in its own cabinet.
import { computed } from 'vue';
import { subjectLink, subjectText } from '../marketplaces';
import { t } from '../i18n';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
  // { platform, title, counterpart, subject: { type, id, title, url } | null }
  marketplace: { type: Object, required: true },
});

const link = computed(() => subjectLink(props.marketplace.subject));
// Where the marketplace's own people write, the buyer sees nothing of the
// dialog, so an answer meant for the buyer does not belong in it.
const stranger = computed(() => ['platform_operator', 'platform_support'].find(side => side === props.marketplace.counterpart));
</script>

<template>
  <div
    class="inclamo-ref reference-orders flex flex-col items-start gap-2 text-n-slate-12"
    data-testid="inclamo-marketplace-section"
    :data-platform="marketplace.platform"
    :data-conversation-id="conversationId"
  >
    <a v-if="link" :href="link" target="_blank" rel="noopener noreferrer" class="max-w-full break-words text-n-blue-11 underline" data-testid="inclamo-marketplace-subject">
      {{ subjectText(marketplace) }}
      <span class="i-lucide-external-link inline-block size-3.5 align-text-bottom" aria-hidden="true" />
    </a>
    <p v-else class="mb-0 max-w-full break-words" data-testid="inclamo-marketplace-subject">{{ subjectText(marketplace) }}</p>
    <p v-if="stranger" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-marketplace-counterpart">{{ t(`MARKETPLACES.COUNTERPART.${stranger}`) }}</p>
  </div>
</template>
