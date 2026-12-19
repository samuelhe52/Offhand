<script lang="ts">
  import type { Walkthrough } from '../data'
  import Icon from '../Icon.svelte'

  let { app, speech = false }: { app: Walkthrough; speech?: boolean } = $props()
  let label = $derived(speech ? app.engine : app.providers)
  let cards = $derived(speech ? app.engine.cards : app.providers.items)
  let extra = $state<typeof cards>([])
  let selected = $state(0)
  let adding = $state(false)
  let title = $state('')
  let model = $state('')
  let replay = $state(0)

  function add(e: SubmitEvent) {
    e.preventDefault()
    if (!title.trim() || !model.trim()) return
    selected = cards.length + extra.length
    extra.push({title: title.trim(), model: model.trim(), latency: 0, note: ''})
    title = model = ''
    adding = false
  }
</script>

<div class="card">
  <div class="row"><h4>{speech ? app.engine.asrTitle : app.providers.cardTitle}</h4>
    <button class="action" onclick={() => replay++}><Icon name="refresh-cw" size={14}/>{label.testAll}</button>
    <button class="action" aria-expanded={adding} onclick={() => adding = !adding}><Icon name={adding ? 'x' : 'plus'} size={14}/>{label.add}</button>
  </div>
  <small>{speech ? app.engine.asrDesc : app.providers.cardDesc}</small>
  {#if adding}
    <form class="row" onsubmit={add}>
      <input required bind:value={title} aria-label={app.providers.cardTitle} placeholder={cards[0].title}/>
      <input required bind:value={model} aria-label={app.engine.asrTitle} placeholder={cards[0].model}/>
      <button class="action solid">{label.add}</button>
    </form>
  {/if}
  <div class="grid">
    {#each [...cards,...extra] as item,i}
      <button class="choice" aria-pressed={selected === i} onclick={() => selected = i}>
        <span class="row">{#if selected === i}<Icon name="circle-check" size={14}/>{/if}<strong>{item.title}</strong>
          {#if item.latency}
            {#key replay}
              <span class={['latency',{replay: replay > 0, slow: item.latency >= 2000, medium: item.latency >= 900 && item.latency < 2000}]} style:animation-delay="{item.latency / 2}ms">
                {item.latency >= 1000 ? `${(item.latency / 1000).toFixed(1)}s` : `${item.latency}ms`}
              </span>
            {/key}
          {/if}
        </span>
        <small>{item.model}</small>{#if item.note}<small>{item.note}</small>{/if}
      </button>
    {/each}
  </div>
</div>

<style>
  form { margin-top:10px }
  .latency { font-size:11px; color:#16a34a; font-weight:600; margin-left:auto }
  .slow { color:#dc2626 }
  .medium { color:#d97706 }
  .replay { animation:reveal .25s backwards }
  @keyframes reveal { from { opacity:0; transform:translateY(4px) } }
</style>
