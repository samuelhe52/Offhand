<script lang="ts">
  import { untrack } from 'svelte'
  import type { Copy } from '../data'
  import Icon from '../Icon.svelte'
  import Overlay from '../Overlay.svelte'

  let { t, sheet = $bindable(), theme = $bindable(), language = $bindable(), close }:
    { t: Copy; sheet: string; theme: string; language: string; close: () => void } = $props()
  let s = $derived(t.app.settings)
  let general = $derived(s.general)
  let look = $derived(s.appearance)
  let stats = $derived(s.stats)
  let diag = $derived(s.diag)
  let body: HTMLDivElement
  let closeButton: HTMLButtonElement
  let wave = $state('rainbow')
  let length = $state('short')
  let prefs = $state<Record<string,boolean>>({ duration:true, stream:true, launch:true, history:true,
    ...Object.fromEntries(untrack(() => general.prefs.items.map((item,i) => [String(i),item.enabled]))) })
  let keys = $state(untrack(() => general.shortcuts.items.map(item => item[2])))
  let listening = $state(-1)
  let mic = $state(0)
  let retention = $state(1)
  let testing = $state(false)
  let checking = $state(false)
  let level = $state('all')
  let fullLog = $state(false)
  let filtered = $derived(diag.log.filter(([kind]) => level === 'all' || kind === level))
  let hoursMax = $derived(Math.max(...stats.hours))

  $effect(() => {
    if (!sheet) return
    body.scrollTop = 0
    closeButton.focus({preventScroll:true})
    return () => { listening = -1; testing = false; checking = false }
  })

  function shortcut(e: KeyboardEvent, i: number) {
    if (listening !== i) return
    e.preventDefault()
    e.stopPropagation()
    if (e.key !== 'Escape') {
      const parts = []
      if (e.ctrlKey) parts.push(e.code === 'ControlRight' ? 'Right Ctrl' : 'Ctrl')
      if (e.altKey) parts.push(e.code === 'AltRight' ? t.app.home.subtitle[1] : 'Alt')
      if (e.shiftKey) parts.push('Shift')
      if (e.metaKey) parts.push('Win')
      if (!['Shift','Control','Alt','AltGraph','Meta'].includes(e.key)) parts.push(e.key.length === 1 ? e.key.toUpperCase() : e.key)
      if (parts.length) keys[i] = parts.join(' + ')
    }
    listening = -1
  }

  $effect(() => {
    if (!testing) return
    const timer = window.setTimeout(() => testing = false, 2400)
    return () => window.clearTimeout(timer)
  })

  $effect(() => {
    if (!checking) return
    const timer = window.setTimeout(() => checking = false, 350 + diag.rows.length * 220)
    return () => window.clearTimeout(timer)
  })
</script>

<svelte:window onkeydown={event => { if (sheet && event.key === 'Escape') close() }}/>

