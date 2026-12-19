<script lang="ts">
  import {onMount, untrack} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {Check, LoaderCircle, Pause, Play, RotateCcw, TriangleAlert, X} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import {changes, normalize} from './diff'
  import type {Entry} from './history'
  import type {Playback} from './playback.svelte'
  import Progress from './Progress.svelte'

  type Preview = {server: string; terms: string; needsConsent: boolean; imported: boolean}
  let {entry, player, close}: {entry: Entry; player: Playback; close: () => void} = $props()
  const l = $derived(app.l)
  const t = $derived(app.t)
  const submitted = $derived(!!entry.asrCorrectionId)
  const raw = $derived(normalize(entry.asrText))
  let text = $state(untrack(() => entry.asrCorrectedText || entry.asrText))
  const corrected = $derived(normalize(text))
  const diff = $derived(changes(raw, corrected))
  const duration = $derived(entry.audioDurationSec || entry.durationSec)
  let dialog: HTMLDialogElement
  let editor: HTMLTextAreaElement | undefined = $state()
  let preview = $state.raw<Preview>()
  let consent = $state(false)
  let busy = $state(false)
  let error = $state('')
  let refresh = $state(0)
  let active = false
  const imported = $derived(entry.correctionImported || preview?.imported || (submitted && !entry.correctionServer))
  const otherServer = $derived(submitted && !!preview && entry.correctionServer !== preview.server)
  const allowed = $derived(!busy && !!preview?.server && !imported && !otherServer && (submitted ||
    (entry.hasAudio && entry.workMode === 'server' && !!corrected && corrected !== raw && !!preview.terms && (!preview.needsConsent || consent))))

  onMount(() => {
    active = true
    dialog.showModal()
    if (!submitted) editor?.focus()
    if (entry.hasAudio) player.select(entry.id, duration)
    return () => { active = false; player.stop() }
  })

  $effect(() => {
    text
    if (editor) {
      editor.style.height = 'auto'
      editor.style.height = `${Math.min(200, editor.scrollHeight + editor.offsetHeight - editor.clientHeight)}px`
    }
  })

  $effect(() => {
    refresh
    app.prefs!['server.url']
    consent = false
    preview = undefined
    error = ''
    if (entry.correctionImported || (submitted && !entry.correctionServer) || (!submitted && !entry.hasAudio)) return
    let current = true
    invoke<Preview>('correction', {id: entry.id, action: 'preview'}).then(info => {
      if (current) preview = info
    }).catch(e => { if (current) error = String(e) })
    return () => { current = false }
  })

  async function confirm() {
    if (!allowed || !preview) return
    const shown = preview
    const id = entry.id
    const withdrawalId = entry.asrCorrectionId
    const checked = consent
    const original = raw
    busy = true
    error = ''
    try {
      // Re-check after the user has read the terms. Never transfer permission
      // to a different recipient or new terms, including after a restore.
      const current = await invoke<Preview>('correction', {id, action: 'preview'})
      if (!active) return
      if (original !== raw || withdrawalId !== entry.asrCorrectionId || imported || otherServer || (!withdrawalId && !entry.hasAudio)) {
        consent = false
        error = t('This record changed. Close and reopen it before continuing.', '这条记录已发生变化，请关闭后重新打开。')
        return
      }
      if (shown !== preview || current.server !== shown.server || current.terms !== shown.terms ||
          current.imported || (current.needsConsent && !shown.needsConsent)) {
        if (shown === preview) preview = current
        consent = false
        error = t('The destination or terms changed. Review them before continuing.', '接收服务器或条款已变更。请重新确认后再继续。')
        return
      }
      const destination = {id, server: shown.server, terms: shown.terms}
      if (withdrawalId) {
        await invoke('correction', {...destination, action: 'withdraw'})
      } else {
        await invoke('correction', {...destination, action: 'submit', text: corrected, consent: checked})
      }
      if (active) dialog.close()
      app.inform(withdrawalId ? t('Correction withdrawn', '识别纠正已撤回') : l('asrCorrection.submitted'))
      await app.refreshHistory().catch(app.error)
    } catch (e) {
      consent = false
      error = String(e)
    } finally { busy = false }
  }
</script>

