<script setup>
// The product a post sells: a person picks it once in the store's catalogue,
// and may change or remove it. Until then one the AI agent suggests may be
// confirmed. Emits `changed` with the post.
import { ref } from 'vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import ProductSearch from '../components/ProductSearch.vue';
import { commentsApi } from './api';
import { explain, webPage } from './words';
import { t } from '../i18n';

const props = defineProps({
  post: { type: Object, required: true },
});
const emit = defineEmits(['changed']);

const dialog = ref(null);
const busy = ref(false);
const problem = ref('');
const lookup = question => commentsApi.products(question);

const save = async call => {
  if (busy.value) return;
  busy.value = true;
  problem.value = '';
  try {
    const { data } = await call();
    emit('changed', data);
    dialog.value?.close();
  } catch (error) {
    problem.value = explain(error, t('SOCIAL_COMMENTS.PRODUCT.FAILED'));
  } finally {
    busy.value = false;
  }
};
const open = () => {
  problem.value = '';
  dialog.value.open();
};
const choose = ({ product }) => save(() => commentsApi.confirmProduct(props.post.id, product.id));
const confirm = () => save(() => commentsApi.confirmProduct(props.post.id, props.post.suggested_product.id));
const remove = () => save(() => commentsApi.removeProduct(props.post.id));
</script>

<template>
  <section class="flex flex-col gap-1 rounded-md border border-n-weak p-3 text-sm" data-testid="inclamo-post-product">
    <h5 class="mb-0 text-xs font-medium text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.TITLE') }}</h5>
    <div v-if="post.product" class="flex items-start gap-2">
      <img v-if="webPage(post.product.image_url)" :src="webPage(post.product.image_url)" alt="" class="size-8 shrink-0 rounded object-cover" />
      <div class="flex min-w-0 flex-1 flex-col gap-0.5">
        <a
          v-if="webPage(post.product.url)"
          :href="webPage(post.product.url)"
          target="_blank"
          rel="noopener noreferrer"
          class="break-words font-medium text-n-blue-text"
          data-testid="inclamo-post-product-name"
        >{{ post.product.title }}</a>
        <span v-else class="break-words font-medium" data-testid="inclamo-post-product-name">{{ post.product.title }}</span>
        <span v-if="!post.product.url" class="text-xs text-n-slate-11" data-testid="inclamo-post-product-no-link">{{ t('SOCIAL_COMMENTS.PRODUCT.NO_LINK') }}</span>
        <span v-if="post.product.confirmed_by" class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.CONFIRMED', { name: post.product.confirmed_by.name }) }}</span>
        <span class="flex gap-3">
          <button type="button" class="p-0 text-xs text-n-blue-text disabled:opacity-50" :disabled="busy" data-testid="inclamo-post-product-change" @click="open">{{ t('SOCIAL_COMMENTS.PRODUCT.CHANGE') }}</button>
          <button type="button" class="p-0 text-xs text-n-slate-11 disabled:opacity-50" :disabled="busy" data-testid="inclamo-post-product-remove" @click="remove">{{ t('SOCIAL_COMMENTS.PRODUCT.REMOVE') }}</button>
        </span>
      </div>
    </div>
    <div v-else-if="post.suggested_product" class="flex flex-col gap-1" data-testid="inclamo-post-product-suggested">
      <span class="break-words font-medium" data-testid="inclamo-post-product-suggested-name">{{ post.suggested_product.title || t('SOCIAL_COMMENTS.PRODUCT.SUGGESTED_UNNAMED') }}</span>
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.SUGGESTED') }}</p>
      <span class="flex flex-wrap gap-2">
        <Button sm :label="t('SOCIAL_COMMENTS.PRODUCT.CONFIRM')" :disabled="busy" data-testid="inclamo-post-product-confirm" @click="confirm" />
        <Button sm faded slate :label="t('SOCIAL_COMMENTS.PRODUCT.OTHER')" :disabled="busy" data-testid="inclamo-post-product-other" @click="open" />
      </span>
    </div>
    <template v-else>
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.NONE') }}</p>
      <button type="button" class="self-start p-0 text-xs font-medium text-n-blue-text" data-testid="inclamo-post-product-choose" @click="open">{{ t('SOCIAL_COMMENTS.PRODUCT.CHOOSE') }}</button>
    </template>
    <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-post-product-problem">{{ problem }}</p>

    <Dialog ref="dialog" :title="t('SOCIAL_COMMENTS.PRODUCT.PICK_TITLE')" :show-confirm-button="false" :cancel-button-label="t('DIALOG.CLOSE')" overflow-y-auto>
      <div class="flex flex-col gap-2 text-sm text-n-slate-12" data-testid="inclamo-post-product-dialog">
        <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.PICK_INTRO') }}</p>
        <ProductSearch :lookup="lookup" whole-product :chosen-id="post.product?.id" show-storefront :disabled="busy" @select="choose" />
        <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11">{{ problem }}</p>
      </div>
    </Dialog>
  </section>
</template>
