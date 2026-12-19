<script lang="ts">
  import { X } from '@lucide/svelte'
  import { invoke } from '@tauri-apps/api/core'
  import { app } from '../desktop.svelte'
  import { platformName } from '../engines/services'
  import type { Model } from '../routes'
  import Help from './Help.svelte'

  let {count}:{count:number} = $props()
  const l = $derived(app.l)
  const mode = $derived(app.prefs!.workMode)
  const live = $derived(app.prefs!.streamingDisplayEnabled===true)
  const profile = $derived(app.asr?.id)
  const models = $derived(app.catalog.asr)
  let table:HTMLDialogElement
  let current = $state.raw<Model|null>()
  $effect(()=>{
    if(mode!=='cloud_api') { current=null; return }
    // Auto-detection can change the protocol after a successful recording.
    void profile
    void app.historyVersion
    let valid = true
    invoke<Model|null>('active_model').then(value=>{if(valid) current=value}).catch(()=>{if(valid) current=null})
    return ()=>{valid=false}
  })
  function delivery(model:Model,stream:boolean) {
    const path = stream && model.live ? model.liveKeywords : model.fileKeywords
    if(path==='unknown' || path==='auto') return 'undecided'
    return path==='none' ? 'notSent':'sent'
  }
  const status = $derived(mode==='local'?'notSent':mode==='server'?'sent':current?delivery(current,live):'undecidedQueryFailed')
  const keywords = $derived(current && (live && current.live ? current.liveKeywords : current.fileKeywords))
  function varies(model:Model) {return delivery(model,true)!==delivery(model,false)}
  function inUse(model:Model) {return current?.provider===model.provider && current.id===model.id}
  function summary(model:Model) {
    if(model.provider==='openai_compat') return l('dict.table.undecided')
    if(!varies(model)) return l(`dict.table.${delivery(model,false)}`)
    return [l('dict.table.whenStreaming',{state:l(`dict.table.${delivery(model,true)}`)}),l('dict.table.whenBuffered',{state:l(`dict.table.${delivery(model,false)}`)})].join('\n')
  }
</script>

{#snippet rich(text:string)}
  {#each text.split('**') as part,i}{#if i%2}<b>{part}</b>{:else}{part}{/if}{/each}
{/snippet}

<div class="actions intro">{l('dict.intro')}<Help label={l('nav.hotwords')} text={l('dict.caveat')}/></div>
<div class={{details:true,warning:status==='notSent'}}>
  {#if current!==undefined}
    <p>{@render rich(l(`dict.delivery.${status}`))} <button class="link" onclick={()=>table.showModal()}>{l('dict.delivery.openTable')}</button></p>
    {#if current && varies(current)}<p>{l('dict.delivery.pathDependent')}</p>{/if}
    {#if keywords==='vocabulary' && count>100}<p class="warning">{@render rich(l('dict.delivery.clientCap',{count,cap:100}))}</p>{/if}
    {#if status==='notSent'}<p>{l('dict.delivery.fallbackHint')}</p>{/if}
    {#if mode==='cloud_api' && status!=='sent'}<p class="muted">{l('dict.delivery.spacingRestore')}</p>{/if}
  {/if}
</div>

<dialog bind:this={table} aria-labelledby="keyword-support">
  <div class="row">
    <h2 id="keyword-support">{l('dict.table.title')}</h2>
    <button class="icon" aria-label={l('common.close')} onclick={()=>table.close()}><X size={16}/></button>
  </div>
  <small>{@render rich(l('dict.table.intro'))}</small>
  {#if !models.length}<small class="warning">{l('dict.table.unavailable')}</small>{/if}
  <table>
    <thead><tr><th>{l('dict.tableModel')}</th><th>{l('dict.tableHotword')}</th><th>{l('dict.tableNote')}</th></tr></thead>
    <tbody>
      {#each models as model,i (`${model.provider}/${model.id}`)}
        {#if i===0 || model.provider!==models[i-1].provider}<tr><th colspan="3">{platformName(model.provider)}</th></tr>{/if}
        <tr class={{current:inUse(model)}}>
          <td>{model.id} {#if inUse(model)}<span class="muted">{l('dict.table.current')}</span>{/if}</td>
          <td>{summary(model)}</td>
          <td class="muted">
            {#if model.liveKeywords==='vocabulary' || model.fileKeywords==='vocabulary'}{l('dict.table.capNote',{cap:100})}
            {:else if model.route==='doubao_v2'}{l('dict.table.capNote',{cap:5000})}{/if}
          </td>
        </tr>
      {/each}
    </tbody>
  </table>
  <small>{@render rich(l('dict.table.otherModes'))}</small>
  <small>{@render rich(l('dict.table.footer'))}</small>
</dialog>

<style>
  .intro,.details {color:var(--muted)}
  .intro {gap:6px}
  .details {font-size:12px; line-height:1.6; margin-top:-4px}
  .details.warning {color:var(--warn)}
  .details p+p {margin-top:4px}
  .link {font-size:12px; color:var(--muted); text-decoration:underline dotted; text-underline-offset:2px; margin-left:4px}
  dialog {width:780px}
  table {border-collapse:collapse; width:100%; margin:12px 0; font-size:12px; line-height:16px; text-align:left}
  th,td {text-align:left; padding:4px 10px 4px 0; vertical-align:top; white-space:pre-line; overflow-wrap:anywhere}
  th {font-weight:500; color:var(--muted); padding-top:10px}
  .current {background:var(--active)}
  small {margin-top:8px; line-height:1.55}
</style>
