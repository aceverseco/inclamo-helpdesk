<script setup>
// The store's catalogue, searched by title or SKU: one search for every
// dialog that picks a product. Emits `select` with { product, variant }, the
// shapes of the search answer; a whole product is chosen without a variant.
import { ref, watch, onBeforeUnmount } from 'vue';
import InclamoAPI from '../api';
import { t } from '../i18n';
import { money } from '../format';
import { explainCatalogue } from '../catalogue';

const props = defineProps({
  // The conversation the search is made from: the helpdesk lets whoever may see it search.
  conversationId: { type: [Number, String], default: null },
  // Asks the catalogue instead, where there is no conversation: takes
  // { query, after } and answers as the conversation's search does.
  lookup: { type: Function, default: null },
  // Whether a product is chosen as a whole, not one of its variants.
  wholeProduct: { type: Boolean, default: false },
  // The product chosen already, marked in the list of whole products.
  chosenId: { type: String, default: null },
  // Whether a variant the store cannot sell may still be chosen.
  allowUnavailable: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  // Whether to mark a product that is not in the online store (it has no link).
  showStorefront: { type: Boolean, default: false },
});
const emit = defineEmits(['select']);

const DELAY = 300;
const query = ref('');
const products = ref([]);
const page = ref({ has_more: false, cursor: null });
const busy = ref(false);
const searched = ref(false);
const problem = ref('');
let timer = null;
let asked = 0;

const find = question => (props.lookup ? props.lookup(question) : InclamoAPI.searchProducts(props.conversationId, question));

const search = async ({ more = false } = {}) => {
  const text = query.value.trim();
  clearTimeout(timer);
  asked += 1;
  const ticket = asked;
  if (!text) {
    products.value = [];
    page.value = { has_more: false, cursor: null };
    searched.value = false;
    problem.value = '';
    busy.value = false;
    return;
  }
  busy.value = true;
  problem.value = '';
  try {
    const { data } = await find({ query: text, after: more ? page.value.cursor : undefined });
    // An answer to an older text is dropped.
    if (ticket !== asked) return;
    products.value = more ? [...products.value, ...data.products] : data.products;
    page.value = data.page || { has_more: false, cursor: null };
    searched.value = true;
  } catch (error) {
    if (ticket === asked) problem.value = explainCatalogue(error?.response?.data);
  } finally {
    if (ticket === asked) busy.value = false;
  }
};

watch(query, () => {
  clearTimeout(timer);
  timer = setTimeout(() => search(), DELAY);
});
onBeforeUnmount(() => clearTimeout(timer));

const selectable = variant => props.allowUnavailable || variant.available_for_sale;
const choose = (product, variant) => {
  if (props.disabled || !selectable(variant)) return;
  emit('select', { product, variant });
};
// The article numbers tell alike products apart; one price stands for the
// product only when it has a single variant.
const details = ({ variants }) =>
  [variants.map(variant => variant.sku).filter(Boolean).join(', '), variants.length === 1 && money(variants[0].price.amount, variants[0].price.currency)]
    .filter(Boolean)
    .join(' · ');
const reset = () => {
  clearTimeout(timer);
  asked += 1;
  query.value = '';
  products.value = [];
  page.value = { has_more: false, cursor: null };
  searched.value = false;
  problem.value = '';
  busy.value = false;
};

defineExpose({ reset, search });
</script>

