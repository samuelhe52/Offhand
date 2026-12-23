<script lang="ts">
  import { onMount } from 'svelte'
  import { invoke } from '@tauri-apps/api/core'
  import { listen } from '@tauri-apps/api/event'
  import { Sparkles, Square, X } from '@lucide/svelte'
  import { translator, type View } from './desktop.svelte'
  import { localize } from './strings'
  import Wave from './Wave.svelte'
  import Result from './wave/Result.svelte'

  let view = $state.raw<View>()
  let issue = $state('')
  const locale = $derived(view?.locale)
  const t = $derived(translator(locale))
  const l = $derived(localize(locale))
  const phase = $derived(view?.phase ?? 'idle')
  const action = $derived(view?.action)
  const detail = $derived(view?.detail ?? '')
  const result = $derived(['answer', 'paste', 'translation_error', 'error', 'timeout'].includes(phase))
  const recording = $derived(phase === 'recording')
  const working = $derived(phase === 'processing' || phase === 'grace' || phase === 'inserting')
  const notice = $derived(!recording && !working && phase !== 'preparing')
  const cleanup = $derived(action === 'dictate' && detail === 'ai')
  const closeLabel = $derived(l(notice ? 'window.close' : 'common.cancel'))
  const stopLabel = $derived(t('Stop', '停止'))
  const mode = $derived.by(() => {
    if (!recording && !working) return ''
    if (action === 'ask') return l('overlay.modeAsk')
    if (action !== 'translate') return ''
    if (!detail) return l('voiceActions.translate.title')
    try {
      const language = new Intl.DisplayNames(t('en', 'zh-CN'), { type: 'language' }).of(detail)
      return l('overlay.modeTranslate', { language: language ?? detail })
    } catch { return l('voiceActions.translate.title') }
  })
  const label = $derived.by(() => {
    switch (phase) {
      case 'preparing': return t('Preparing', '准备中')
      case 'recording': return view?.cleanup ? `${l('overlay.listening')} · ${l('titleBar.aiCleanup')}` : l('overlay.listening')
      case 'grace': {
        const waiting = l('overlay.awaitingLateResult')
        return view?.remaining ? `${waiting} · ${l('recording.remainingSeconds', { seconds: view.remaining })}` : waiting
      }
      case 'processing':
        if (action === 'ask') return l('overlay.asking')
        if (action === 'translate') return l('overlay.translating')
        return l(cleanup ? 'overlay.processingAi' : 'overlay.processing')
      case 'inserting': return t('Inserting', '正在插入')
      case 'muted': return l('overlay.warnMicMuted')
      case 'empty': return l('overlay.toastNoText')
      case 'interrupted': return t('Recording interrupted', '录音已中断')
      default: return ''
    }
  })

  // A click-through window receives no pointerenter. Query only while visible,
  // and restore interaction over the actual controls, not the surrounding glass.
  $effect(() => {
    if (phase === 'idle') return
    const selector = result ? '#app > :first-child' : '.controls, .controls button'
    let active=true, timer:number, previous:boolean|undefined
    async function track() {
      const rects=Array.from(document.querySelectorAll(selector),el=>{
        const {left,top,right,bottom}=el.getBoundingClientRect()
        return [left,top,right,bottom]
      })
      try { previous=await invoke<boolean>('overlay_hit',{rects,ratio:devicePixelRatio,previous}) }
      catch { previous=undefined }
      if(active)timer=window.setTimeout(track,32)
    }
    void track()
    return ()=>{active=false;clearTimeout(timer)}
  })

  onMount(() => {
    let disposed = false
    const subscription = listen<View>('session', ({ payload }) => {
      if (disposed || (view && payload.turn < view.turn)) return
      if (view?.turn !== payload.turn || view.phase !== payload.phase) issue = ''
      view = payload
    })
    // Subscribe first. A meter/phase event received during the snapshot request wins.
    subscription.then(async () => {
      if (disposed || view) return
      const initial = await invoke<View>('session')
      if (!disposed) view ??= initial
    }).catch(error => console.error('Overlay session:', error))
    return () => {
      disposed = true
      void subscription.then(off => off(), () => {})
    }
  })

  async function command(action: 'stop' | 'cancel' | 'dismiss') {
    if (!view) return
    const turn = view.turn
    const current = view.phase
    try { await invoke('command', { action, turn }) }
    catch (error) {
      if (view.turn === turn && view.phase === current) issue = String(error)
    }
  }
</script>

