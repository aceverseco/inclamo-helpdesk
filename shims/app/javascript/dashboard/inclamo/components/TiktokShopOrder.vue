<script setup>
// One TikTok Shop order of the buyer, read only: its status, total, items,
// packages, its cancellation, return and refund requests (null when TikTok
// did not answer for them) and, opened, its tracking.
// The only thing the team can do with it here is send its order card.
import { computed } from 'vue';
import { t, has } from '../i18n';
import { money, date, dateTime } from '../format';

const props = defineProps({
  order: { type: Object, required: true },
  // { loading } | { failed } | { order } once its tracking was asked for; null when closed.
  detail: { type: Object, default: null },
  // Whether the tracking is shown without asking (an order read with it).
  open: { type: Boolean, default: false },
  sending: { type: Boolean, default: false },
});
defineEmits(['toggle', 'send-card']);

// TikTok's own word when the helpdesk has none for it.
const words = (group, value) => (value && has(`TIKTOK_SHOP.PANEL.${group}.${value}`) ? t(`TIKTOK_SHOP.PANEL.${group}.${value}`) : value || '');
const afterSale = request => [words('AFTER_SALES.TYPE', request.type), words('AFTER_SALES.STATUS', request.status)].filter(Boolean).join(' · ');
const tracking = computed(() => (props.open ? props.order.tracking : props.detail?.order?.tracking) || null);
const shown = computed(() => props.open || Boolean(props.detail));
</script>

<template>
  <div class="flex flex-col gap-1 rounded-md border border-n-weak p-2 text-xs" data-testid="inclamo-tiktok-shop-order" :data-order-id="order.id">
    <div class="flex items-center justify-between gap-2">
      <span class="font-medium text-n-slate-12">{{ t('TIKTOK_SHOP.PANEL.ORDER', { id: order.id }) }}</span>
      <span class="shrink-0 text-n-slate-11" data-testid="inclamo-tiktok-shop-order-status">{{ words('STATUS', order.status) }}</span>
    </div>
    <div class="flex flex-wrap gap-x-2 text-n-slate-11">
      <span>{{ date(order.created_at) }}</span>
      <span v-if="order.total?.amount">{{ t('TIKTOK_SHOP.PANEL.TOTAL', { total: money(order.total.amount, order.total.currency) }) }}</span>
    </div>
    <ul class="flex flex-col">
      <li v-for="item in order.items" :key="`${item.product_id}-${item.sku_id}`">{{ item.quantity }} × {{ item.title }}</li>
    </ul>
    <ul v-if="order.packages?.length" class="flex flex-col gap-0.5" data-testid="inclamo-tiktok-shop-packages">
      <li v-for="item in order.packages" :key="item.id" data-testid="inclamo-tiktok-shop-package">
        <span>{{ t('TIKTOK_SHOP.PANEL.PACKAGE', { id: item.id }) }}</span>
        <span v-if="item.status"> · {{ words('PACKAGE_STATUS', item.status) }}</span>
        <span v-if="item.carrier"> · {{ item.carrier }}</span>
        <span v-if="item.tracking_number"> · {{ t('TIKTOK_SHOP.PANEL.TRACKING_NUMBER', { number: item.tracking_number }) }}</span>
      </li>
    </ul>
    <p v-for="(request, index) in order.after_sales || []" :key="request.id || index" class="text-n-amber-11" data-testid="inclamo-tiktok-shop-after-sale">
      {{ afterSale(request) }}
    </p>
    <p v-if="order.after_sales === null" class="text-n-slate-11" data-testid="inclamo-tiktok-shop-after-sales-unavailable">
      {{ t('TIKTOK_SHOP.PANEL.AFTER_SALES_UNAVAILABLE') }}
    </p>
    <div v-if="shown" class="flex flex-col gap-0.5 border-t border-n-weak pt-1" data-testid="inclamo-tiktok-shop-tracking">
      <p v-if="detail?.loading" class="text-n-slate-11">{{ t('TIKTOK_SHOP.PANEL.TRACKING_LOADING') }}</p>
      <p v-else-if="detail?.failed" class="text-n-ruby-11">{{ t('TIKTOK_SHOP.PANEL.TRACKING_FAILED') }}</p>
      <p v-else-if="tracking && !tracking.length" class="text-n-slate-11">{{ t('TIKTOK_SHOP.PANEL.NO_TRACKING') }}</p>
      <ol v-else-if="tracking" class="flex flex-col gap-0.5">
        <li v-for="(event, index) in tracking" :key="index" data-testid="inclamo-tiktok-shop-tracking-event">
          <span class="text-n-slate-11">{{ dateTime(event.time) }}</span>
          {{ event.description }}
        </li>
      </ol>
    </div>
    <div class="flex flex-wrap gap-3">
      <button v-if="!open" type="button" class="text-n-blue-text" data-testid="inclamo-tiktok-shop-tracking-toggle" @click="$emit('toggle', order)">
        {{ detail ? t('TIKTOK_SHOP.PANEL.HIDE_TRACKING') : t('TIKTOK_SHOP.PANEL.SHOW_TRACKING') }}
      </button>
      <button type="button" class="text-n-blue-text disabled:opacity-50" :disabled="sending" data-testid="inclamo-tiktok-shop-send-order-card" @click="$emit('send-card', order)">
        {{ t('TIKTOK_SHOP.PANEL.SEND_ORDER_CARD') }}
      </button>
    </div>
  </div>
</template>
