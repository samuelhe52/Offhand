<script lang="ts">
  import { ChevronDown, ChevronUp, Plus, RotateCcw, Trash2, X } from '@lucide/svelte'
  import { app } from '../desktop.svelte'
  import { parse, unique, type Category } from './words'
  import Toggle from './Toggle.svelte'
  import Grip from './Grip.svelte'

  let {group, active, query, index, count, sort, move, update, remove}:{
    group:Category; active:Set<string>; query:string; index:number; count:number; sort:boolean;
    move:(from:number,to:number)=>Promise<boolean>; update:(group:Category,words:string[],enabled:boolean)=>Promise<boolean>;
    remove:(id:string)=>Promise<boolean>
  } = $props()
  const l = $derived(app.l)
  const shown = $derived(query?group.words.filter(word=>word.toLowerCase().includes(query)):group.words)
  const enabled = $derived(group.active ? group.words.reduce((n,word)=>n+Number(active.has(word)),0) : 0)
  const caption = $derived(group.defaults ? l('dict.builtinCount',{desc:group.id==='ai'?l('dict.aiSetDesc'):group.name,active:enabled,total:group.words.length}) : l('dict.customCount',{active:enabled,total:group.words.length}))
  const modified = $derived.by(()=>{
    if(!group.defaults) return false
    if(group.defaults.length!==group.words.length) return true
    const defaults = new Set(group.defaults)
    return group.words.some(word=>!defaults.has(word))
  })
  const resetHint = $derived(l(modified?'dict.resetTip':'dict.resetTipDefault'))
  let words = $state('')
  let expanded = $state<boolean>()
  let all = $state(false)
  let confirm = $state(false)
  const open = $derived(expanded ?? (!!query || group.active || !group.words.length))
  $effect(()=>{if(query) expanded=undefined})
  const chips = $derived(!query && !all && shown.length>30 ? shown.slice(0,30) : shown)
  $effect(()=>{
    if(!confirm || !group.defaults) return
    const timer = window.setTimeout(()=>confirm=false,3000)
    return ()=>clearTimeout(timer)
  })
  async function toggle(value:boolean) {
    if(await update(group,group.words,value)) expanded=undefined
  }
  async function add() {
    if(!words.trim()) return
    const next = unique(group.words.concat(parse(words)))
    if(next.length===group.words.length || await update(group,next,group.active)) {words='';expanded=true}
  }
  function enter(e:KeyboardEvent) {
    if(e.key==='Enter' && !e.shiftKey && !e.isComposing) {e.preventDefault();void add()}
  }
  async function commit() {
    if(group.defaults) await update(group,group.defaults,group.active)
    else await remove(group.id)
    confirm=false
  }
</script>

<div class={{group:true,off:!group.active}} data-order={group.defaults?undefined:index}>
  <div class="row">
    <div class="inline">
      {#if sort}
        {#if group.defaults}<span class="spacer"></span>
        {:else}<Grip {index} {count} {move} label={l('dict.dragCategory',{name:group.name})}/>{/if}
      {/if}
      <button class="quiet title" aria-expanded={open} onclick={()=>expanded=!open}>
        <span><strong>{group.name}</strong><small>{caption}</small></span>
        {#if open}<ChevronUp size={13}/>{:else}<ChevronDown size={13}/>{/if}
      </button>
    </div>
    <div class="actions">
      {#if confirm}
        {#if !group.defaults}<button class="quiet" onclick={()=>confirm=false}>{l('common.cancel')}</button>{/if}
        <button class="danger quiet" onclick={commit}>{l(group.defaults?'dict.resetConfirm':'dict.deleteCategory')}</button>
      {:else if group.defaults}
        <span title={resetHint}><button class="icon" aria-label={resetHint} disabled={!modified} onclick={()=>confirm=true}><RotateCcw size={14}/></button></span>
      {:else}
        <button class="icon" title={l('dict.deleteCategory')} aria-label={l('dict.deleteTheme',{name:group.name})} onclick={()=>confirm=true}><Trash2 size={14}/></button>
      {/if}
      <Toggle label={group.name} checked={group.active} disabled={!group.words.length} onchange={toggle}/>
    </div>
  </div>
  {#if open}
    <div class="actions entry">
      <textarea rows="1" aria-label={`${group.name}: ${l('dict.addWordsPlaceholder')}`} placeholder={l('dict.addWordsPlaceholder')} bind:value={words} onkeydown={enter}></textarea>
      <button disabled={!words.trim()} onclick={add}><Plus size={14}/>{l('dict.add')}</button>
    </div>
    {#if chips.length}
      <div class="chips">
        {#each chips as word (word)}
          <span>{word}<button class="icon" aria-label={l('dict.deleteWord',{word})} onclick={()=>update(group,group.words.filter(item=>item!==word),group.active)}><X size={11}/></button></span>
        {/each}
      </div>
      {#if shown.length>30 && !query}
        <button class="link" onclick={()=>all=!all}>{all?l('dict.collapse'):l('dict.expandAll',{count:shown.length})}</button>
      {/if}
    {/if}
  {/if}
</div>

<style>
  .group {padding:16px}
  .off {border-style:dashed}
  .off .title {color:var(--muted)}
  .inline {flex:1}
  .spacer {width:22px}
  button.title {flex:1; justify-content:flex-start; text-align:left; padding:0; font-size:14px; overflow-wrap:anywhere}
  .title:hover {background:transparent}
  .title span {min-width:0}
  .title :global(svg) {color:var(--muted)}
  .entry,.chips {margin-top:12px}
  textarea {resize:vertical; field-sizing:content; min-height:36px; max-height:140px; flex:1; line-height:20px}
  .chips {display:flex; flex-wrap:wrap; gap:6px}
  .chips span {font-size:12px; display:inline-flex; gap:4px; align-items:center; padding:2px 6px 2px 8px; border:1px solid var(--border); border-radius:6px; background:color-mix(in srgb,var(--subtle) 50%,var(--card)); line-height:16px; overflow-wrap:anywhere; max-width:100%}
  .chips button {width:16px; min-height:16px; height:16px; border-radius:50%}
  .chips button:hover {color:var(--danger)}
  .link {margin-top:8px; color:var(--muted); font-size:12px}
</style>
