<script setup>
// "Send a product card" in a TikTok Shop conversation: the shop's products
// live on TikTok, searched by title or SKU, with TikTok's price and stock.
// Picking one sends TikTok's product card to the buyer: TikTok's chat takes
// no links, so nothing is put into the reply.
import { ref, watch, onBeforeUnmount } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { tiktokShopApi } from '../tiktokShop';
import { t, has } from '../i18n';
import { money } from '../format';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
});
const emit = defineEmits(['sent']);

const DELAY = 300;
const dialog = ref(null);
const query = ref('');
const products = ref([]);
const busy = ref(false);
const searched = ref(false);
const problem = ref('');
const sending = ref('');
let timer = null;
let asked = 0;

const search = async () => {
  clearTimeout(timer);
  asked += 1;
  const ticket = asked;
  busy.value = true;
  problem.value = '';
  try {
    const { data } = await tiktokShopApi.products(props.conversationId, query.value.trim());
    if (ticket !== asked) return;
    products.value = data.products || [];
    searched.value = true;
  } catch {
    if (ticket === asked) problem.value = t('TIKTOK_SHOP.PRODUCTS.UNAVAILABLE');
  } finally {
    if (ticket === asked) busy.value = false;
  }
};

watch(query, () => {
  clearTimeout(timer);
  timer = setTimeout(search, DELAY);
});
onBeforeUnmount(() => clearTimeout(timer));

const send = async product => {
  if (sending.value) return;
  sending.value = product.sku_id;
  problem.value = '';
  try {
    await tiktokShopApi.sendCard(props.conversationId, { type: 'product', product_id: product.product_id });
    emit('sent', product);
    dialog.value.close();
  } catch (error) {
    const code = error?.response?.data?.error;
    problem.value = code && has(`TIKTOK_SHOP.PANEL.ERRORS.${code}`) ? t(`TIKTOK_SHOP.PANEL.ERRORS.${code}`) : t('TIKTOK_SHOP.PANEL.ERRORS.other');
  } finally {
    sending.value = '';
  }
};

const open = () => {
  clearTimeout(timer);
  asked += 1;
  query.value = '';
  products.value = [];
  searched.value = false;
  problem.value = '';
  busy.value = false;
  dialog.value.open();
  search();
};

defineExpose({ open });
</script>

<template>
  <Dialog ref="dialog" :title="t('TIKTOK_SHOP.PRODUCTS.TITLE')" :show-confirm-button="false" :cancel-button-label="t('DIALOG.CLOSE')" overflow-y-auto>
    <div class="flex flex-col gap-2 text-sm text-n-slate-12" data-testid="inclamo-tiktok-shop-product-dialog">
      <p class="text-xs text-n-slate-11">{{ t('TIKTOK_SHOP.PRODUCTS.INTRO') }}</p>
      <input
        v-model="query"
        type="search"
        :placeholder="t('TIKTOK_SHOP.PRODUCTS.SEARCH_PLACEHOLDER')"
        :aria-label="t('TIKTOK_SHOP.PRODUCTS.LABEL')"
        class="rounded-md border border-n-weak bg-n-alpha-black2 px-2 py-1.5"
        data-testid="inclamo-tiktok-shop-product-query"
        @keydown.enter.prevent="search()"
      />
      <p v-if="busy" class="text-xs text-n-slate-11">{{ t('TIKTOK_SHOP.PRODUCTS.SEARCHING') }}</p>
      <p v-if="problem" role="alert" class="text-xs text-n-ruby-11" data-testid="inclamo-tiktok-shop-product-problem">{{ problem }}</p>
      <p v-else-if="searched && !busy && !products.length" class="text-xs text-n-slate-11" data-testid="inclamo-tiktok-shop-product-none">
        {{ t('TIKTOK_SHOP.PRODUCTS.NONE') }}
      </p>
      <ul v-if="products.length" class="flex max-h-60 flex-col gap-1 overflow-y-auto">
        <li
          v-for="product in products"
          :key="product.sku_id"
          class="flex items-center justify-between gap-2 rounded px-2 py-1 text-xs hover:bg-n-alpha-2"
          data-testid="inclamo-tiktok-shop-product"
          :data-product-id="product.product_id"
        >
          <span class="flex min-w-0 flex-col">
            <span class="truncate font-medium">{{ product.title }}</span>
            <span class="text-n-slate-11">
              {{ money(product.price?.amount, product.price?.currency) }}
              <template v-if="product.stock !== null && product.stock !== undefined"> · {{ t('TIKTOK_SHOP.PRODUCTS.STOCK', { stock: product.stock }) }}</template>
            </span>
          </span>
          <button
            type="button"
            class="shrink-0 rounded-md border border-n-weak px-2 py-1 disabled:opacity-50"
            :disabled="Boolean(sending)"
            data-testid="inclamo-tiktok-shop-product-send"
            @click="send(product)"
          >
            {{ sending === product.sku_id ? t('TIKTOK_SHOP.PRODUCTS.SENDING') : t('TIKTOK_SHOP.PRODUCTS.SEND') }}
          </button>
        </li>
      </ul>
    </div>
  </Dialog>
</template>
