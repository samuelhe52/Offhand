<script lang="ts">
  import { invoke } from '@tauri-apps/api/core'
  import { Check, CircleAlert, Copy, Sparkles, X } from '@lucide/svelte'
  import { translator, type View } from '../desktop.svelte'
  import { localize } from '../strings'

  let { view, close }: { view: View; close: () => void } = $props()
  const t = $derived(translator(view.locale))
  const l = $derived(localize(view.locale))
  const answer = $derived(view.phase === 'answer')
  const failure = $derived(view.phase === 'error' || view.phase === 'timeout')
  const noAi = $derived(view.detail === 'translate_no_ai' || view.detail === 'ask_no_ai')
  const title = $derived(view.phase === 'timeout' ? l('recorder.processingTimeoutTitle')
    : view.action === 'ask' ? l(noAi ? 'recorder.askNoAiTitle' : 'recorder.askFailedTitle')
    : l('recorder.recognitionFailedTitle'))
  const description = $derived(view.phase === 'timeout' ? l('recorder.processingTimeoutDetail')
    : noAi ? l('recorder.askNoAiDetail') : view.detail)
  const hint = $derived(view.phase === 'translation_error'
    ? l(noAi ? 'overlay.translateNoAiHint' : 'overlay.translateFailedHint')
    : view.detail === 'selection_error' ? t('The selected text was not changed. Your spoken instruction is below.', '未修改选中的文字。下方是你说的指令。')
    : view.detail === 'copy_failed' ? l('overlay.copyFailedHint')
    : view.detail === 'blocked' ? t('Automatic insertion stopped. Check the field and clipboard before pasting manually.', '自动插入已停止。请先检查输入框和剪贴板，再手动粘贴。')
    : t('Check the input field before pasting manually to avoid inserting the text twice.', '请先检查输入框，再决定是否手动粘贴，以免重复插入。'))

  // This component is keyed by turn and phase. A late clipboard response can
  // only update its own card; native code decides when a successful card closes.
  let copying = $state<'ready' | 'busy' | 'copied' | 'failed'>('ready')
  let linkError = $state(false)
  const copyLabel = $derived(l(copying === 'copied' ? 'overlay.copied' : answer ? 'overlay.copyAnswer' : 'overlay.copyText'))
  async function copy() {
    copying = 'busy'
    try {
      await invoke('copy_result', { turn: view.turn })
      copying = 'copied'
    } catch {
      copying = 'failed'
    }
  }
  async function openSource(url: string) {
    linkError = false
    try { await invoke('open_link', { url }) }
    catch { linkError = true }
  }
</script>

