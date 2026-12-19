<script lang="ts">
  import { tick, untrack } from 'svelte'
  import Pencil from '@lucide/svelte/icons/pencil'
  import { locales, source, type Copy } from '../data'
  import Icon from '../Icon.svelte'
  import Settings from './Settings.svelte'
  import Services from './Services.svelte'

  let { t, version }: {t: Copy; version: string} = $props()
  let language = $state(untrack(() => t.lang))
  let locale = $derived(locales.find(item => item.lang === language)!)
  let app = $derived(locale.app)
  let history = $derived(app.history)
  let ai = $derived(app.ai)
  const menu = [['home','house'], ['history','clock'], ['engine','audio-lines'], ['hotwords','book-open'], ['ai','wand2'], ['providers','sparkles']] as const
  let page = $state('home')
  let sheet = $state('')
  let content: HTMLElement
  let gear: HTMLButtonElement
  let theme = $state('light')
  let cleanup = $state(true)
  let supplyTerms = $state(true)
  let mode = $state('cloud')
  let query = $state('')
  let favorites = $state(false)
  let stars = $state<Record<string,boolean>>({})
  let expanded = $state<Record<number,boolean>>({0:true})
  let matches = $derived.by(() => {
    const term = query.trim().toLowerCase()
    return history.items.map((record,i) => ({record,i})).filter(({record}) =>
      (!favorites || stars[record.time]) && (!term ||
        [record.time,record.text,record.raw,...record.meta].some(value => value.toLowerCase().includes(term))))
  })
  let words = $state(untrack(() => [...t.app.hotwords.words]))
  let entry = $state('')
  let prompts = $state(Object.fromEntries(locales.map(l => [l.lang, l.app.ai.presets.map(([name,text]) => ({name,text,custom:false}))])))
  let presetLang = $state(untrack(() => t.lang))
  let selected = $state<Record<string,number>>({en:0,'zh-CN':0})
  let edit = $state(-1)

  function go(id: string) {
    const [target, sub] = id.split(':')
    sheet = target === 'settings' ? sub || 'general' : ''
    if (!sheet) {
      page = target
      content.scrollTop = 0
    }
  }

  function addWord(e: SubmitEvent) {
    e.preventDefault()
    const word = entry.trim()
    if (word && !words.includes(word)) words.unshift(word)
    entry = ''
  }

  async function editPrompt(i: number) {
    selected[presetLang] = i
    edit = edit === i ? -1 : i
    if (edit >= 0) {
      await tick()
      content.querySelector<HTMLTextAreaElement>('textarea')?.focus({preventScroll:true})
    }
  }

  function createPrompt() {
    const list = prompts[presetLang]
    list.unshift({name:ai.add, text:'', custom:true})
    edit = -1
    void editPrompt(0)
  }
</script>

