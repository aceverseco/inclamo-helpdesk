<script setup>
// The one private message to a commenter: the person reads and changes the text
// before it leaves. With a product the text starts from its title and the price
// of this moment, and the helpdesk adds the product's address itself. Emits
// `sent` with the comment as it is afterwards, and `failed`.
import { computed, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import ProductSearch from '../components/ProductSearch.vue';
import { commentsApi } from './api';
import { explain, lengthIn, platformName, webPage } from './words';
import { money } from '../format';
import { t } from '../i18n';

const props = defineProps({
  post: { type: Object, required: true },
  // { text_limit, text_unit: 'characters' | 'bytes' }
  limits: { type: Object, required: true },
});
const emit = defineEmits(['sent', 'failed']);

const dialog = ref(null);
// The comment the message answers: the one it was opened for, whatever comes meanwhile.
const comment = ref(null);
const text = ref('');
// The product's draft as the helpdesk answered it, or null without a product.
const draft = ref(null);
const picking = ref(false);
const preparing = ref(false);
const sending = ref(false);
const problem = ref('');
// The product whose draft could not be read.
const unread = ref('');
let asked = 0;

const platform = computed(() => platformName(props.post.platform));
const lookup = question => commentsApi.products(question);

const prepare = async productId => {
  asked += 1;
  const ticket = asked;
  // Words written without a product stay above the product's.
  const own = draft.value ? '' : text.value.trim();
  picking.value = false;
  preparing.value = true;
  problem.value = '';
  unread.value = '';
  try {
    const { data } = await commentsApi.privateDraft(comment.value.id, productId);
    if (ticket !== asked) return;
    draft.value = data;
    text.value = [own, data.text].filter(Boolean).join('\n');
  } catch (error) {
    if (ticket !== asked) return;
    problem.value = explain(error, t('PRODUCTS.UNAVAILABLE'));
    unread.value = productId;
  } finally {
    if (ticket === asked) preparing.value = false;
  }
};

const open = answered => {
  asked += 1;
  comment.value = answered;
  text.value = '';
  draft.value = null;
  picking.value = false;
  preparing.value = false;
  sending.value = false;
  problem.value = '';
  unread.value = '';
  dialog.value.open();
  if (props.post.binding.product) prepare(props.post.binding.product.id);
};

const withoutProduct = () => {
  if (text.value === draft.value?.text) text.value = '';
  draft.value = null;
};

const words = computed(() => text.value.trim());
const left = computed(() => {
  const limit = draft.value?.text_limit ?? props.limits.text_limit;
  return limit - lengthIn(props.limits.text_unit, words.value);
});
const price = computed(() => {
  const now = draft.value?.product.price;
  if (!now) return '';
  const written = money(now.amount, now.currency);
  return now.from ? t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.PRICE_FROM', { price: written }) : written;
});
const ready = computed(() => Boolean(words.value) && left.value >= 0 && !preparing.value && !picking.value);

const send = async () => {
  if (!ready.value || sending.value) return;
  sending.value = true;
  problem.value = '';
  try {
    const { data } = await commentsApi.sendPrivately(comment.value.id, { private_text: words.value, product_id: draft.value?.product.id });
    emit('sent', data.comment);
    dialog.value.close();
  } catch (error) {
    problem.value = explain(error, t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.FAILED'), props.post.platform);
    emit('failed');
  } finally {
    sending.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog
    ref="dialog"
    :title="t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.TITLE', { name: comment?.author_name || '' })"
    :confirm-button-label="t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.SEND')"
    :cancel-button-label="t('DIALOG.CLOSE')"
    :disable-confirm-button="!ready || sending"
    :is-loading="sending"
    overflow-y-auto
    @confirm="send"
  >
    <div class="flex flex-col gap-3 text-sm text-n-slate-12" data-testid="inclamo-private-message-dialog">
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.INTRO', { platform }) }}</p>

      <p v-if="preparing" class="mb-0 text-xs text-n-slate-11" role="status" data-testid="inclamo-private-preparing">{{ t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.PREPARING') }}</p>
      <div v-else-if="draft" class="flex items-start gap-2 rounded-md border border-n-weak p-2" data-testid="inclamo-private-product">
        <img v-if="webPage(draft.product.image_url)" :src="webPage(draft.product.image_url)" alt="" class="size-10 shrink-0 rounded object-cover" />
        <span class="flex min-w-0 flex-1 flex-col gap-0.5">
          <span class="break-words font-medium">{{ draft.product.title }}</span>
          <span class="flex flex-wrap gap-x-2 text-xs text-n-slate-11">
            <span data-testid="inclamo-private-price">{{ price }}</span>
            <span v-if="!draft.product.available_for_sale" class="text-n-ruby-11" data-testid="inclamo-private-sold-out">{{ t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.SOLD_OUT') }}</span>
          </span>
        </span>
      </div>
      <ProductSearch v-if="picking" :lookup="lookup" whole-product :chosen-id="draft?.product.id" show-storefront @select="choice => prepare(choice.product.id)" />
      <div v-if="!preparing" class="flex flex-wrap gap-3">
        <button v-if="!picking" type="button" class="p-0 text-xs text-n-blue-text" data-testid="inclamo-private-pick" @click="picking = true">
          {{ draft ? t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.OTHER_PRODUCT') : t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.ADD_PRODUCT') }}
        </button>
        <button v-else type="button" class="p-0 text-xs text-n-slate-11" data-testid="inclamo-private-pick-cancel" @click="picking = false">{{ t('DIALOG.BACK') }}</button>
        <button v-if="draft && !picking" type="button" class="p-0 text-xs text-n-slate-11" data-testid="inclamo-private-no-product" @click="withoutProduct">
          {{ t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.NO_PRODUCT') }}
        </button>
      </div>

      <label class="flex flex-col gap-1">
        <span class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.TEXT') }}</span>
        <textarea
          v-model="text"
          :disabled="preparing || sending"
          class="mb-0 h-32"
          data-testid="inclamo-private-text"
        />
        <span class="text-xs" :class="left < 0 ? 'text-n-ruby-11' : 'text-n-slate-11'" data-testid="inclamo-private-left">
          {{ left < 0 ? t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.TOO_LONG', { platform, count: -left }) : t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.LEFT', { count: left }) }}
        </span>
      </label>
      <p v-if="draft" class="mb-0 break-words text-xs text-n-slate-11" data-testid="inclamo-private-link">
        {{ draft.link ? t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.LINK', { link: draft.link }) : t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.NO_LINK') }}
      </p>

      <div v-if="problem" role="alert" class="flex flex-wrap items-baseline gap-2 text-xs text-n-ruby-11" data-testid="inclamo-private-problem">
        <span>{{ problem }}</span>
        <button v-if="unread" type="button" class="p-0 text-xs text-n-blue-text" data-testid="inclamo-private-retry" @click="prepare(unread)">{{ t('SOCIAL_COMMENTS.POSTS.RETRY') }}</button>
      </div>
    </div>
  </Dialog>
</template>
