<script setup>
// The orders section of a TikTok Shop conversation, in place of the store's
// (OrdersSection): the buyer's TikTok Shop orders, read only, the order of
// the buyer's newest order card with its tracking, and the product and order
// cards the team sends. No order of the store and no order action is offered
// here: TikTok Shop's orders are handled in TikTok Shop.
import { ref, computed, watch } from 'vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import TiktokShopOrder from './TiktokShopOrder.vue';
import TiktokShopProductDialog from './TiktokShopProductDialog.vue';
import { tiktokShopApi } from '../tiktokShop';
import { t, has } from '../i18n';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
});

const panel = ref(null);
const loading = ref(false);
const failed = ref(false);
// Order id => { loading } | { failed } | { order }, for the orders whose tracking is open.
const details = ref({});
const sendingOrder = ref('');
const notice = ref('');
const problem = ref('');
const productDialog = ref(null);
let asked = 0;

const state = computed(() => panel.value?.state);
const orders = computed(() => panel.value?.orders || []);
const cardOrder = computed(() => panel.value?.card_order || null);

// Only the answer for the conversation on screen, and for the latest read, is shown.
const load = async () => {
  asked += 1;
  const ticket = asked;
  loading.value = panel.value === null;
  failed.value = false;
  try {
    const { data } = await tiktokShopApi.panel(props.conversationId);
    if (ticket === asked) panel.value = data;
  } catch {
    if (ticket === asked) failed.value = true;
  } finally {
    if (ticket === asked) loading.value = false;
  }
};

watch(
  () => props.conversationId,
  () => {
    panel.value = null;
    details.value = {};
    notice.value = '';
    problem.value = '';
    load();
  },
  { immediate: true }
);

const toggle = async order => {
  const { id } = order;
  if (details.value[id]) {
    const rest = { ...details.value };
    delete rest[id];
    details.value = rest;
    return;
  }
  const conversationId = props.conversationId;
  details.value = { ...details.value, [id]: { loading: true } };
  let detail;
  try {
    const { data } = await tiktokShopApi.order(conversationId, id);
    detail = { order: data.order };
  } catch {
    detail = { failed: true };
  }
  if (conversationId === props.conversationId && details.value[id]) details.value = { ...details.value, [id]: detail };
};

const explain = error => {
  const code = error?.response?.data?.error;
  return code && has(`TIKTOK_SHOP.PANEL.ERRORS.${code}`) ? t(`TIKTOK_SHOP.PANEL.ERRORS.${code}`) : t('TIKTOK_SHOP.PANEL.ERRORS.other');
};

const sendOrderCard = async order => {
  if (sendingOrder.value) return;
  const conversationId = props.conversationId;
  sendingOrder.value = order.id;
  notice.value = '';
  problem.value = '';
  try {
    await tiktokShopApi.sendCard(conversationId, { type: 'order', order_id: order.id });
    if (conversationId === props.conversationId) notice.value = t('TIKTOK_SHOP.PANEL.ORDER_CARD_SENT');
  } catch (error) {
    if (conversationId === props.conversationId) problem.value = explain(error);
  } finally {
    sendingOrder.value = '';
  }
};

const productSent = () => {
  problem.value = '';
  notice.value = t('TIKTOK_SHOP.PRODUCTS.SENT');
};
</script>

<template>
  <div class="inclamo-ref flex flex-col gap-2 text-n-slate-12" data-testid="inclamo-tiktok-shop-section" :data-state="loading ? 'loading' : failed ? 'failed' : state">
    <div v-if="loading" class="flex items-center justify-center gap-2 p-4">
      <Spinner :size="24" class="text-n-brand" />
      <span class="sr-only">{{ t('TIKTOK_SHOP.PANEL.LOADING') }}</span>
    </div>

    <div v-else-if="failed || state === 'unavailable'" class="flex flex-col items-start gap-2" data-testid="inclamo-tiktok-shop-unavailable">
      <p>{{ t('TIKTOK_SHOP.PANEL.UNAVAILABLE') }}</p>
      <button type="button" class="text-n-blue-text" data-testid="inclamo-tiktok-shop-retry" @click="load">{{ t('TIKTOK_SHOP.PANEL.RETRY') }}</button>
    </div>

    <p v-else-if="state === 'not_connected'" data-testid="inclamo-tiktok-shop-not-connected">{{ t('TIKTOK_SHOP.PANEL.NOT_CONNECTED') }}</p>

    <template v-else-if="panel">
      <p class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-read-only">{{ t('TIKTOK_SHOP.PANEL.READ_ONLY') }}</p>
      <div class="flex flex-wrap gap-2">
        <button type="button" class="rounded-md border border-n-weak px-3 py-1 text-xs" data-testid="inclamo-tiktok-shop-product-open" @click="productDialog.open()">
          {{ t('TIKTOK_SHOP.PRODUCTS.OPEN') }}
        </button>
        <button type="button" class="text-xs text-n-blue-text" data-testid="inclamo-tiktok-shop-refresh" @click="load">{{ t('TIKTOK_SHOP.PANEL.REFRESH') }}</button>
      </div>
      <p v-if="notice" role="status" class="text-xs text-n-teal-11" data-testid="inclamo-tiktok-shop-notice">{{ notice }}</p>
      <p v-if="problem" role="alert" class="text-xs text-n-ruby-11" data-testid="inclamo-tiktok-shop-problem">{{ problem }}</p>

      <section v-if="cardOrder" class="flex flex-col gap-1" data-testid="inclamo-tiktok-shop-card-order">
        <h5 class="text-xs font-medium text-n-slate-11">{{ t('TIKTOK_SHOP.PANEL.CARD_ORDER') }}</h5>
        <TiktokShopOrder :order="cardOrder" open :sending="sendingOrder === cardOrder.id" @send-card="sendOrderCard" />
      </section>

      <section class="flex flex-col gap-1" data-testid="inclamo-tiktok-shop-orders">
        <h5 class="text-xs font-medium text-n-slate-11">{{ t('TIKTOK_SHOP.PANEL.ORDERS') }}</h5>
        <p v-if="state === 'no_buyer'" class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-no-buyer">{{ t('TIKTOK_SHOP.PANEL.NO_BUYER') }}</p>
        <p v-else-if="!orders.length" class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-no-orders">{{ t('TIKTOK_SHOP.PANEL.NO_ORDERS') }}</p>
        <TiktokShopOrder
          v-for="order in orders"
          :key="order.id"
          :order="order"
          :detail="details[order.id] || null"
          :sending="sendingOrder === order.id"
          @toggle="toggle"
          @send-card="sendOrderCard"
        />
      </section>

      <TiktokShopProductDialog ref="productDialog" :conversation-id="conversationId" @sent="productSent" />
    </template>
  </div>
</template>
