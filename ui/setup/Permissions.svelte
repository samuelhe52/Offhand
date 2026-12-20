<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {Accessibility, CircleCheck, Mic} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  const l=$derived(app.l)
  const health=$derived(app.health)
  let pending=$state('')
  let refreshing=false
  async function refresh(){
    if(refreshing)return
    refreshing=true
    try{await app.refreshHealth(false,true)}catch(error){app.error(error)}finally{refreshing=false}
  }
  async function grant(kind:string){
    pending=kind
    try{
      await invoke('grant',{kind})
      await refresh()
      if(kind==='microphone')await app.devices()
    }catch(error){app.error(error)}finally{pending=''}
  }
  $effect(()=>{
    if(health?.permission && !health.keys && !health.secureInput){
      const timer=window.setTimeout(refresh,2000)
      return ()=>clearTimeout(timer)
    }
  })
</script>
<svelte:window onfocus={refresh}/>
<div class="fields">
  {#each ['accessibility','microphone'] as kind}
    {const mic=$derived(kind==='microphone')}
    {const granted=$derived(mic?health?.microphone==='authorized':health?.permission)}
    {const label=$derived(mic?kind:health?.controlSettings??kind)}
    <div class="row">
      {#if mic}<Mic size={19}/>{:else}<Accessibility size={19}/>{/if}
      <div class="description"><strong>{l(`permissions.${label}.title`)}</strong><small>{l(`permissions.${label}.desc`)}</small></div>
      {#if granted}<span class="actions good"><CircleCheck size={16}/>{l('permissions.granted')}</span>
      {:else}<button disabled={!!pending} onclick={()=>grant(kind)}>{l(pending===kind?'common.checking':mic&&health?.microphone==='not_determined'?'permissions.allowMicrophone':'permissions.openSettings')}</button>{/if}
    </div>
  {/each}
  {#if health?.translocated}<small class="warning">{l('permissions.translocated')}</small>{/if}
  {#if health?.secureInput}<small class="warning">{l('permissions.secureInput')}</small>
  {:else if health?.permission&&!health.keys}<small class="warning">{l('permissions.restartHint')}</small>{/if}
</div>
<style>
  .description{flex:1}.actions{font-size:12px}.row :global(svg){flex-shrink:0}button{max-width:42%;white-space:normal}
</style>
