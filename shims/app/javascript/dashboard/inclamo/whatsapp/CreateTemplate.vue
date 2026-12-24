<script setup>
// Makes a text template of a WhatsApp number and sends it to Meta, which has to
// approve it before it can be used. Every problem is said at its own field.
import { computed, nextTick, onDeactivated, reactive, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { Button } from '../ui/button';
import { Input } from '../ui/input';
import { CATEGORIES, EXAMPLES, explain, fieldOf, LANGUAGES, problemsOf, templatesApi, variablesOf } from './templates';
import { formatLanguage, language, t } from '../i18n';

const props = defineProps({
  // The account's WhatsApp Cloud numbers.
  inboxes: { type: Array, required: true },
});
const emit = defineEmits(['created']);

const TITLE_ID = 'inclamo-whatsapp-template-title';
const idOf = field => `inclamo-whatsapp-template-${field}`;

const dialog = ref(null);
const frame = ref(null);
const form = reactive({ inboxId: null, name: '', language: 'en', category: 'UTILITY', body: '', samples: [] });
// { name, language, category, body, samples, form }: what is wrong, by field.
const problems = ref({});
const saving = ref(false);
// A mark of its own for each time the form is opened, null while it is closed.
// Meta may answer after the form was closed, or opened again for another
// template: such an answer is told in a toast and leaves the form alone.
let opening = null;

const written = number => `{{${number}}}`;
const variables = computed(() => variablesOf(form.body));
const languages = computed(() => {
  const names = new Intl.DisplayNames([formatLanguage()], { type: 'language' });
  return LANGUAGES.map(code => ({ code, name: names.of(code.replace('_', '-')) })).sort((one, other) => one.name.localeCompare(other.name, formatLanguage()));
});

const open = async () => {
  Object.assign(form, {
    inboxId: props.inboxes[0]?.id,
    name: '',
    language: LANGUAGES.includes(language()) ? language() : 'en',
    category: 'UTILITY',
    body: '',
    samples: [],
  });
  problems.value = {};
  saving.value = false;
  opening = {};
  dialog.value.open();
  await nextTick();
  // Chatwoot's dialog has no name of its own for a screen reader.
  frame.value?.closest('dialog')?.setAttribute('aria-labelledby', TITLE_ID);
  frame.value?.querySelector(`#${idOf('name')}`)?.focus();
};
// Gone already when the whole dashboard is, as at a log out.
const close = () => dialog.value?.close();
// The settings frame keeps a page it has left, and would leave the dialog open.
onDeactivated(() => opening && close());

// Meta takes small letters, digits and underscores.
const nameIt = value => {
  form.name = String(value).toLowerCase().replace(/[\s-]+/g, '_');
  delete problems.value.name;
};

const show = async found => {
  problems.value = found;
  await nextTick();
  const field = frame.value?.querySelector('[aria-invalid="true"]');
  field?.focus();
  // What is wrong stands under the field, and would stay below the edge.
  field?.scrollIntoView?.({ block: 'center' });
};

const create = async () => {
  if (saving.value) return;
  const found = problemsOf(form);
  if (Object.keys(found).length) {
    show(found);
    return;
  }

  const asked = opening;
  const { name } = form;
  saving.value = true;
  problems.value = {};
  try {
    await templatesApi.create({
      inbox_id: form.inboxId,
      name,
      language: form.language,
      category: form.category,
      body: form.body.trim(),
      samples: variables.value.map((_, index) => form.samples[index].trim()),
    });
    if (asked === opening) close();
    useAlert(t('WHATSAPP.TEMPLATES.CREATED', { name }));
    emit('created');
  } catch (error) {
    if (asked === opening) show({ [fieldOf(error)]: explain(error) });
    else useAlert(t('WHATSAPP.TEMPLATES.NOT_DONE', { name, reason: explain(error) }));
  } finally {
    if (asked === opening) saving.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog ref="dialog" width="xl" :show-cancel-button="false" :show-confirm-button="false" @confirm="create" @close="opening = null">
    <!-- Edge to edge inside Chatwoot's dialog: the buttons stay in view while the rest scrolls. -->
    <div ref="frame" class="-m-6 flex max-h-[calc(100dvh-3rem)] flex-col text-sm text-n-slate-12" data-testid="whatsapp-template-form">
      <header class="flex shrink-0 items-center justify-between gap-3 border-b border-n-weak px-5 py-3.5">
        <h3 :id="TITLE_ID" class="m-0 text-base font-semibold">{{ t('WHATSAPP.TEMPLATES.CREATE') }}</h3>
        <Button type="button" variant="ghost" size="icon-sm" :title="t('DIALOG.CLOSE')" :aria-label="t('DIALOG.CLOSE')" @click="close">
          <span class="i-lucide-x size-4" aria-hidden="true" />
        </Button>
      </header>

      <div class="flex min-h-0 flex-1 flex-col gap-5 overflow-y-auto p-5">
        <div class="flex flex-col gap-1.5">
          <label :for="idOf('inbox')" class="!mb-0">{{ t('WHATSAPP.TEMPLATES.INBOX') }}</label>
          <select :id="idOf('inbox')" v-model="form.inboxId" class="!mb-0" data-testid="whatsapp-template-inbox">
            <option v-for="inbox in inboxes" :key="inbox.id" :value="inbox.id">{{ inbox.name }}</option>
          </select>
        </div>

        <div class="flex flex-col gap-1.5">
          <label :for="idOf('name')" class="!mb-0">{{ t('WHATSAPP.TEMPLATES.NAME') }}</label>
          <Input
            :id="idOf('name')"
            :model-value="form.name"
            type="text"
            maxlength="512"
            autocomplete="off"
            autocapitalize="off"
            spellcheck="false"
            :aria-invalid="Boolean(problems.name)"
            :aria-describedby="`${idOf('name-error')} ${idOf('name-hint')}`"
            data-testid="whatsapp-template-name"
            @update:model-value="nameIt"
          />
          <p v-if="problems.name" :id="idOf('name-error')" role="alert" class="mb-0 text-n-ruby-11">{{ problems.name }}</p>
          <p :id="idOf('name-hint')" class="mb-0 text-n-slate-11">{{ t('WHATSAPP.TEMPLATES.NAME_HINT') }}</p>
        </div>

        <div class="flex flex-col gap-1.5">
          <label :for="idOf('language')" class="!mb-0">{{ t('WHATSAPP.TEMPLATES.LANGUAGE') }}</label>
          <select
            :id="idOf('language')"
            v-model="form.language"
            class="!mb-0"
            :aria-invalid="Boolean(problems.language)"
            :aria-describedby="idOf('language-error')"
            data-testid="whatsapp-template-language"
            @change="delete problems.language"
          >
            <option v-for="one in languages" :key="one.code" :value="one.code">{{ one.name }}</option>
          </select>
          <p v-if="problems.language" :id="idOf('language-error')" role="alert" class="mb-0 text-n-ruby-11">{{ problems.language }}</p>
        </div>

        <fieldset class="m-0 flex min-w-0 flex-col gap-2 border-0 p-0" :aria-describedby="idOf('category-error')">
          <legend class="mb-2 p-0 font-medium">{{ t('WHATSAPP.TEMPLATES.CATEGORY') }}</legend>
          <label v-for="category in CATEGORIES" :key="category" class="!mb-0 flex cursor-pointer items-start gap-3 rounded-lg border p-3 !leading-5" :class="form.category === category ? 'border-n-blue-8 bg-n-blue-2' : 'border-n-weak'">
            <input v-model="form.category" type="radio" name="inclamo-whatsapp-category" class="!m-0 !mt-0.5 !size-4 shrink-0" :value="category" :data-testid="`whatsapp-template-${category}`" @change="delete problems.category" />
            <span class="flex min-w-0 flex-col gap-0.5">
              <span class="font-medium text-n-slate-12">{{ t(`WHATSAPP.TEMPLATES.CATEGORIES.${category}`) }}</span>
              <span class="font-normal text-n-slate-11">{{ t(`WHATSAPP.TEMPLATES.CATEGORY_HINTS.${category}`) }}</span>
            </span>
          </label>
          <p v-if="problems.category" :id="idOf('category-error')" role="alert" class="mb-0 text-n-ruby-11">{{ problems.category }}</p>
        </fieldset>

        <div class="flex flex-col gap-1.5">
          <label :for="idOf('body')" class="!mb-0">{{ t('WHATSAPP.TEMPLATES.BODY') }}</label>
          <textarea
            :id="idOf('body')"
            v-model="form.body"
            rows="5"
            maxlength="1024"
            class="!mb-0 !h-28 !shrink-0"
            :aria-invalid="Boolean(problems.body)"
            :aria-describedby="`${idOf('body-error')} ${idOf('body-hint')}`"
            data-testid="whatsapp-template-body"
            @input="delete problems.body"
          />
          <p v-if="problems.body" :id="idOf('body-error')" role="alert" class="mb-0 text-n-ruby-11">{{ problems.body }}</p>
          <p :id="idOf('body-hint')" class="mb-0 text-n-slate-11">{{ t('WHATSAPP.TEMPLATES.BODY_HINT', EXAMPLES) }}</p>
        </div>

        <fieldset v-if="variables.length" class="m-0 flex min-w-0 flex-col gap-2 border-0 p-0" :aria-describedby="`${idOf('samples-error')} ${idOf('samples-hint')}`">
          <legend class="mb-1 p-0 font-medium">{{ t('WHATSAPP.TEMPLATES.SAMPLES') }}</legend>
          <p :id="idOf('samples-hint')" class="mb-0 text-n-slate-11">{{ t('WHATSAPP.TEMPLATES.SAMPLES_HINT') }}</p>
          <div v-for="(number, index) in variables" :key="number" class="flex items-center gap-3">
            <label :for="idOf(`sample-${number}`)" class="!mb-0 w-12 shrink-0 font-mono">{{ written(number) }}</label>
            <Input
              :id="idOf(`sample-${number}`)"
              v-model="form.samples[index]"
              type="text"
              autocomplete="off"
              :aria-invalid="Boolean(problems.samples && !form.samples[index]?.trim())"
              :data-testid="`whatsapp-template-sample-${number}`"
              @update:model-value="delete problems.samples"
            />
          </div>
          <p v-if="problems.samples" :id="idOf('samples-error')" role="alert" class="mb-0 text-n-ruby-11">{{ problems.samples }}</p>
        </fieldset>
      </div>

      <!-- Beside the button that caused it, in view however far the rest is scrolled. -->
      <p v-if="problems.form" role="alert" class="mx-5 mb-0 mt-3 shrink-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="whatsapp-template-error">{{ problems.form }}</p>
      <footer class="flex shrink-0 flex-wrap items-center justify-end gap-2 border-t border-n-weak px-5 py-3.5">
        <Button type="button" variant="ghost" @click="close">{{ t('WHATSAPP.TEMPLATES.CANCEL') }}</Button>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button type="submit" class="aria-disabled:opacity-50" :aria-disabled="saving" data-testid="whatsapp-template-submit">
          {{ t(saving ? 'WHATSAPP.TEMPLATES.SENDING' : 'WHATSAPP.TEMPLATES.SEND') }}
        </Button>
      </footer>
    </div>
  </Dialog>
</template>
