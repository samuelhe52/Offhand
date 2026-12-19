<script lang="ts">
  import {onDestroy, tick} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {ChevronDown, ChevronUp, Copy, Download, LoaderCircle, Pause, Pencil, Play, RotateCcw, SpellCheck, Star, Trash2, TriangleAlert, VolumeX} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import {exportRecords, modelName, reason, type Entry} from './history'
  import type {Playback} from './playback.svelte'
  import Progress from './Progress.svelte'
  import Correction from './Correction.svelte'
  import Saved from './Saved.svelte'

  let {entry, time, match, player}: {entry: Entry; time: string; match: RegExp | null; player: Playback} = $props()
  const l = $derived(app.l)
  const t = $derived(app.t)
  const text = $derived(entry.isEmpty ? '' : entry.llmText || entry.asrText)
  const paragraphs = $derived(text.split(/\n{2,}/))
  const model = $derived(modelName(entry))
  const pending = $derived(entry.status === 'processing')
  const issue = $derived(reason(entry))
  const timeout = $derived(entry.status === 'processing_timeout' || entry.failReasonCode === 'processing_timeout')
  const failed = $derived(!!issue && entry.status !== 'no_text' && entry.failReasonCode !== 'no_transcript')
  const duration = $derived(entry.durationSec || entry.asrDurationSec || entry.audioDurationSec || 0)
  const audio = $derived(player.id === entry.id)
  const canCorrect = $derived(!!entry.asrCorrectionId || (entry.workMode === 'server' && !!entry.asrText.trim() && !entry.isEmpty))
  const correctionLabel = $derived(l(entry.asrCorrectionId ? 'asrCorrection.entrySubmitted' : 'asrCorrection.entry'))
  const favoriteLabel = $derived(l(entry.favorite ? 'record.unfavorite' : 'record.favorite'))
  const playLabel = $derived(l(audio && player.playing ? 'record.pause' : 'record.play'))
  const asr = $derived(entry.asrMs ?? 0)
  const llm = $derived(entry.llmMs ?? 0)
  let expanded = $state(false)
  let correcting = $state(false)
  let editing = $state(false)
  let editor: HTMLTextAreaElement | undefined = $state()
  let draft = $state('')
  let original = ''
  let copyTimer: number | undefined
  let saved = $state<string | null>(null)
  let busy = $state<'' | 'edit_record' | 'remove_record' | 'retry_record' | 'export'>('')
  let error = $state('')
  let confirm = $state<'' | 'remove_record' | 'retry_record'>('')
  let dialog: HTMLDialogElement | undefined = $state()
  const destructive = $derived(confirm === 'remove_record')

  function copyOnClick(event: MouseEvent) {
    clearTimeout(copyTimer)
    if (event.detail > 1 || !window.getSelection()?.isCollapsed) return
    // Let double-click and drag selections finish before copying a whole row.
    copyTimer = window.setTimeout(() => {
      if (window.getSelection()?.isCollapsed) void app.copy(text)
    }, 250)
  }

  async function mutate(command: 'edit_record' | 'remove_record' | 'retry_record', patch?: {favorite: boolean} | {llmText: string}) {
    if (busy) return
    busy = command
    error = ''
    try {
      await invoke(command, {id: entry.id, patch})
      if (patch && 'llmText' in patch) editing = false
      if (command === 'remove_record' && audio) player.stop()
      dialog?.close()
      await app.refreshHistory().catch(app.error)
    } catch (e) {
      error = command === 'retry_record' ? l('record.reprocessFailed', {reason: String(e)}) : String(e)
      expanded = true
      if (app.page !== 'history') app.error(error)
    } finally { busy = '' }
  }

  function saveEdit() {
    if (!editing || busy) return
    if (original === draft) { editing = false; return }
    if (original !== text) {
      error = t('This record changed. Copy your edits before canceling.', '这条记录已发生变化。取消前请先复制修改的内容。')
      return
    }
    void mutate('edit_record', {llmText: draft})
  }

  function cancelEdit() {
    editing = false
    error = ''
    draft = ''
  }

  async function ask(command: 'remove_record' | 'retry_record') {
    if (command === 'retry_record' && !entry.manualEditedAt && app.prefs!.workMode === 'local') {
      await mutate(command)
      return
    }
    error = ''
    confirm = command
    await tick()
    dialog?.showModal()
  }

  async function download() {
    busy = 'export'
    error = ''
    saved = null
    try {
      saved = await exportRecords({format: 'wav', id: entry.id, timestamp: entry.timestamp})
    } catch (e) { error = l('record.downloadFailed', {path: String(e)}) }
    finally { busy = '' }
  }

  $effect(() => {
    if (!entry.hasAudio && audio) player.stop()
  })
  onDestroy(() => {
    clearTimeout(copyTimer)
    if (audio) player.stop()
    if (app.page !== 'history' && !error) saveEdit()
  })