<svelte:window onmousedown={event => {
  if (event.target instanceof Element && event.target.closest('button')) event.preventDefault()
}} />
{#if view && phase !== 'idle'}
  {#key view.turn}
    {#if result}
      {#key phase}
        <Result {view} close={() => command('dismiss')} />
      {/key}
    {:else}
      <div class="indicator" role="status" aria-label={label}>
        {#if mode}
          <div class="mode"><Sparkles size={14} aria-hidden="true" /><span>{mode}</span></div>
        {/if}
        {#if recording && view.caption}
          <div class="caption">
            <strong>{l('overlay.liveCaption')}</strong>
            <div><span dir="auto">{view.caption}<i></i></span></div>
          </div>
        {/if}
        <div class="controls">
          <button class="cancel" title={closeLabel} aria-label={closeLabel} onclick={() => command(notice ? 'dismiss' : 'cancel')}>
            <X size={14} />
          </button>
          <Wave wave={view.wave} custom={view.custom} width={view.width} showTime={view.showTime}
            elapsedMs={view.elapsedMs} level={view.level} {locale} {label}
            phase={recording ? 'recording' : working ? 'working' : notice ? 'notice' : 'preparing'}
            sparkle={recording ? view.cleanup === true : phase === 'processing' && (cleanup || action === 'ask' || action === 'translate')}
            warning={phase === 'muted' || phase === 'interrupted'} />
          {#if recording}
            <button class="stop" title={stopLabel} aria-label={stopLabel} onclick={() => command('stop')}>
              <Square size={11} fill="currentColor" />
            </button>
          {/if}
        </div>
      </div>
    {/if}
    {#if issue}<div class="issue" role="alert">{issue}</div>{/if}
  {/key}
{/if}

<style>
  :global(html), :global(body), :global(#app) { background: transparent; overflow: hidden; margin: 0 }
  :global(body) {
    color: white; font: 14px/20px -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;
    -webkit-font-smoothing: antialiased; -webkit-user-select: none; user-select: none;
  }
  :global(*) { box-sizing: border-box }
  :global(#app) { display: flex; align-items: flex-end; justify-content: center; height: 100vh; padding: 0 8px 8px }
  :global(button) { border: none; padding: 0; background: none; font: inherit; color: inherit; cursor: pointer }
  :global(button:disabled) { cursor: default }
  .indicator { display: flex; flex-direction: column; align-items: center; gap: 5px; max-width: 100% }
  .controls { position: relative; max-width: 100% }
  .controls button, .mode, .caption, .issue {
    border: 1px solid #ffffff1a; background: #0b0b0c; box-shadow: 0 2px 6px #0003;
  }
  .mode {
    display: flex; gap: 6px; align-items: center; justify-content: center; max-width: 100%;
    height: 22px; padding: 0 10px; font-size: 12px; font-weight: 500; border-radius: 99px;
    background: rgba(11, 11, 12, .94);
  }
  .mode span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap }
  .caption { position: relative; max-width: 100%; border-radius: 16px; padding: 7px 16px }
  .caption::after {
    content: ''; position: absolute; left: 50%; bottom: -7px; transform: translateX(-50%);
    border-inline: 7px solid transparent; border-top: 7px solid #0b0b0c;
  }
  .caption strong { display: block; font-size: 10px; line-height: 14px; font-weight: 500; color: #999; letter-spacing: .18em; margin-bottom: 4px }
  .caption div { display: flex; flex-direction: column; justify-content: end; overflow: hidden; max-height: 72px }
  .caption span { flex: none; line-height: 24px; overflow-wrap: anywhere; white-space: pre-wrap }
  .caption i { display: inline-block; width: 2px; height: 1.05em; margin-left: 2px; vertical-align: middle; background: white; border-radius: 2px }
  .controls button {
    position: absolute; z-index: 1; top: 6px; width: 26px; height: 26px; display: grid; place-items: center;
    border-radius: 50%; opacity: 0; transition: opacity .12s ease, background .12s;
  }
  .controls:hover button, .controls:focus-within button { opacity: 1; pointer-events: auto }
  .controls button:hover { background: #363638 }
  .cancel { right: min(100%, calc(50vw + 50% - 34px)) }
  .stop { left: min(100%, calc(50vw + 50% - 34px)) }
  .issue { position: absolute; top: 2px; max-width: calc(100vw - 16px); padding: 2px 8px; border-radius: 8px; color: #fca5a5; font-size: 12px }
  @media (prefers-reduced-motion: no-preference) { .caption i { animation: blink 1.1s ease-in-out infinite } }
  @keyframes blink { 50% { opacity: 0 } }
</style>
