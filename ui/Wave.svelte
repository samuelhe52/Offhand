<script lang="ts">
  import { untrack } from 'svelte'
  import { Sparkles } from '@lucide/svelte'
  import { localize } from './strings'
  import { palette, type CustomWave } from './wave/colors'

  interface Props {
    wave: string
    custom: CustomWave
    width: string
    showTime: boolean
    elapsedMs: number
    level: number
    locale?: string
    phase?: 'preparing' | 'recording' | 'working' | 'notice'
    label?: string
    sparkle?: boolean
    warning?: boolean
  }

  let { wave, custom, width, showTime, elapsedMs, level, locale, phase, label, sparkle, warning }: Props = $props()
  const l = $derived(localize(locale))
  const count = $derived(width === 'short' ? 12 : width === 'medium' ? 18 : 24)
  // Native meter events replace the entire View. Palette work depends only on primitive changes.
  const mode = $derived(custom?.mode)
  const from = $derived(custom?.from)
  const to = $derived(custom?.to)
  const colors = $derived(palette(wave, count, mode, from, to))
  const seconds = $derived(Math.floor(elapsedMs / 1000))
  const left = $derived(Math.max(0, 300 - seconds))
  const countdown = $derived(showTime && left <= 60)
  const urgent = $derived(left <= 10)
  const visible = $derived(countdown ? count * 2 / 3 : count)
  const timer = $derived(countdown ? l('recording.remainingSeconds', { seconds: left })
    : `${phase ? seconds : (elapsedMs / 1000).toFixed(1)}s`)
  const estimate = $derived(seconds <= 5 ? 2 : seconds <= 15 ? 3 : seconds <= 30 ? 4
    : seconds <= 60 ? 5 : Math.min(13, 3 + Math.ceil(seconds / 60) * 2))

  // One peak per native frame. Keep a short history, not an oscillator: a silent
  // microphone stays flat. After stop the last samples fold into the progress track.
  const samples = new Float32Array(24)
  let last = -1
  let cursor = $state(-1)
  $effect.pre(() => {
    if (phase !== 'recording' && phase !== undefined) return
    const ms = elapsedMs, peak = Math.tanh(level * 1.7)
    if (last === -1 || ms <= last) samples.fill(peak)
    last = ms
    const next = (untrack(() => cursor) + 1) % samples.length
    samples[next] = peak
    cursor = next
  })

  function height(i: number) {
    const slot = (samples.length + cursor + 1 - visible + i) % samples.length
    const taper = 1 - 0.15 * Math.abs(2 * i / (visible - 1) - 1)
    return Math.max(3, 18 * samples[slot] * taper)
  }

  // Observe the natural content, never the animated shell. A new phase can take
  // over mid-spring without squeezing text or restarting the progress animation.
  function morph(content: HTMLElement) {
    const pill = content.parentElement!
    const reduce = matchMedia('(prefers-reduced-motion: reduce)')
    const spring = 'linear(0, .106, .32, .543, .728, .862, .948, .996, 1.019, 1.025, 1.024, 1.018, 1.013, 1.008, 1.004, 1)'
    const easing = CSS.supports('animation-timing-function', spring) ? spring : 'cubic-bezier(.16,1,.3,1)'
    let previous: number | undefined
    let animation: Animation | undefined
    const observer = new ResizeObserver(([entry]) => {
      const target = entry.contentRect.width
      const start = animation?.playState === 'running' ? parseFloat(getComputedStyle(pill).width) : previous
      previous = target
      animation?.cancel()
      if (start === undefined || Math.abs(target - start) < 1 || reduce.matches) return
      animation = pill.animate({ width: [`${start}px`, `${target}px`] }, { duration: 500, easing })
    })
    observer.observe(content)
    return () => { observer.disconnect(); animation?.cancel() }
  }
</script>