</script>

{#snippet highlighted(value: string)}
  {#if match}{#each value.split(match) as piece, i}{#if i % 2}<mark>{piece}</mark>{:else}{piece}{/if}{/each}{:else}{value}{/if}
{/snippet}

{#snippet retry()}
  <button class="icon" aria-label={l('record.reprocess')} title={l('record.reprocess')} onclick={() => ask('retry_record')}
    disabled={!!busy || pending || editing || app.busy}>
    {#if busy === 'retry_record'}<LoaderCircle class="spin" size={14}/>{:else}<RotateCcw size={14}/>{/if}
  </button>
{/snippet}

<article class={{expanded}}>
  <time>{time}</time>
  <div class="body">
    {#if editing}
      <div class="editor" onfocusout={event => {
        if (!event.currentTarget.contains(event.relatedTarget as Node | null)) saveEdit()
      }}>
        <textarea bind:this={editor} aria-label={l('record.editText')} rows={Math.min(12, Math.max(2, draft.split('\n').length))}
          bind:value={draft} readonly={!!busy} onkeydown={event => {
            if (event.isComposing || busy) return
            if (event.key === 'Escape') { event.preventDefault(); cancelEdit() }
            if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) { event.preventDefault(); saveEdit() }
          }}></textarea>
        <div class="row">
          <small>{l('record.editHint')}</small>
          <div class="actions">
            <button class="quiet" disabled={!!busy} onmousedown={e => e.preventDefault()} onclick={cancelEdit}>{l('common.cancel')}</button>
            <button class="primary" disabled={!!busy} onmousedown={e => e.preventDefault()} onclick={saveEdit}>{l(busy ? 'common.saving' : 'common.save')}</button>
          </div>
        </div>
      </div>
    {:else if text}
      <div class="transcript" role="button" tabindex="0" title={l('record.copyText')} onclick={copyOnClick}
        onkeydown={event => {
          if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); void app.copy(text) }
        }}>
        {#each paragraphs as paragraph, i}
          <p>{@render highlighted(paragraph)}{#if entry.manualEditedAt && i === paragraphs.length - 1}<span class="edited" title={l('record.edited')}><Pencil size={12}/></span>{/if}</p>
        {/each}
      </div>
    {:else if pending}
      <div class="status"><LoaderCircle class="spin" size={14}/>{l('common.processing')}</div>
    {:else if failed}
      <div class="status warning"><TriangleAlert size={14}/>{timeout ? l('recorder.processingTimeoutTitle') : entry.status === 'interrupted' ? issue : l('recorder.recognitionFailedTitle')}</div>
    {:else}
      <div class="status"><VolumeX size={14}/><em>{l('record.noSpeech')}</em></div>
    {/if}
  </div>
  <div class="tools">
    {#if text}
      <button class="icon" aria-label={l('record.copy')} title={l('record.copyText')} onclick={() => app.copy(editing ? draft : text)}><Copy size={14}/></button>
    {:else if !expanded && failed && entry.hasAudio}
      {@render retry()}
    {/if}
    <button class="icon" title={favoriteLabel} aria-label={favoriteLabel} aria-pressed={entry.favorite} disabled={!!busy}
      onclick={() => mutate('edit_record', {favorite: !entry.favorite})}>
      <Star size={14} fill={entry.favorite ? '#fbbf24' : 'none'} color={entry.favorite ? '#f59e0b' : 'currentColor'}/>
    </button>
    <button class="icon" aria-label={l('record.details')} title={l(expanded ? 'record.collapse' : 'record.expand')} aria-expanded={expanded}
      disabled={editing || busy === 'retry_record'} onclick={() => {
        expanded = !expanded
        if (!expanded && audio) player.stop()
      }}>
      {#if expanded}<ChevronUp size={14}/>{:else}<ChevronDown size={14}/>{/if}
    </button>
    <button class="icon danger" aria-label={l('record.delete')} title={l('record.deleteRecord')} disabled={!!busy || editing} onclick={() => ask('remove_record')}><Trash2 size={14}/></button>
  </div>
  {#if expanded}
    <div class="details">
      {#if issue}<div class="raw"><strong>{l('record.reasonLabel')}</strong> {issue}</div>{/if}
      {#if entry.asrText}<div class="raw"><strong>{l('record.asrLabel')}</strong> {@render highlighted(entry.asrText)}</div>{/if}
      <div class="metadata">
        {#if entry.workMode}
          <span class="mode">{l(entry.workMode === 'server' ? 'record.modeServer' : entry.workMode === 'cloud_api' ? 'record.modeCloudApi' : 'record.modeLocal')}</span>
          {#if model}
            <span>ASR: {model}{#if entry.workMode === 'cloud_api' && entry.asrProvider && entry.asrProvider !== model} · {entry.asrProvider}{/if}</span>
          {/if}
          {#if entry.aiProvider && entry.aiProvider !== 'server' && llm > 0}<span>AI: {entry.aiProvider}{entry.aiModel ? ` (${entry.aiModel})` : ''}</span>{/if}
          <i aria-hidden="true"></i>
        {/if}
        <span>{l('record.voiceLength', {sec: duration.toFixed(1)})}</span>
        {#if entry.speechMs != null}<span>{t('Speech', '说话时长')} {(entry.speechMs / 1000).toFixed(1)}s</span>{/if}
        {#if entry.asrMs != null || entry.llmMs != null}
          <i aria-hidden="true"></i>
          <span>{l('record.recognizeTime', {total: ((asr + llm) / 1000).toFixed(1), asr, llm})}</span>
        {/if}
        <div class="controls">
          {#if text && !editing}
            <button class="icon" aria-label={l('record.edit')} title={l('record.editText')} disabled={!!busy || pending}
              onclick={async () => {
                original = draft = text
                editing = true
                error = ''
                await tick()
                editor?.focus()
              }}><Pencil size={14}/></button>
          {/if}
          {#if entry.hasAudio}
            <button class="icon" aria-label={playLabel} title={playLabel} disabled={audio && player.loading} onclick={() => player.toggle(entry.id, entry.audioDurationSec || duration)}>
              {#if audio && player.loading}<LoaderCircle class="spin" size={14}/>{:else if audio && player.playing}<Pause size={14}/>{:else}<Play size={14}/>{/if}
            </button>
            <button class="icon" aria-label={l('record.downloadAudio')} title={l('record.downloadAudio')} disabled={!!busy} onclick={download}>
              {#if busy === 'export'}<LoaderCircle class="spin" size={14}/>{:else}<Download size={14}/>{/if}
            </button>
          {/if}
          {#if canCorrect}
            <button class="icon" aria-label={correctionLabel} title={correctionLabel} disabled={!!busy || editing || pending}
              onclick={() => { player.stop(); correcting = true }}><SpellCheck size={14} color={entry.asrCorrectionId ? 'var(--good)' : 'currentColor'}/></button>
          {/if}
          {#if entry.hasAudio}{@render retry()}{/if}
        </div>
      </div>
      {#if entry.aiReason && entry.aiStatus !== 'applied'}<div>AI: {entry.aiReason}</div>{/if}
      {#if saved}<Saved path={saved} audio/>{/if}
      {#if busy === 'retry_record'}<div role="status">{l('common.processing')}</div>{/if}
      {#if error && !confirm}<div class="error" role="alert">{error}</div>{/if}
      {#if audio && !correcting}
        {#if player.error}<div class="error" role="alert">{player.error}</div>{/if}
        {#if player.ready}<Progress {player}/>{/if}
      {/if}
    </div>
  {/if}
</article>

{#if correcting}
  <Correction {entry} {player} close={() => correcting = false}/>
{/if}
{#if confirm}
  <dialog bind:this={dialog} aria-label={l(destructive ? 'record.deleteRecord' : 'record.reprocess')}
    oncancel={event => {if (busy) event.preventDefault()}} onclose={() => {confirm = ''; error = ''}}>
    <div class="fields">
      <h2>{l(destructive ? 'record.deleteRecord' : 'record.reprocess')}</h2>
      {#if destructive}
        <p>{entry.hasAudio ? t('Delete this record and its recording? This cannot be undone.', '确认删除这条记录及其录音？此操作无法撤销。') : t('Delete this record? This cannot be undone.', '确认删除这条记录？此操作无法撤销。')}</p>
        {#if entry.asrCorrectionId}<small class="warning">{t('Deleting the local record does not withdraw its correction. Withdraw it first if needed.', '删除本地记录不会撤回已提交的纠正。如需撤回，请先撤回再删除。')}</small>{/if}
      {:else}
        <p>{t('Transcribe again with the current voice engine? A successful result replaces this text, including any edits.', '使用当前语音引擎重新识别？成功后会替换这条记录的文字，包括手动修改的内容。')}</p>
        {#if app.prefs!.workMode !== 'local'}<small class="warning">{t('The recording will be sent to the current voice service.', '录音将发送至当前语音服务。')}</small>{/if}
      {/if}
      {#if error}<div class="error" role="alert">{error}</div>{/if}
      <div class="actions end">
        <button disabled={!!busy} onclick={() => dialog?.close()}>{l('common.cancel')}</button>
        <button class={{danger: destructive, primary: !destructive}} disabled={!!busy} onclick={() => { if (confirm) void mutate(confirm) }}>
          {l(busy ? 'common.processing' : destructive ? 'record.delete' : 'record.reprocess')}
        </button>
      </div>
    </div>
  </dialog>
{/if}

<style>
  article {display:grid; grid-template-columns:48px minmax(0,1fr) auto; align-items:start; gap:0 8px; border-radius:6px; padding:8px; overflow-anchor:none; overflow-wrap:anywhere; transition:background-color .15s}
  article:not(:first-of-type) {border-top:1px solid var(--border)}
  article:hover {background:color-mix(in srgb,var(--hover) 55%,transparent)}
  time,.details {color:var(--muted); font-size:12px; line-height:16px}
  time {padding-top:2px}
  p {margin:0}
  p + p {margin-top:6px}
  .transcript,.raw,.editor textarea,.error {-webkit-user-select:text; user-select:text; white-space:pre-line}
  .transcript {cursor:pointer; color:color-mix(in srgb,var(--text) 77%,transparent); line-height:1.625; transition:color .15s}
  .transcript:hover,.transcript:focus-visible {color:var(--text)}
  .edited {display:inline-flex; margin-left:4px; color:var(--muted); opacity:.55; transform:translateY(1px)}
  .editor textarea {display:block; width:100%; padding:6px 10px; border-radius:6px; line-height:1.625; white-space:pre-wrap; resize:vertical}
  .editor .row {margin-top:4px}
  .editor small {font-size:11px; line-height:16px}
  .editor button {font-size:12px; padding:3px 8px; min-height:26px}
  mark {background:color-mix(in srgb,#fbbf24 38%,transparent); color:inherit; border-radius:2px; padding:0 2px}
  .status,.metadata {display:flex; align-items:center; gap:8px; color:var(--muted)}
  .status.warning {color:var(--warn)}
  .metadata {flex-wrap:wrap}
  .metadata i {height:12px; border-left:1px solid var(--border)}
  .mode {border:1px solid var(--border); border-radius:4px; padding:2px 6px}
  .tools,.controls {display:flex; gap:2px; align-items:center}
  .tools {opacity:0; transition:opacity .15s}
  article:hover .tools,article:focus-within .tools,.expanded .tools {opacity:1}
  .tools button.icon,.controls button.icon {padding:0; border:0; border-radius:4px; min-height:22px; width:22px; height:22px}
  .tools button.danger {color:var(--danger)}
  .controls button.icon {width:28px; height:28px}
  .details {display:grid; grid-column:2/-1; grid-template-columns:minmax(0,1fr); gap:8px; margin-top:8px; animation:open .2s ease-out}
  .raw strong {font-weight:500}
  .error {color:var(--danger); overflow-wrap:anywhere}
  dialog {width:min(420px,90vw)}
  article :global(.spin) {animation:spin 1s linear infinite}
  @keyframes spin {to {transform:rotate(360deg)}}
  @keyframes open {from {opacity:0; transform:translateY(-3px)}}
  @media (hover:none) {.tools {opacity:1}}
</style>
