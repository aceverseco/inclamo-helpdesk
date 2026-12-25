<script setup>
import { ref, reactive, computed } from 'vue';
import ActionDialog from './ActionDialog.vue';
import { t } from '../i18n';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
  order: { type: Object, required: true },
  // A replacement of this order that is still open: the dialog shows it and sends it again.
  openAttempt: { type: Object, default: null },
});
const emit = defineEmits(['done']);

const frame = ref(null);
const quantities = reactive({});

// What the order still holds: a refunded or removed unit is no longer the customer's.
const held = item => Number(item.current_quantity ?? item.quantity);
const items = computed(() => (props.order.items || []).filter(item => held(item) > 0));

// Starts from every item the order holds; the agent can only take away.
const reset = () => {
  const asked = props.openAttempt?.again.params.items || [];
  Object.keys(quantities).forEach(key => delete quantities[key]);
  items.value.forEach(item => {
    quantities[item.id] = asked.length ? asked.find(({ line_item_id: id }) => id === item.id)?.quantity || 0 : held(item);
  });
};
const kept = computed(() =>
  items.value
    .map(item => ({ line_item_id: item.id, quantity: Math.min(Math.max(Number(quantities[item.id]) || 0, 0), held(item)) }))
    .filter(item => item.quantity > 0)
);
const build = () => ({ action_name: 'replacement', order_id: props.order.id, params: { items: kept.value } });

defineExpose({ open: () => frame.value.open(props.openAttempt) });
</script>

<template>
  <ActionDialog
    ref="frame"
    :conversation-id="conversationId"
    :title="t('DIALOG.REPLACEMENT.TITLE', { number: order.number })"
    :confirm-label="t('DIALOG.REPLACEMENT.CONFIRM')"
    :can-confirm="kept.length > 0"
    :build="build"
    :about="order"
    @opened="reset"
    @done="record => emit('done', record)"
  >
    <p data-testid="inclamo-replacement-intro">{{ t('DIALOG.REPLACEMENT.INTRO') }}</p>
    <label v-for="item in items" :key="item.id" class="flex items-center justify-between gap-2">
      <span class="truncate">{{ item.title }}</span>
      <input
        v-model="quantities[item.id]"
        type="number"
        min="0"
        :max="held(item)"
        class="w-16 rounded-[var(--inclamo-control-radius,0.375rem)] border border-n-weak bg-n-alpha-black2 px-2 py-1"
        :data-testid="`inclamo-replacement-quantity-${item.id}`"
      />
    </label>
    <p v-if="kept.length === 0" class="text-n-ruby-11">{{ t('DIALOG.REPLACEMENT.NONE') }}</p>
  </ActionDialog>
</template>