{#snippet toggle(label: string, value: boolean, change: () => void)}
  <button role="switch" aria-checked={value} aria-label={label} onclick={change}></button>
{/snippet}
<section class="band" id="app" aria-labelledby="app-title">
  <div class="wrap">
    <div class="intro center">
      <h2 id="app-title">{t.app.title}</h2><p>{t.app.lead}</p>
      <div class="shortcuts">{t.app.tryLabel}{#each t.app.tries as [id,label]}<button onclick={() => go(id)}>{label}</button>{/each}</div>
    </div>
    <div class="tour" lang={locale.lang} data-theme={theme}>
      <div class="titlebar" inert={!!sheet}>
        <img width="20" height="20" src="/logo-72.png" alt=""/><b>{app.window}</b>
        <span><Icon name="wand2" size={15}/>{app.aiToggle}</span>
        {@render toggle(app.aiToggle, cleanup, () => cleanup = !cleanup)}
        <div class="chrome" aria-hidden="true"><Icon name="minus"/><Icon name="square" size={13}/><Icon name="x"/></div>
      </div>
      <div class="desktop" inert={!!sheet}>
        <nav aria-label={app.window}>
          {#each menu as [id,icon]}
            <button aria-label={app.nav[id]} title={app.nav[id]} aria-current={page === id ? 'page' : undefined} onclick={() => go(id)}>
              <Icon name={icon}/><span>{app.nav[id]}</span>
            </button>
          {/each}
          <div class="foot">
            <button bind:this={gear} aria-label={app.nav.settings} title={app.nav.settings} onclick={() => go('settings')}><Icon name="settings"/></button>
            <button aria-label={app.nav.about} title={app.nav.about} onclick={() => go('about')}><Icon name="info"/></button>
            <Icon name={mode === 'server' ? 'wifi' : mode === 'local' ? 'cpu' : 'cloud'}/>
          </div>
        </nav>
        <div class="workspace" bind:this={content}>
          <div hidden={page !== 'home'}>
            <h3>{app.home.title}</h3>
            <p>{app.home.subtitle[0]} <kbd>{app.home.subtitle[1]}</kbd> {app.home.subtitle[2]}</p>
            <div class="grid stats">
              {#each app.home.stats as stat}
                <div class="card"><Icon name={stat.icon} size={18}/><div><small>{stat.label}</small>
                  {#each stat.values as [value,unit]}<strong>{value}</strong> <small>{unit}</small> {/each}
                </div></div>
              {/each}
            </div>
            <div class="card recent"><small>{app.home.recentLabel}</small><p>{app.home.recent}</p></div>
          </div>
          <div hidden={page !== 'history'}>
            <div class="row">
              <h3>{history.title}</h3>
              <div class="segment">{#each history.tabs as tab,i}<button aria-pressed={favorites === !!i} onclick={() => favorites = !!i}>{tab}</button>{/each}</div>
              <input type="search" placeholder={history.search} aria-label={history.search} bind:value={query}/>
            </div>
            <div class="card records">
              <small>{history.day}</small>
              {#each matches as {record,i}}
                <div class="record">
                  <button aria-expanded={!!expanded[i]} onclick={() => expanded[i] = !expanded[i]}><small>{record.time}</small><span>{record.text}</span></button>
                  <button class="icon" aria-pressed={!!stars[record.time]} aria-label={history.tabs[1]} onclick={() => stars[record.time] = !stars[record.time]}><Icon name="star" filled={stars[record.time]}/></button>
                  {#if expanded[i]}
                    <div><small>{history.rawLabel}: {record.raw}</small><div class="tags">{#each record.meta as label}<span>{label}</span>{/each}</div></div>
                  {/if}
                </div>
              {:else}<p>{history.empty}</p>{/each}
            </div>
          </div>
          <div hidden={page !== 'engine'}>
            <h3>{app.engine.title}</h3><p>{app.engine.subtitle}</p>
            <div class="card">
              <div class="row"><h4>{app.engine.modeTitle}</h4><small class="ready">{app.engine.ready}</small></div>
              <div class="grid thirds">
                {#each app.engine.modes as m}
                  <button class="choice" aria-pressed={mode === m.id} onclick={() => mode = m.id}>
                    <span class="row">{#if mode === m.id}<Icon name="circle-check"/>{/if}{m.title}<Icon name={m.icon}/></span>
                    <small>{m.desc}</small><small class="detail">{m.detail}</small>
                  </button>
                {/each}
              </div>
            </div>
            <Services {app} speech/>
          </div>
          <div hidden={page !== 'hotwords'}>
            <h3>{app.hotwords.title}</h3><p>{app.hotwords.subtitle}</p>
            <div class="card">
              <form class="row" onsubmit={addWord}>
                <input bind:value={entry} maxlength="40" placeholder={app.hotwords.placeholder} aria-label={app.hotwords.placeholder}/>
                <button class="action solid"><Icon name="plus"/>{app.hotwords.add}</button>
              </form>
              <div class="tags">{#each words as word,i}
                <span>{word}<button aria-label="{app.hotwords.remove} {word}" onclick={() => words.splice(i,1)}><Icon name="x" size={13}/></button></span>
              {/each}</div>
            </div>
          </div>
          <div hidden={page !== 'ai'}>
            <h3>{ai.title}</h3><p>{ai.subtitle}</p>
            {#each ai.toggles as item,i}
              <div class="card row"><div>{item.label}<small>{item.description}</small></div>
                {#if i === 0}{@render toggle(item.label, cleanup, () => cleanup = !cleanup)}
                {:else}{@render toggle(item.label, supplyTerms, () => supplyTerms = !supplyTerms)}{/if}
              </div>
            {/each}
            <div class="card">
              <div class="row">
                <div><h4>{ai.presetsTitle}</h4><small>{ai.presetsDesc}</small></div>
                <div class="segment">
                  {#each ai.langs as name,i}
                    {const lang = $derived(i ? 'en' : 'zh-CN')}
                    <button aria-pressed={presetLang === lang} onclick={() => { presetLang = lang; edit = -1 }}>{name}</button>
                  {/each}
                </div>
                <button class="action" onclick={createPrompt}><Icon name="plus"/>{ai.add}</button>
              </div>
              {#each prompts[presetLang] as preset,i}
                <div class={['preset',{selected: selected[presetLang] === i}]}>
                  <button aria-pressed={selected[presetLang] === i} onclick={() => selected[presetLang] = i}>
                    <b>{preset.name}</b> {#if !preset.custom}<span>{ai.builtin}</span>{/if}
                    <small>{preset.text.split('\n')[0]}</small>
                  </button>
                  <button class="icon" aria-label={ai.edit} aria-expanded={edit === i} onclick={() => editPrompt(i)}><Pencil size={15}/></button>
                  {#if edit === i}
                    <div>
                      {#if preset.custom}<input aria-label={ai.add} bind:value={preset.name}/>{/if}
                      <textarea rows="5" aria-label={ai.edit} bind:value={preset.text}></textarea><small>{ai.editHint}</small>
                    </div>
                  {/if}
                </div>
              {/each}
            </div>
          </div>
          <div hidden={page !== 'providers'}><h3>{app.providers.title}</h3><p>{app.providers.subtitle}</p><Services {app}/></div>
          <div hidden={page !== 'about'}>
            <h3>{app.about.title}</h3>
            <div class="card row"><img src="/logo-72.png" alt="" width="44" height="44"/><div>SayIt<small>{app.about.line}</small><small>{version}</small></div><a class="action" href={source}><Icon name="github"/>{app.about.github}</a></div>
          </div>
        </div>
      </div>
      <Settings t={locale} bind:language bind:sheet bind:theme close={() => { sheet = ''; void tick().then(() => gear.focus({ preventScroll:true })) }}/>
    </div>
  </div>
</section>