{#snippet toggle(key: string, label: string, desc: string)}
  <div class="line row"><div>{label}<small>{desc}</small></div>
    <button role="switch" aria-label={label} aria-checked={prefs[key]} onclick={() => prefs[key] = !prefs[key]}></button>
  </div>
{/snippet}
{#snippet choices(items: string[][], selected: string, pick: (id:string) => void)}
  <div class="grid thirds">
    {#each items as [id,label]}
      <button class="choice option" aria-pressed={selected === id} onclick={() => pick(id)}>
        <span class="radio"></span>{label}
        {#if items !== look.lengths}<span class="swatch" data-kind={id}></span>{/if}
      </button>
    {/each}
  </div>
{/snippet}
{#snippet chart(title: string, data: (string|number)[][], unit = '%', max = 100)}
  <div class="card"><h4>{title}</h4>
    {#each data as [label,value]}
      <div class="bar"><span>{label}</span><meter value={Number(value)} {max} aria-label={String(label)}></meter>{value}{unit}</div>
    {/each}
  </div>
{/snippet}

<div class="shade" hidden={!sheet}>
  <button class="backdrop" aria-label={s.close} tabindex="-1" onclick={close}></button>
  <div class="sheet" role="dialog" aria-label={general.title}>
    <nav aria-label={general.title}>
      {#each s.nav as [id,label,icon]}
        <button aria-label={label} aria-current={sheet === id ? 'page' : undefined} title={label} onclick={() => sheet = id}><Icon name={icon}/><span>{label}</span></button>
      {/each}
    </nav>
    <button bind:this={closeButton} aria-label={s.close} class="icon close" onclick={close}><Icon name="x"/></button>
    <div class="workspace" bind:this={body}>
      {#if sheet === 'general'}
        <h3>{general.title}</h3>
        <div class="card">
          <h4>{general.language.title}</h4><small>{general.language.hint}</small>
          <select aria-label={general.language.title} bind:value={language}>
            {#each general.language.options as label}<option value={label === 'English' ? 'en' : 'zh-CN'}>{label}</option>{/each}
          </select>
        </div>
        <div class="card"><h4>{general.shortcuts.title}</h4><small>{general.shortcuts.esc}</small>
          {#each general.shortcuts.items as [label,desc],i}
            <div class="line row"><div>{label}<small>{desc}</small></div>
              <button class="action" aria-label={label} onclick={() => listening = i} onkeydown={e => shortcut(e,i)} onblur={() => listening = -1}>{listening === i ? '…' : keys[i]}</button>
            </div>
          {/each}
        </div>
        <div class="card"><h4>{general.mic.title}</h4>
          <div class="row"><select aria-label={general.mic.label} bind:value={mic}>
            {#each general.mic.options as item,i}<option value={i}>{item}</option>{/each}
          </select>
          <button class="action" disabled={testing} onclick={() => testing = true}><Icon name="mic"/>{testing ? general.mic.testing : general.mic.test}</button></div>
          <div class={['meter',{testing}]}></div>
        </div>
        <div class="card"><h4>{general.prefs.title}</h4>
          {#each general.prefs.items as item,i}{@render toggle(String(i),item.label,item.description)}{/each}
        </div>
        <div class="card"><h4>{general.app.title}</h4>{@render toggle('launch',general.app.item[0],general.app.item[1])}</div>
        <div class="card">{@render toggle('history',general.history.title,general.history.desc)}</div>
        <div class="card row"><div>{general.audio.title}<small>{general.audio.desc}</small></div>
          <select aria-label={general.audio.label} bind:value={retention}>
            {#each general.audio.options as item,i}<option value={i}>{item}</option>{/each}
          </select>
        </div>
      {:else if sheet === 'appearance'}
        <h3>{look.title}</h3>
        <div class="card"><h4>{look.themeTitle}</h4>{@render choices(look.themes,theme,id => theme = id)}</div>
        <div class="card"><h4>{look.overlayTitle}</h4>
          <p>{look.waveLabel}</p>{@render choices(look.waves,wave,id => wave = id)}
          <p>{look.lengthLabel}</p>{@render choices(look.lengths,length,id => length = id)}
          {@render toggle('duration',look.durationTitle,look.durationDesc)}
          {@render toggle('stream',look.streamTitle,look.streamDesc)}
          <div class="preview">
            <Overlay {wave} animate count={length === 'short' ? 12 : length === 'medium' ? 18 : 24} timer={prefs.duration ? '3s' : ''}
              label={t.overlay.live} caption={prefs.stream ? look.previewText : ''}/>
            <small>{look.preview}</small>
          </div>
        </div>
      {:else if sheet === 'stats'}
        <h3>{stats.title}</h3><p>{stats.since}</p>
        <div class="grid kpis">{#each stats.cards as [label,value]}<div class="card"><small>{label}</small><strong>{value}</strong></div>{/each}</div>
        <div class="card"><h4>{stats.hoursTitle}</h4>
          <div class="hours">{#each stats.hours as count,i}<i title="{i}:00 · {count}" style:height="{Math.max(4,100 * count / hoursMax)}%"></i>{/each}</div>
          <div class="row">{#each stats.buckets as bucket}<small>{bucket}</small>{/each}</div>
        </div>
        <div class="grid">{@render chart(stats.modeTitle,stats.modes)}{@render chart(stats.presetTitle,stats.presets)}</div>
        {@render chart(stats.appsTitle,stats.apps,stats.timesUnit,Number(stats.apps[0][1]))}
      {:else if sheet === 'diag'}
        <h3>{diag.title}</h3>
        <div class="card">
          <div class="row"><h4>{diag.statusTitle}</h4><button class="action" disabled={checking} onclick={() => checking = true}><Icon name="refresh-cw"/>{checking ? diag.checking : diag.refresh}</button></div>
          {#each diag.rows as [label,value],i}
            <div class={['health',{checking}]} style:animation-delay="{i * 220}ms"><Icon name="circle-check"/>{label}<small>{value}</small></div>
          {/each}
        </div>
        <div class="card"><h4>{diag.faqTitle}</h4>
          <details><summary>{diag.faq.q}</summary>
            <ol>{#each diag.faq.items as [lead,rest]}<li><strong>{lead}</strong>{rest}</li>{/each}</ol>
            <small>{diag.faq.footer}</small>
          </details>
        </div>
        <div class="card">
          <div class="row"><div><h4>{diag.logTitle}</h4><small>{diag.logHint}</small></div>
            <div class="segment">{#each diag.logTabs as [id,label]}<button aria-pressed={level === id} onclick={() => level = id}>{label}</button>{/each}</div>
            <button class="icon" aria-label={diag.openFolder} aria-expanded={fullLog} onclick={() => fullLog = !fullLog}><Icon name="folder"/></button>
          </div>
          <pre class={{fullLog}}>{#each filtered as [kind,text]}<span data-level={kind}>{text}</span>{/each}</pre>
        </div>
      {/if}
    </div>
  </div>
</div>

<style>
  .shade,.backdrop { position:absolute; inset:0; display:grid; place-items:center }
  .backdrop { background:#09090b66; width:100%; height:100% }
  .sheet { display:grid; position:relative; grid-template-columns:162px minmax(0,1fr); background:var(--surface); width:94%; height:91%; border-radius:12px; overflow:hidden; box-shadow:var(--window-shadow) }
  .close { position:absolute; top:12px; right:18px }
  .workspace { min-height:0 }
  .card > select,.card > p,.card h4 + .row { margin-top:14px }
  .line { margin-top:12px; border-top:1px solid var(--border); padding-top:12px }
  .line:first-child { margin:0; border:none; padding:0 }
  .meter,.hours { margin-top:12px; display:flex; align-items:end; gap:4px; height:94px }
  .meter { background:var(--soft); height:5px }
  .meter,.hours i { border-radius:3px }
  .hours i { background:var(--accent); flex:1 }
  .testing::after { content:''; height:100%; background:#22c55e; animation:test .67s linear infinite alternate }
  @keyframes test { 0%,70% { width:14% } 40%,100% { width:78% } }
  .bar { display:grid; grid-template-columns:2fr 1fr auto; align-items:center; gap:8px; font-size:12px; margin-top:8px }
  meter { width:100% }
  .preview { margin-top:20px; display:grid; justify-items:center; padding:20px; background:var(--soft); border-radius:8px; gap:8px }
  .option { display:flex; align-items:center; gap:6px; font-size:13px }
  .radio { width:13px; height:13px; border-radius:50%; border:1px solid var(--secondary); flex:none }
  [aria-pressed=true] .radio { border:4px solid var(--accent) }
  .swatch { margin-left:auto; width:26px; height:14px; background:#eee; border-radius:4px; box-shadow:inset 0 0 0 1px #8885 }
  [data-kind=warm] { background:#e6c6ac }
  [data-kind=dark] { background:#18181b }
  [data-kind=blue] { background:#38bdf8 }
  [data-kind=rainbow] { background:linear-gradient(90deg,#4ade80,#facc15,#f87171) }
  .health { display:flex; gap:8px; align-items:center; margin-top:12px }
  .health small { margin-left:auto; text-align:right }
  .health :global(svg) { color:#16a34a }
  .checking { animation:reveal .35s backwards }
  @keyframes reveal { from { opacity:.25 } }
  summary { margin-top:12px; cursor:pointer }
  ol { list-style:decimal; padding:10px 18px }
  pre { margin-top:12px; font:11px/1.8 var(--mono); background:var(--soft); padding:12px; white-space:pre-wrap; max-height:120px; overflow:auto }
  pre.fullLog { max-height:none }
  pre span { display:block }
  [data-level=error] { color:#ef4444 }
  [data-level=warn] { color:#d97706 }
  @media(max-width:760px) { .sheet { width:98%; height:96%; grid-template-columns:42px minmax(0,1fr) } .preview { padding:8px } }
</style>