<dialog bind:this={dialog} aria-labelledby="correction-title" onclose={close} oncancel={event => { if (busy) event.preventDefault() }}>
  <div class="row">
    <h2 id="correction-title">{l('asrCorrection.title')}</h2>
    <button class="icon" aria-label={l('common.close')} disabled={busy} onclick={() => dialog.close()}><X size={16}/></button>
  </div>
  {#if entry.hasAudio}
    <div class="actions audio">
      <button class="play" disabled={player.loading} aria-label={l(player.playing ? 'record.pause' : 'record.play')}
        onclick={() => player.toggle(entry.id, duration)}>
        {#if player.loading}<LoaderCircle class="spin" size={14}/>{:else if player.playing}<Pause size={14}/>{:else}<Play size={14}/>{/if}
      </button>
      <Progress {player}/>
    </div>
    {#if player.error}<small class="error" role="alert">{player.error}</small>{/if}
  {:else if !submitted}
    <div class="box notice"><TriangleAlert size={14}/>{l('asrCorrection.audioMissing')}</div>
  {/if}
  <div>
    <div class="row caption">
      <span>{l('asrCorrection.diffLabel')}</span>
      <span>{diff.count ? l('asrCorrection.diffCount', {count: diff.count}) : l('asrCorrection.diffNone')}</span>
    </div>
    <div class="diff box" aria-live="polite">{#if !raw && !corrected}{l('asrCorrection.diffEmpty')}{:else}{#each diff.parts as part}{part.same}{#if part.removed}<del>{part.removed}</del>{/if}{#if part.added}<ins>{part.added}</ins>{/if}{/each}{/if}</div>
  </div>
  <div>
    <div class="row caption">
      <label for="correction-text">{l('asrCorrection.correctedLabel')}</label>
      <button class="quiet reset" disabled={!diff.count || submitted || busy} onclick={() => text = entry.asrText}>
        <RotateCcw size={12}/>{l('asrCorrection.reset')}
      </button>
    </div>
    <textarea id="correction-text" rows="1" bind:this={editor} bind:value={text} readonly={submitted || busy}></textarea>
    <small>{l('asrCorrection.correctedHint')}</small>
  </div>

  {#if imported}
    <div class="box notice"><TriangleAlert size={14}/>{t('Imported correction. Withdraw it from the original installation on the original server.', '这条纠正由备份导入。请在原安装的应用中连接原服务器撤回。')}</div>
  {:else if otherServer}
    <div class="box notice"><TriangleAlert size={14}/>{t('To withdraw this correction, reconnect to the original server:', '要撤回这条纠正，请先重新连接原服务器：')} {entry.correctionServer}</div>
  {:else if preview}
    <div class="box terms">
      <strong>{t('Server:', '接收服务器：')} <bdi>{preview.server}</bdi></strong>
      {#if !submitted}
        <div>{t('This recording, the raw transcription, your corrected text and the hotwords used for it will be sent to this server.', '这次的录音、识别原文、你写的正确内容以及识别时用到的热词会发送至此服务器。')}</div>
        <div class="terms-text">{preview.terms}</div>
        {#if preview.needsConsent}
          <label class="notice"><input type="checkbox" bind:checked={consent} disabled={busy}/>{t('I agree to send this data to this server under the terms above.', '我同意按上述条款将这些数据发送至此服务器。')}</label>
        {/if}
      {/if}
    </div>
  {:else if !error && (submitted || entry.hasAudio)}
    <small role="status">{l('common.checking')}</small>
  {/if}
  {#if error}
    <div class="row error" role="alert">{error}{#if !preview}<button disabled={busy} onclick={() => refresh++}>{l('common.retry')}</button>{/if}</div>
  {/if}
  <div class="actions end">
    {#if submitted}
      <span class="good"><Check size={14}/>{l('asrCorrection.submittedWithId', {id: entry.asrCorrectionId!})}</span>
      {#if !imported && !otherServer}
        <button disabled={!allowed} onclick={confirm}>{busy ? l('common.processing') : l('asrCorrection.withdraw')}</button>
      {/if}
      <button class="primary" disabled={busy} onclick={() => dialog.close()}>{l('common.close')}</button>
    {:else}
      <button class="quiet" disabled={busy} onclick={() => dialog.close()}>{l('common.cancel')}</button>
      <button class="primary" disabled={!allowed} onclick={confirm}>{busy ? l('common.processing') : l('asrCorrection.submit')}</button>
    {/if}
  </div>
</dialog>

<style>
  dialog {width:min(620px,90vw); max-height:90vh; overflow:auto; overflow-wrap:anywhere}
  dialog > * + * {margin-top:12px}
  .caption,.notice,.error,.terms,.good {font-size:12px; line-height:18px}
  .caption {color:var(--muted); margin-bottom:4px}
  .caption label {color:var(--text)}
  .reset {padding:2px 6px; font-size:11px; min-height:20px}
  .play {width:32px; padding:0; flex:none}
  .audio {flex-wrap:nowrap}
  .box,textarea {border-radius:6px; padding:8px 10px; line-height:1.625; user-select:text; -webkit-user-select:text}
  .box {border:1px solid var(--border); background:color-mix(in srgb,var(--subtle) 50%, transparent)}
  .diff {white-space:pre-wrap; max-height:160px; overflow-y:auto}
  del,ins {padding:0 2px; border-radius:3px}
  del {background:color-mix(in srgb,var(--danger) 16%,transparent); color:var(--danger)}
  ins {background:color-mix(in srgb,var(--good) 16%,transparent); color:var(--good); text-decoration:none}
  textarea {display:block; width:100%; resize:none; overflow-y:auto; font-size:14px}
  small {font-size:11px; line-height:18px; margin-top:4px}
  .notice,.good {display:flex; align-items:flex-start; gap:8px}
  .terms {display:grid; gap:6px; color:var(--muted)}
  .terms strong,.terms label {color:var(--text)}
  .terms-text {white-space:pre-wrap; max-height:100px; overflow-y:auto}
  input[type=checkbox] {margin:2px 0 0; width:14px; height:14px; flex:none; accent-color:var(--primary)}
  .notice :global(svg) {color:var(--warn); margin-top:2px; flex:none}
  .good {align-items:center; margin-right:auto; min-width:0}
  .error {color:var(--danger)}
  .play :global(.spin) {animation:spin 1s linear infinite}
  @keyframes spin {to {transform:rotate(360deg)}}
</style>