<template>
  <div class="flex flex-col gap-2" data-testid="inclamo-product-search">
    <input
      v-model="query"
      type="search"
      :placeholder="t('PRODUCTS.PLACEHOLDER')"
      :aria-label="t('PRODUCTS.LABEL')"
      :disabled="disabled"
      class="rounded-md border border-n-weak bg-n-alpha-black2 px-2 py-1.5"
      data-testid="inclamo-product-query"
      @keydown.enter.prevent="search()"
    />
    <p v-if="busy" class="text-xs text-n-slate-11" data-testid="inclamo-product-searching">{{ t('PRODUCTS.SEARCHING') }}</p>
    <p v-if="problem" class="text-xs text-n-ruby-11" data-testid="inclamo-product-problem">{{ problem }}</p>
    <p v-else-if="searched && !busy && !products.length" class="text-xs text-n-slate-11" data-testid="inclamo-product-none">{{ t('PRODUCTS.NONE') }}</p>
    <ul v-if="products.length" class="flex max-h-60 flex-col gap-1 overflow-y-auto" data-testid="inclamo-product-results">
      <li v-for="product in products" :key="product.id" class="flex flex-col" data-testid="inclamo-product">
        <button
          v-if="wholeProduct"
          type="button"
          class="flex w-full items-center gap-3 rounded-md px-2 py-2 text-start hover:bg-n-alpha-2 focus-visible:!-outline-offset-2 disabled:cursor-not-allowed disabled:opacity-50"
          :class="{ 'bg-n-alpha-2': product.id === chosenId }"
          :aria-pressed="product.id === chosenId"
          :disabled="disabled"
          data-testid="inclamo-product-choice"
          :data-product-id="product.id"
          @click="emit('select', { product })"
        >
          <img v-if="product.image_url" :src="product.image_url" alt="" class="size-10 shrink-0 rounded-md object-cover" />
          <span v-else class="grid size-10 shrink-0 place-content-center rounded-md bg-n-slate-3 text-n-slate-10" aria-hidden="true"><span class="i-lucide-image-off size-4" /></span>
          <span class="flex min-w-0 flex-1 flex-col gap-0.5">
            <span class="line-clamp-2 font-medium text-n-slate-12">{{ product.title }}</span>
            <span class="truncate text-xs text-n-slate-11">
              {{ details(product) }}
              <span v-if="showStorefront && !product.online_store_url" data-testid="inclamo-product-no-link">{{ t('INSERTS.PRODUCT.NOT_IN_STORE') }}</span>
            </span>
          </span>
          <span v-if="product.id === chosenId" class="i-lucide-check size-4 shrink-0 text-n-blue-11" aria-hidden="true" />
        </button>
        <template v-else>
          <span class="flex items-center gap-2 text-xs font-medium text-n-slate-12">
            <img v-if="product.image_url" :src="product.image_url" alt="" class="size-6 rounded object-cover" />
            {{ product.title }}
            <span v-if="showStorefront && !product.online_store_url" class="font-normal text-n-slate-11" data-testid="inclamo-product-no-link">{{ t('INSERTS.PRODUCT.NOT_IN_STORE') }}</span>
          </span>
          <button
            v-for="variant in product.variants"
            :key="variant.id"
            type="button"
            class="flex w-full items-center justify-between gap-2 rounded px-2 py-1 text-left text-xs hover:bg-n-alpha-2 disabled:cursor-not-allowed disabled:opacity-50"
            :disabled="disabled || !selectable(variant)"
            data-testid="inclamo-product-variant"
            :data-variant-id="variant.id"
            @click="choose(product, variant)"
          >
            <span class="truncate">{{ variant.title || product.title }}<template v-if="variant.sku"> · {{ variant.sku }}</template></span>
            <span class="flex shrink-0 items-center gap-2">
              <span v-if="!variant.available_for_sale" class="text-n-ruby-11" data-testid="inclamo-product-variant-unavailable">{{ t('PRODUCTS.UNAVAILABLE_VARIANT') }}</span>
              <span>{{ money(variant.price.amount, variant.price.currency) }}</span>
            </span>
          </button>
        </template>
      </li>
    </ul>
    <button v-if="page.has_more" type="button" class="self-center text-xs text-n-blue-text" :disabled="busy" data-testid="inclamo-product-more" @click="search({ more: true })">
      {{ t('PRODUCTS.MORE') }}
    </button>
  </div>
</template>
