<script lang="ts">
  import { untrack } from 'svelte'
  import type { Config, Copy } from '../data'
  import Icon from '../Icon.svelte'
  import Overlay from '../Overlay.svelte'
  import { Session } from './session.svelte'

  let { t, config }: { t: Copy; config: Config | null | undefined } = $props()
  const demo = new Session(untrack(() => t))
  let d = $derived(t.demo)
  let section: HTMLElement
  let player = $state<HTMLAudioElement>()!
  let paused = $state(true)
  let current = $state(0)
  let duration = $state(0)
  let speed = $state(1)
  let copied = $state(false)
  let copyTimer: number
  let recording = $derived(demo.phase === 'recording')
  let allowed = $derived(recording || demo.phase === 'ready' || demo.phase === 'retry')
  let time = (seconds: number) => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, '0')}`

  $effect(() => {
    const state = config
    if (state === undefined) return
    let disconnect = untrack(() => demo.initialize(state, section))
    const hide = () => { disconnect?.(); demo.destroy() }
    const show = (event: PageTransitionEvent) => {
      if (event.persisted) disconnect = demo.initialize(state, section)
    }
    window.addEventListener('pagehide', hide)
    window.addEventListener('pageshow', show)
    return () => {
      window.removeEventListener('pagehide', hide)
      window.removeEventListener('pageshow', show)
      window.clearTimeout(copyTimer)
      hide()
    }
  })

  async function copy() {
    try {
      await navigator.clipboard.writeText(demo.text)
      copied = true
      window.clearTimeout(copyTimer)
      copyTimer = window.setTimeout(() => copied = false, 1800)
    } catch {
      const range = document.createRange()
      range.selectNodeContents(document.getElementById('resultText')!)
      getSelection()?.removeAllRanges()
      getSelection()?.addRange(range)
    }
  }
</script>

<section class="band tinted" id="demo" bind:this={section} aria-labelledby="demo-title">
  <div class="wrap split">
    <div class="intro">
      <h2 id="demo-title">{d.title}</h2>
      <p>{d.lead}</p>
      <ul class="points">
        {#each d.points as [icon, label], i}
          {#if i !== 0 || (config?.web_demo?.llm_enabled ?? true)}
            <li><span><Icon name={icon} /></span>
              {#if i === 1 && demo.limit !== 300}
                {t.lang === 'en' ? `Up to ${demo.limit} seconds per take` : `一次最长 ${demo.limit} 秒`}
              {:else}{label}{/if}
            </li>
          {/if}
        {/each}
      </ul>
    </div>
    <div class="window">
      <div class="caption"><img src="/logo-72.png" width="14" height="14" alt=""/>{d.window}<span class="chrome" aria-hidden="true">−　□　×</span></div>
      <div class="body">
        <div class="controls">
          <button id="recordButton" class={{recording}} disabled={!allowed} aria-label={recording ? t.messages['demo.stop'] : d.start}
            onclick={() => { if (recording) demo.stop(); else { player?.pause(); void demo.start() } }}>
            <Icon name={recording ? 'square' : 'mic'} size={recording ? 20 : 26} filled={recording}/>
          </button>
          <Overlay bars={demo.bars} timer={demo.timer} urgent={demo.urgent}/>
          <p role="status" id="stateText"><i class={{recording, ready: demo.status === 'status.ready'}}></i>{t.messages[demo.status]}</p>
        </div>
        <div class="results">
          <div class="row"><b>{demo.ai ? t.messages['result.labelAi'] : d.resultLabel}</b>
            {#if demo.text}
              <button id="copyResult" aria-label={copied ? t.messages['copy.copied'] : d.copy} title={d.copy} onclick={copy}><Icon name={copied ? 'check' : 'copy'} /></button>
            {/if}
          </div>
          <p id="resultText" class={{quiet: !demo.text}} aria-live="polite">{demo.text || demo.info || d.placeholder}</p>
          {#if demo.text && demo.info}<p class="quiet">{demo.info}</p>{/if}
          {#if demo.failedCleanup}<p class="failure">{t.messages['result.aiFailed']}</p>{/if}
          {#if demo.raw}<div class="raw"><b>{d.rawLabel}</b><p>{demo.raw}</p></div>{/if}
          <small>{demo.timings.join(' · ')}</small>
          {#if demo.playback}
            <audio bind:this={player} src={demo.playback} bind:paused bind:currentTime={current} bind:duration bind:playbackRate={speed}
              onloadedmetadata={() => { current = 0; paused = true }}></audio>
            <div class="row play">
              <button aria-label={d.play} aria-pressed={!paused} onclick={() => paused = !paused}><Icon name={paused ? 'play' : 'pause'} filled/></button>
              <input aria-label={d.play} type="range" min="0" max={duration || 0} step="0.01" bind:value={current} />
              <small>{time(current || 0)} / {time(duration || 0)}</small>
            </div>
            <div class="row tools">
              <div role="group" aria-label={d.speed}>
                {#each [.75, 1, 1.5, 2] as rate}
                  <button aria-pressed={speed === rate} onclick={() => speed = rate}>{rate}×</button>
                {/each}
              </div>
              <a href={demo.playback} download="sayit_{Date.now()}.wav" title={d.downloadAudio} aria-label={d.downloadAudio}><Icon name="download" /></a>
              {#if allowed}<button class="again" onclick={() => demo.clear()}><Icon name="rotate-ccw" size={14}/>{d.again}</button>{/if}
            </div>
          {/if}
        </div>
      </div>
      <noscript>{d.noscript}</noscript>
    </div>
  </div>
</section>

<style>
  .split { grid-template-columns:minmax(0,4fr) minmax(0,7fr); gap:clamp(28px,4vw,56px) }
  .window { border:1px solid var(--line); background:white; border-radius:12px; box-shadow:var(--window-shadow); overflow:hidden }
  .caption { display:flex; align-items:center; gap:10px; font-size:12px; padding:10px 16px; border-bottom:1px solid var(--line) }
  .chrome { margin-left:auto; font-size:14px }
  .body { display:grid; grid-template-columns:200px minmax(0,1fr); min-height:300px }
  .controls { display:flex; align-items:center; justify-content:center; flex-direction:column; padding:32px 20px; gap:18px; background:#fafafa; border-right:1px solid var(--line) }
  .controls p { text-align:center; font-size:13px; color:var(--sub) }
  i { display:inline-block; margin-right:6px; width:7px; height:7px; border-radius:50%; background:#a1a1aa }
  .ready { background:#16a34a }
  #recordButton { width:76px; height:76px; background:var(--ink); color:white; display:grid; place-items:center; border-radius:50%; box-shadow:0 12px 24px -12px #09090bb0 }
  #recordButton:disabled { background:#d4d4d8; box-shadow:none }
  #recordButton.recording,.recording { background:#dc2626; animation:ring 1.4s ease-out infinite }
  @keyframes ring { from { box-shadow:0 0 0 0 #dc262660 } to { box-shadow:0 0 0 16px transparent } }
  .results { padding:24px; overflow-wrap:anywhere }
  .results p { white-space:pre-wrap; line-height:1.7; margin-block:10px }
  .row { display:flex; justify-content:space-between; align-items:center; gap:8px; min-height:30px }
  b,.quiet,small,.raw { color:var(--sub); font-size:14px }
  small { font-size:12px }
  .failure { color:#b45309; font-size:13px }
  .raw,.play { margin-top:16px; padding-top:14px; border-top:1px solid var(--line) }
  .row :is(a,button) { display:inline-flex; align-items:center; justify-content:center; min-height:30px; gap:6px; padding-inline:7px; border-radius:6px; font-size:13px }
  .row :is(a,button):hover,[aria-pressed=true] { background:var(--muted) }
  input { min-width:0; flex:1; accent-color:var(--ink) }
  .tools { flex-wrap:wrap; margin-top:8px }
  .again { border:1px solid var(--line) }
  @media(max-width:1080px) { .split { grid-template-columns:1fr } }
  @media(max-width:650px) { .body { grid-template-columns:1fr } .controls { border:0; border-bottom:1px solid var(--line); gap:12px } .results { padding:16px } }
</style>