<div class={{ pill: true, preview: !phase, cleaning: phase === 'recording' && sparkle }}>
  <span class="cleanup" style:color={colors.progress} aria-hidden="true"><Sparkles size={14} strokeWidth={2.2} /></span>
  <div class="measure" {@attach morph}>
    {#if phase === 'preparing'}
      <span class="waiting" aria-hidden="true"><i></i><i></i><i></i></span>
    {:else if phase === 'notice'}
      <span class={{ notice: true, warning }} title={label}>{label}</span>
    {:else}
      {#if phase !== 'working' || cursor >= 0}
        <div class={{ bars: true, fold: phase === 'working' }} aria-hidden="true"
          style:--scale={48 / (visible * 4.5 - 2)}>
          {#each colors.bars as color, i}
            {#if i < visible}
              <i style:background={color} style:--height={height(i)}></i>
            {/if}
          {/each}
        </div>
      {/if}
      {#if phase === 'working'}
        <div class={{ work: true, folded: cursor >= 0 }} style:color={colors.progress} style:--estimate="{estimate}s">
          <div class="track" aria-hidden="true"><div class="fill"><div></div></div></div>
          {#if sparkle}<span class="spark"><Sparkles size={14} strokeWidth={2.2} aria-hidden="true" /></span>{/if}
          <span>{label}</span>
        </div>
      {:else if showTime}
        <time class={{ countdown, urgent }} style:color={urgent ? '#fb923c' : countdown ? '#fbbf24' : colors.timer}>{timer}</time>
      {/if}
    {/if}
  </div>
</div>

<style>
  .pill {
    position: relative; box-sizing: content-box; width: max-content; max-width: calc(100vw - 48px);
    padding: 9px 16px; overflow: hidden; border-radius: 999px; white-space: nowrap;
    background: #0b0b0c; color: white; font-size: 12px; line-height: 16px;
    box-shadow: inset 0 0 0 1px #ffffff1a, 0 2px 6px #0003;
  }
  .preview { box-shadow: inset 0 0 0 1px #ffffff1a, 0 5px 12px #0004 }
  .measure, .waiting, .bars, .work, .spark { display: flex; align-items: center }
  .measure { width: max-content; max-width: calc(100vw - 48px); height: 20px }
  /* Keep the animated gap outside the width observed by morph. */
  .pill.cleaning { padding-left: 36px }
  .cleanup {
    position: absolute; left: 16px; top: 12px; display: flex; pointer-events: none;
    opacity: 0; transform: translateX(-14px) scale(.45) rotate(-20deg);
  }
  .cleaning .cleanup { opacity: 1; transform: none }
  .waiting { gap: 3px; width: 16px; justify-content: center }
  i { display: block; border-radius: 999px }
  .waiting i { width: 3px; height: 3px; background: #666 }
  .notice { overflow: hidden; text-overflow: ellipsis }
  .warning { color: #f87171; font-weight: 600 }
  .bars { gap: 2px; height: 20px; transform-origin: left center }
  .bars i { width: 2.5px; height: calc(1px * var(--height)); opacity: calc(.7 + var(--height) / 60) }
  .fold { position: absolute; left: 16px; visibility: hidden }
  time { margin-left: 6px; font: 12px/16px ui-monospace, 'SFMono-Regular', Consolas, monospace; font-variant-numeric: tabular-nums }
  .countdown { font-weight: 600 }
  .work { gap: 4px }
  .track { position: relative; width: 48px; height: 4px; margin-right: 4px; border-radius: 4px; background: #ffffff1a; overflow: hidden }
  .fill, .fill div { height: 100%; transform-origin: left }
  .fill { transform: scaleX(.86) }
  .fill div { background: currentColor; border-radius: 4px }
  @media (prefers-reduced-motion: no-preference) {
    .pill { animation: appear 120ms ease-out; transition: padding-left .26s cubic-bezier(.22,1,.36,1) }
    .cleanup { transition: opacity .15s ease-out, transform .26s cubic-bezier(.22,1,.36,1) }
    .cleaning .cleanup { transition-delay: .04s, 0s }
    .waiting i { animation: pulse .8s ease-in-out infinite }
    .waiting i:nth-child(2) { animation-delay: .11s }
    .waiting i:nth-child(3) { animation-delay: .22s }
    .bars:not(.fold) { animation: reveal .28s cubic-bezier(.16,1,.3,1) }
    .bars i { transition: height 50ms ease-out, opacity 50ms ease-out }
    .fold { animation: fold .32s cubic-bezier(.32,.72,0,1) }
    .fold i { animation: flatten .2s ease-out forwards }
    .urgent, .warning { animation: breathe 2.4s ease-in-out infinite }
    .work, .notice { animation: reveal .26s ease-out .05s backwards }
    .work.folded { animation-delay: .17s }
    .fill { animation: estimate var(--estimate) cubic-bezier(.25,.6,.3,1) backwards }
    .fill div { animation: creep 45s cubic-bezier(.1,.6,.3,1) var(--estimate) forwards }
    .track::after {
      content: ''; position: absolute; inset: 0 auto 0 0; width: 40%;
      background: linear-gradient(90deg, transparent, #ffffff8c, transparent);
      animation: sheen 1.6s ease-in-out var(--estimate) infinite backwards;
    }
    .spark { animation: glint 1.8s ease-in-out infinite }
  }
  @keyframes appear { from { opacity: .82; transform: scale(.94) } }
  @keyframes pulse { 0%,100% { opacity: .32; transform: scale(.86) } 50% { opacity: .82 } }
  @keyframes reveal { from { opacity: 0; filter: blur(3px) } }
  @keyframes fold {
    0% { visibility: visible; opacity: 1; transform: scaleX(1) }
    65% { visibility: visible; opacity: 1; transform: scaleX(var(--scale)) }
    100% { visibility: hidden; opacity: 0; transform: scaleX(var(--scale)) }
  }
  @keyframes flatten { to { height: 4px } }
  @keyframes breathe { 50% { opacity: .62 } }
  @keyframes estimate { from { transform: scaleX(0) } }
  @keyframes creep { to { transform: scaleX(1.15) } }
  @keyframes sheen { from { transform: translateX(-100%) } to { transform: translateX(250%) } }
  @keyframes glint { 50% { opacity: .55; transform: scale(.8) rotate(18deg) } }
</style>
