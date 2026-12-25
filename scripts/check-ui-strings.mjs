// Every word an agent reads in the overlay's interface comes from its locale
// file. This check fails when a template of the overlay holds text of its own:
// a text node with letters, or a literal placeholder, title, label or
// aria-label. It also fails when a key used with t('...') is not in the file.
//
// The screens that stand where Chatwoot's own stood (custom/CHATWOOT_FILES)
// keep Chatwoot's words, so every translation Chatwoot ships still applies.
// Their keys are looked up in Chatwoot's English dictionary as well:
//   node scripts/check-ui-strings.mjs --chatwoot build/chatwoot
// Without the assembled tree those keys are left to that run.
//
// English is the wording of record. Every other language beside it
// (locale/<code>.json) must be complete and consistent: each English text has
// its wording there, with the same placeholders, the forms a counted word
// needs, and none of the words that language's glossary rules out
// (locale/<code>.rules.json). See scripts/ui-strings-language.mjs.
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { compareLanguage } from './ui-strings-language.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', 'shims', 'app', 'javascript', 'dashboard', 'inclamo');
const locale = JSON.parse(readFileSync(join(root, 'locale', 'en.json'), 'utf8'));
const problems = [];

const repository = join(dirname(fileURLToPath(import.meta.url)), '..');
// A stand-in without a template of its own hands over to a component of the
// overlay (`import X from 'dashboard/inclamo/...vue'; export default X`); that
// component is the screen, so it is a stand-in too.
const handedOverTo = file => {
  if (!file.endsWith('.vue') || !existsSync(file)) return [];
  const source = readFileSync(file, 'utf8');
  if (source.includes('<template')) return [];
  return [...source.matchAll(/from 'dashboard\/(inclamo\/[^']+\.vue)'/g)].map(match =>
    join(repository, 'shims', 'app', 'javascript', 'dashboard', match[1])
  );
};
const record = join(repository, 'custom', 'CHATWOOT_FILES');
const standIns = existsSync(record)
  ? readFileSync(record, 'utf8')
      .split('\n')
      .filter(line => line.trim() && !line.startsWith('#'))
      .map(line => line.trim().split(/\s+/))
      .map(([, path, ours]) => join(repository, ours || join('shims', path)))
      .flatMap(file => [file, ...handedOverTo(file)])
  : [];
const flag = process.argv.indexOf('--chatwoot');
const chatwootRoot = flag > -1 ? process.argv[flag + 1] : null;
const chatwootDictionary = dir => {
  const folder = join(dir, 'app', 'javascript', 'dashboard', 'i18n', 'locale', 'en');
  return Object.assign({}, ...readdirSync(folder).filter(name => name.endsWith('.json')).map(name => JSON.parse(readFileSync(join(folder, name), 'utf8'))));
};
const chatwoot = chatwootRoot ? chatwootDictionary(chatwootRoot) : null;
const inChatwoot = key => typeof key.split('.').reduce((node, part) => (node ? node[part] : undefined), chatwoot) === 'string';
let chatwootKeys = 0;

const files = dir =>
  readdirSync(dir).flatMap(name => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return name === 'specs' ? [] : files(path);
    return /\.(vue|js)$/.test(name) ? [path] : [];
  });
const known = key => typeof key.split('.').reduce((node, part) => (node ? node[part] : undefined), locale) === 'string';
const prefixKnown = prefix => typeof prefix.split('.').filter(Boolean).reduce((node, part) => (node ? node[part] : undefined), locale) === 'object';

for (const file of files(root)) {
  const source = readFileSync(file, 'utf8');
  const shown = relative(join(root, '..', '..', '..', '..', '..'), file);

  for (const match of source.matchAll(/\bt\(\s*'([A-Za-z0-9_.]+)'/g)) {
    if (known(match[1])) continue;
    if (!standIns.includes(file)) problems.push(`${shown}: unknown key ${match[1]}`);
    else if (chatwoot && !inChatwoot(match[1])) problems.push(`${shown}: key ${match[1]} is neither the overlay's nor Chatwoot's`);
    else chatwootKeys += 1;
  }
  for (const match of source.matchAll(/\bt\(\s*`([A-Za-z0-9_.]+)\.\$\{/g)) {
    if (!prefixKnown(match[1])) problems.push(`${shown}: unknown key group ${match[1]}`);
  }

  const template = source.match(/<template>([\s\S]*)<\/template>/)?.[1];
  if (!template) continue;
  const withoutBindings = template.replace(/\{\{[\s\S]*?\}\}/g, '');
  for (const match of withoutBindings.matchAll(/>([^<>]+)</g)) {
    const text = match[1].replace(/&[a-z]+;/g, '').trim();
    if (/[A-Za-z]{2,}/.test(text)) problems.push(`${shown}: text in the template: "${text.slice(0, 50)}"`);
  }
  for (const match of template.matchAll(/\s(placeholder|title|label|aria-label|confirm-button-label|cancel-button-label)="([^"]*[A-Za-z][^"]*)"/g)) {
    problems.push(`${shown}: literal ${match[1]}="${match[2]}"`);
  }
}

const languages = readdirSync(join(root, 'locale'))
  .filter(name => /^[A-Za-z_]+\.json$/.test(name) && name !== 'en.json')
  .map(name => name.replace(/\.json$/, ''));
for (const code of languages) {
  const rulesFile = join(root, 'locale', `${code}.rules.json`);
  const rules = existsSync(rulesFile) ? JSON.parse(readFileSync(rulesFile, 'utf8')) : {};
  const other = JSON.parse(readFileSync(join(root, 'locale', `${code}.json`), 'utf8'));
  for (const problem of compareLanguage(locale, other, rules)) problems.push(`locale/${code}.json: ${problem}`);
}

// The website widget's own words (widget/inclamo/locale), added to the
// widget's dictionary: every language beside English is held to the same
// rules, with the same glossary.
const widgetLocale = join(repository, 'shims', 'app', 'javascript', 'widget', 'inclamo', 'locale');
const widgetEnglish = JSON.parse(readFileSync(join(widgetLocale, 'en.json'), 'utf8'));
const widgetLanguages = readdirSync(widgetLocale)
  .filter(name => /^[A-Za-z_]+\.json$/.test(name) && name !== 'en.json')
  .map(name => name.replace(/\.json$/, ''));
for (const code of widgetLanguages) {
  const rulesFile = join(root, 'locale', `${code}.rules.json`);
  const { ruledOut } = existsSync(rulesFile) ? JSON.parse(readFileSync(rulesFile, 'utf8')) : {};
  const other = JSON.parse(readFileSync(join(widgetLocale, `${code}.json`), 'utf8'));
  for (const problem of compareLanguage(widgetEnglish, other, { ruledOut })) problems.push(`widget/inclamo/locale/${code}.json: ${problem}`);
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  process.exit(1);
}
console.log('every interface string of the overlay comes from its locale file');
if (languages.length > 0) console.log(`complete and consistent beside English: ${languages.join(', ')}`);
if (widgetLanguages.length > 0) console.log(`the website widget's words, complete and consistent beside English: ${widgetLanguages.join(', ')}`);
if (chatwootKeys > 0) console.log(`${chatwootKeys} keys of the screens that stand in for Chatwoot's ${chatwoot ? "are in Chatwoot's dictionary" : 'were not looked up: no --chatwoot tree given'}`);
