<script setup>
// The orders section of a conversation on a marketplace, in place of the
// store's (OrdersSection): which marketplace it is, and the order or product
// the dialog is about, as the panel's answer names them; and, when it is time,
// that the shop's key ends or is refused there. It asks for nothing by
// itself, and offers no order of the store and no order action: the
// marketplace's orders are handled in its own cabinet.
import { computed } from 'vue';
import MarketplaceAuthors from './MarketplaceAuthors.vue';
import { counterpartText, keyNotice, requestTitle, subjectLink, subjectText } from '../marketplaces';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
  // { platform, title, counterpart, subject: { type, id, title, url } | null,
  //   key_ends_in_days?, key_refused? }, and where the marketplace does not say on
  // whose side an author is: { connection_id, authors: [{ message_id, name, shop }] }
  marketplace: { type: Object, required: true },
  administrator: { type: Boolean, default: false },
});
defineEmits(['changed']);

const link = computed(() => subjectLink(props.marketplace.subject));
// Where the marketplace's own people write, the buyer sees nothing of the
// dialog, so an answer meant for the buyer does not belong in it.
const stranger = computed(() => ['platform_operator', 'platform_support'].includes(props.marketplace.counterpart));
const notice = computed(() => keyNotice(props.marketplace));
</script>

<template>
  <div
    class="inclamo-ref reference-orders flex flex-col items-start gap-2 text-n-slate-12"
    data-testid="inclamo-marketplace-section"
    :data-platform="marketplace.platform"
    :data-conversation-id="conversationId"
  >
    <p
      v-if="notice"
      class="mb-0 max-w-full break-words rounded-lg px-3 py-2 leading-5"
      :class="marketplace.key_refused ? 'bg-n-ruby-3 text-n-ruby-11' : 'bg-n-amber-3'"
      data-testid="inclamo-marketplace-key"
    >
      {{ notice }}
    </p>
    <a v-if="link" :href="link" target="_blank" rel="noopener noreferrer" class="max-w-full break-words text-n-blue-11 underline" data-testid="inclamo-marketplace-subject">
      {{ subjectText(marketplace) }}
      <span class="i-lucide-external-link inline-block size-3.5 align-text-bottom" aria-hidden="true" />
    </a>
    <p v-else class="mb-0 max-w-full break-words" data-testid="inclamo-marketplace-subject">{{ subjectText(marketplace) }}</p>
    <p v-if="requestTitle(marketplace)" class="mb-0 max-w-full break-words" data-testid="inclamo-marketplace-request">{{ requestTitle(marketplace) }}</p>
    <p v-if="stranger" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-marketplace-counterpart">{{ counterpartText(marketplace) }}</p>
    <MarketplaceAuthors
      v-if="marketplace.authors?.length"
      :connection-id="marketplace.connection_id"
      :authors="marketplace.authors"
      :administrator="administrator"
      @changed="$emit('changed')"
    />
  </div>
</template>