{#snippet dismiss()}
  <button type="button" title={l('window.close')} aria-label={answer || failure ? l('window.close') : l('overlay.dismissAria')} onclick={close}>
    <X size={16} />
  </button>
{/snippet}

{#if failure}
  <section class="failure" role="alert">
    <div class="alert"><CircleAlert size={16} aria-hidden="true" /></div>
    <div class="explanation">
      <strong>{title}</strong>
      {#if description}<p>{description}</p>{/if}
    </div>
    {@render dismiss()}
  </section>
{:else}
  <section role="status">
    <header>
      <div class="heading">
        {#if answer}
          <strong><Sparkles size={14} strokeWidth={2.2} aria-hidden="true" />{l('overlay.answerTitle')}</strong>
        {:else}
          <strong>{l('overlay.recognizedText')}</strong>
          {#if copying === 'failed'}<p class="problem">{l('overlay.copyFailedHint')}</p>
          {:else}<p>{hint}</p>{/if}
        {/if}
      </div>
      <div class="actions">
        <button type="button" class={{ copy: true, copied: copying === 'copied' }} title={copyLabel} aria-label={copyLabel}
          onclick={copy} disabled={!view.text || copying === 'busy' || copying === 'copied'}>
          {#if copying === 'copied'}<Check size={16} />{:else}<Copy size={16} />{/if}
        </button>
        {@render dismiss()}
      </div>
    </header>
    {#if answer && view.detail}
      <p class="question" title={view.detail}>{l('overlay.answerQuestion', { question: view.detail })}</p>
    {/if}
    <article class={{ answer }} dir="auto">{view.text || l('overlay.noText')}</article>
    {#if answer && view.sources?.length}
      <div class="sources">
        <span>{l('overlay.answerSources')}</span>
        {#each view.sources as url, index}
          {#if /^https:\/\//i.test(url)}
            <button class="source" type="button" title={url} onclick={() => openSource(url)}>{index + 1}. {url}</button>
          {:else}
            <span class="source" title={url}>{index + 1}. {url}</span>
          {/if}
        {/each}
      </div>
    {/if}
    {#if answer && copying === 'failed'}<p class="problem">{l('overlay.copyFailedHint')}</p>
    {:else if linkError}<p class="problem">{t('Could not open the link.', '无法打开链接。')}</p>{/if}
  </section>
{/if}

<style>
  section {
    display: flex; flex-direction: column; width: 100%; max-height: 100%; padding: 16px;
    border: 1px solid #ffffff1a; border-radius: 12px; box-shadow: 0 2px 6px #0003;
    background: #0b0b0c; color: white; font-size: 12px; line-height: 16px;
  }
  header, .actions, strong { display: flex; align-items: center; gap: 6px }
  header { flex: none; justify-content: space-between; gap: 12px }
  .actions { gap: 8px; flex: none; align-self: flex-start }
  strong { font-weight: 500 }
  .heading strong { color: #999; letter-spacing: .16em }
  p { margin: 0; overflow-wrap: anywhere }
  .heading p { margin-top: 4px; color: #999 }
  button:not(.source) {
    display: grid; place-items: center; width: 32px; height: 32px; border: 1px solid #ffffff1a;
    border-radius: 8px; background: #ffffff0d; color: #ffffff99; transition: background .15s, color .15s;
  }
  button:not(.source):hover { color: #fff; background: #ffffff26 }
  button.copy { color: #ffffffe6; background: #ffffff1a }
  button.copy:hover { background: #ffffff33 }
  button.copy.copied, button.copy.copied:hover { color: #a7f3d0; background: #10b98126; border-color: #34d39966 }
  .question, .source { white-space: nowrap; overflow: hidden; text-overflow: ellipsis }
  .question { margin-top: 8px; line-height: 20px; color: #999; flex: none }
  article, .question, .explanation p, span.source { -webkit-user-select: text; user-select: text }
  article {
    margin-top: 16px; padding: 12px; overflow: auto; max-height: 132px; border-radius: 8px;
    white-space: pre-wrap; overflow-wrap: anywhere; background: #ffffff08; font-size: 14px; line-height: 24px;
  }
  article.answer { max-height: none; margin-top: 12px }
  .sources { flex: none; margin-top: 12px; padding-right: 4px; max-height: 64px; overflow: auto; color: #999; line-height: 20px }
  .source { display: block; width: 100%; color: white; text-align: left; text-underline-offset: 2px }
  button.source:hover { text-decoration: underline }
  p.problem { flex: none; margin-top: 8px; color: #fca5a5 }
  .failure { display: grid; grid-template-columns: 16px minmax(0, 1fr) 32px; align-items: start; gap: 8px }
  .alert { margin-top: 2px; color: #f87171 }
  .explanation { min-height: 0; overflow: auto; line-height: 20px; text-wrap: pretty }
  .explanation strong { font-size: 14px }
  .explanation p { margin-top: 4px; color: #999 }
  .failure :global(button) { margin: -4px -4px 0 4px }
  @media (prefers-reduced-motion: no-preference) {
    .copied :global(svg) { animation: check .24s ease-out }
  }
  @keyframes check { from { transform: scale(.65); opacity: .3 } }
</style>
