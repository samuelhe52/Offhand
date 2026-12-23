<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {app, type Totals} from './desktop.svelte'

  const l = $derived(app.l)
  const fmt = $derived(new Intl.NumberFormat(app.t('en','zh-CN')))
  const ranges = ['today', '7d', '30d', 'all'] as const
  const lengths = {today: 1, '7d': 7, '30d': 30}
  let range = $state<typeof ranges[number]>('all')
  let filtered = $state.raw<Totals>()
  let failure = $state('')
  let refresh = $state(0)
  const s = $derived(range === 'all' ? app.totals : filtered)
  const peak = $derived(s ? Math.max(1, ...s.hours) : 1)
  const days = $derived(s?.first ? Math.max(1, Math.ceil((Date.now() - s.first) / 86400000)) : 1)

  $effect(() => {
    const selected = range
    failure = ''
    filtered = undefined
    if (selected === 'all') return
    void app.historyVersion
    void refresh
    // Use local calendar boundaries: a day can be shorter or longer than 24 hours.
    const now = new Date()
    const midnight = (offset: number) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + offset).getTime()
    const since = midnight(1 - lengths[selected])
    const timer = window.setTimeout(() => refresh++, midnight(1) - now.getTime())
    let current = true
    invoke<Totals>('statistics', {since}).then(result => {
      if (current) filtered = result
    }).catch(error => { if (current) failure = String(error) })
    return () => { current = false; clearTimeout(timer) }
  })

  function duration(seconds: number) {
    const n = Math.round(seconds), h = Math.floor(n / 3600), m = Math.floor(n / 60) % 60
    return h ? l('stats.durationHours',{hour:h,min:m}) : m ? l('stats.durationMinutes',{min:m,sec:n%60}) : l('stats.durationSeconds',{sec:n})
  }

  const metrics = $derived.by(() => {
    if (!s) return []
    const active = Math.max(1, range === 'all' ? s.activeDays : Math.min(s.activeDays, lengths[range]))
    return [
      ['totalChars', fmt.format(s.characters)],
      ['historyRecords', l('stats.recordsValue', {count: fmt.format(s.count)})],
      ['dictationTime', duration(s.seconds)],
      ['savedTime', duration(60 * Math.round(s.characters / 50))],
      ['avgChars', fmt.format(s.transcripts ? Math.round(s.characters / s.transcripts) : 0)],
      ['avgSpeed', l('stats.speedValue', {value: s.seconds > 60 ? Math.round(s.characters * 60 / s.seconds) : 0})],
      ['longestTake', s.longest ? duration(s.longest) : '-'],
      ['dailyAverage', l('stats.dailyAverageValue', {records: Math.round(10 * s.count / active) / 10, chars: Math.round(s.characters / active)})],
    ]
  })
  const sections = $derived(s ? [
    {key:'workMode', rows:s.modes}, {key:'promptPreset', rows:s.presets}, {key:'appUsage', rows:s.apps},
  ] : [])

  function label(key:string, name:string) {
    if (key === 'workMode' && ['cloud_api','local'].includes(name)) return l('mode.' + (name === 'cloud_api' ? 'cloudApi' : name))
    if (key === 'workMode' && name === 'server') return l('record.modeServer')
    return name || l('stats.unknown')
  }
</script>

<div class="page-title">
  <div>
    <h1>{l('stats.title')}</h1>
    <p class="help">{l('stats.desc')}</p>
    <div class="ranges" role="group" aria-label={app.t('Date range','时间范围')}>
      {#each ranges as option}
        <button class="quiet" aria-pressed={range === option} onclick={() => range = option}>{l(`range.${option}`)}</button>
      {/each}
    </div>
  </div>
</div>
{#if failure}
  <div class="row" role="alert">{failure}<button onclick={() => refresh++}>{l('common.retry')}</button></div>
{:else if !s}
  <p class="empty" role="status">{l('common.loading')}</p>
{:else}
  <div class="stack">
    <div class="group">
      {#if range === 'all' && s.first}
        <small class="since">{l('stats.sinceHint',{date:new Date(s.first).toLocaleDateString(app.t('en','zh-CN')),days})}</small>
      {/if}
      <div class="metrics">
        {#each metrics as [name,value]}
          <div><small>{l(`stats.${name}`)}</small><h3>{value}</h3></div>
        {/each}
      </div>
    </div>
    <div class="group">
      <h2>{l('stats.timeOfDay')}</h2>
      <div class="bars">
        {#each s.hours as count,h}
          <div title={l('stats.hourTooltip',{hour:h,count})} style:height={`${Math.max(2,count*100/peak)}%`}></div>
        {/each}
      </div>
      <div class="row">{#each ['night','morning','afternoon','evening'] as part}<small>{l(`stats.bucket.${part}`)}</small>{/each}</div>
    </div>
    {#each sections as section}
      <section class="group"><h2>{l(`stats.${section.key}`)}</h2>
        {#each Object.entries(section.rows).sort((a,b)=>b[1]-a[1]) as [name,count]}
          <div class="metric"><span class="truncate">{label(section.key,name)}</span><meter min="0" max={Math.max(s.count,1)} value={count}></meter><span>{l('stats.timesValue',{count})}</span></div>
        {:else}<p class="empty">{l('history.empty')}</p>{/each}
      </section>
    {/each}
  </div>
{/if}
<style>
  .ranges{display:inline-flex;gap:4px;margin-top:12px;border:1px solid var(--border);border-radius:8px;padding:2px}
  .ranges button{min-height:24px;border:0;padding:4px 12px;font-size:12px;font-weight:400;line-height:16px;border-radius:6px}
  .ranges button[aria-pressed=true]{color:var(--text);background:var(--active);font-weight:500}
  .since{display:block;margin-bottom:16px}
  .metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(138px,1fr));gap:18px}.metrics h3{margin-top:6px}.bars{height:90px;margin:18px 0 8px;display:flex;align-items:end;gap:5px}.bars div{flex:1;background:var(--primary);border-radius:3px}.metric{display:grid;grid-template-columns:minmax(100px,28%) 1fr 54px;gap:12px;margin-top:12px;align-items:center}meter{width:100%;accent-color:var(--primary)}
</style>
