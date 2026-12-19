<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {ChevronDown, CircleCheck, CircleHelp, CircleMinus, CircleSlash, CircleX, FolderOpen, Info, RefreshCw} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import {missing, providerName, recognitionModel, type Check, type Service} from './engines/services'
  import Report from './reports/Report.svelte'

  type Item = {key:string; status:'ok'|'disabled'|'unknown'|'error'; detail:string}
  type Event = {level:'error'|'warn'|'info'; ts:string; module:string; title:string}
  type Log = {events:Event[]; text:string; memoryMb:number|null}
  const l=$derived(app.l), t=$derived(app.t), p=$derived(app.prefs!)
  const mac=$derived(app.health?.os==='macos')
  const local=$derived(p.workMode==='local'), server=$derived(p.workMode==='server')
  let devices=$state.raw<string[]>(), checking=$state(false), loading=$state(false)
  let log=$state.raw<Log>(), readError=$state('')
  let filter=$state<'errors'|'warnings'|'all'>('errors')
  const tabs=['errors','warnings','all'] as const
  const groups=$derived.by(()=>{
    const all=log?.events??[]
    return {all,errors:all.filter(e=>e.level==='error'),warnings:all.filter(e=>e.level!=='info')}
  })
  const icons={ok:CircleCheck,disabled:CircleSlash,unknown:CircleMinus,error:CircleX}
  function service(key:'ai'|'asr',profile?:Service):Item {
    if(!profile)return {key,status:'error',detail:l(key==='ai'?'diagnostics.incomplete':'diagnostics.notConfiguredProvider')}
    const model='console' in profile?recognitionModel(profile):undefined
    const provider=providerName(key,model?.provider??profile.provider)
    const name=l('diagnostics.providerModel',{provider,model:profile.model||model?.id||profile.provider})
    const problem=missing(profile)
    if(problem)return {key,status:'error',detail:key==='ai'?l('diagnostics.incomplete'):problem===l('asrProvider.missingKey')?l('diagnostics.missingKey',{provider:name}):`${name} — ${problem}`}
    const check=(p.serviceChecks as Record<string,Check>|undefined)?.[profile.id]
    const known=check && Date.now()-check.at<86400000
    return {key,status:known?(check.ok?'ok':'error'):'unknown',detail:known && check.ok?name:`${name} — ${l(`${key}.status.${known?'unavailable':'untested'}`)}`}
  }
  const status=$derived.by(()=>{
    const health=app.health
    const items:Item[]=[{key:'workMode',status:'ok',detail:l(`diagnostics.mode.${server?'server':local?'local':'cloud'}`)}]
    const configured=!!String(p['server.url']??'').trim()
    if(local){
      const model=app.selected
      items.push({key:'asr',status:model?.installed?'ok':'error',detail:model?.installed?model.id:l(model?'modeStatus.modelNotDownloaded':'diagnostics.noModel')})
      const memory=log?.memoryMb
      const loaded=health?.loaded||l('diagnostics.modelUnloaded')
      items.push({key:'localEngine',status:health?'ok':'unknown',detail:memory==null?loaded:`${loaded} · ${t('Process memory','进程内存')} ${memory} MB`})
      items.push({key:'compute',status:devices?'ok':'unknown',detail:devices?['CPU',...devices].join(l('diagnostics.deviceSeparator')):l(checking?'diagnostics.checking':'diagnostics.noCompute')})
    }else if(server){
      items.push({key:'asr',status:configured?'ok':'error',detail:l(configured?'diagnostics.fromServer':'server.urlEmpty')})
    }else items.push(service('asr',app.asr))
    if(!p.aiEnabled)items.push({key:'ai',status:'disabled',detail:l('diagnostics.aiDisabled')})
    else if(server && p['server.aiSource']!=='custom'){
      const unavailable=p['server.aiAvailable']===false
      items.push({key:'ai',status:!configured||unavailable?'error':p['server.aiAvailable']===true?'ok':'unknown',detail:l(!configured?'server.urlEmpty':unavailable?'serverAi.unavailableTitle':'diagnostics.fromServer')})
    }else if(p.workMode==='cloud_api' && app.asr && recognitionModel(app.asr)?.integrated){
      items.push({...service('asr',app.asr),key:'ai'})
    }else items.push(service('ai',app.ai))
    return items
  })

  async function refreshLog(){
    if(loading)return
    loading=true;readError=''
    try{log=await invoke<Log>('diagnostic_log')}
    catch(e){readError=String(e);log=undefined}
    finally{loading=false}
  }
  async function refresh(){
    checking=true
    try{
      await Promise.all([app.refreshHealth(),app.weights(),refreshLog(),local && invoke<string[]>('accelerators').then(result=>devices=result).catch(()=>devices=undefined)])
    }catch(e){app.error(e)}finally{checking=false}
  }
  onMount(()=>{void refresh()})
</script>

<div class="page-title"><h1>{l('diagnostics.title')}</h1></div>
<div class="stack">
  <section class="group fields">
    <div class="row">
      <h2>{l('diagnostics.systemStatus')}</h2>
      <button class="icon" title={l(checking?'diagnostics.checking':'diagnostics.refreshStatus')} aria-label={l('diagnostics.refreshStatus')} disabled={checking} onclick={refresh}><RefreshCw size={16} class={checking?'spin':''}/></button>
    </div>
    <div class="health">
      {#each status as row (row.key)}
        {const Icon=$derived(icons[row.status])}
        <div class="inline check"><Icon size={16} class={row.status==='ok'?'good':row.status==='error'?'danger':'muted'}/><strong>{l(`diagnostics.health.${row.key}`)}</strong><span class="muted">{row.detail}</span></div>
      {/each}
      {#if !p.aiEnabled}<div class="actions info"><Info size={14}/>{l('diagnostics.aiDisabledHint')}</div>{/if}
    </div>
  </section>

  <section class="group fields">
    <div class="actions"><CircleHelp class="muted" size={16}/><h2>{l('diagnostics.faqTitle')}</h2></div>
    <details>
      <summary><ChevronDown size={16}/>{l('diagnostics.faq.insertQuestion')}</summary>
      <div class="answer">
        <ol>
          {#each [1,2,3,4,5] as n}
            <li>{#each l(`diagnostics.faq.insert${n}${mac&&(n===3||n===4)?'Mac':''}`).split('**') as part,i}{#if i%2}<b>{part}</b>{:else}{part}{/if}{/each}</li>
          {/each}
        </ol>
        <p>{l('diagnostics.faq.insertFooter')}</p>
      </div>
    </details>
  </section>

  <section class="group logs">
    <div class="row">
      <h2>{l('diagnostics.runtimeLog')}</h2>
      <div class="actions tabs">
        {#each tabs as tab}
          <button class="quiet" aria-pressed={filter===tab} onclick={()=>filter=tab}>{l(`diagnostics.${tab}`)}{groups[tab].length?` (${groups[tab].length})`:''}</button>
        {/each}
      </div>
    </div>
    <div class="events">
      {#each groups[filter] as event}
        <div class={['actions','event',event.level]}>
          <span class="muted">{event.ts.slice(11,19)}</span><strong>{event.level}</strong><span class="muted">[{event.module}]</span><span class="truncate">{event.title}</span>
        </div>
      {:else}
        <p class="muted">{l(loading?'diagnostics.checking':filter==='errors'?'diagnostics.noErrors':filter==='warnings'?'diagnostics.noWarnings':'diagnostics.noLogs')}</p>
      {/each}
    </div>
    <div class="row tools">
      <small>{l('diagnostics.recentLog')}</small>
      <div class="actions">
        <button class="icon" disabled={loading} title={l('diagnostics.refreshLog')} aria-label={l('diagnostics.refreshLog')} onclick={refreshLog}><RefreshCw size={14} class={loading?'spin':''}/></button>
        <button class="icon" title={l('diagnostics.openLogFolder')} aria-label={l('diagnostics.openLogFolder')} onclick={()=>invoke('open_log_folder').catch(app.error)}><FolderOpen size={14}/></button>
      </div>
    </div>
    <pre>{readError?l('diagnostics.readFailed',{message:readError}):log?.text||l('diagnostics.fileEmpty')}</pre>
  </section>
  <Report/>
</div>

<style>
  .health{display:grid;gap:8px;min-width:0}.check,.info,details{border:1px solid var(--border);border-radius:6px}.check,.info{padding:8px 12px}.check strong{flex-shrink:0;max-width:45%}.check span{margin-left:auto;text-align:right;overflow-wrap:anywhere}
  .info{background:color-mix(in srgb,var(--subtle) 45%,transparent);align-items:flex-start;color:var(--muted);font-size:12px;margin-top:4px}.info :global(svg){margin-top:3px}
  summary{display:flex;align-items:center;gap:8px;padding:10px 12px;cursor:pointer;font-weight:500}summary:hover{background:var(--hover)}summary::-webkit-details-marker{display:none}details:not([open]) summary :global(svg){transform:rotate(-90deg)}
  .answer{padding:12px 16px;font-size:12px;line-height:1.625;color:var(--muted);border-top:1px solid var(--border)}ol{margin:0 0 10px;padding-left:20px}li+li{margin-top:6px}li b{color:var(--text)}
  .logs>.row,.tabs{flex-wrap:wrap}.tabs{gap:6px}.tabs button{padding:4px 10px;min-height:26px;font-size:12px;border-radius:6px;color:var(--muted)}.tabs button[aria-pressed=true]{color:var(--primary);background:color-mix(in srgb,var(--primary) 10%,transparent)}
  .events{min-height:48px;max-height:256px;overflow:auto;margin:12px 0;user-select:text;-webkit-user-select:text}.events p{text-align:center;padding:14px 0}.event{--tone:var(--muted);border-radius:4px;padding:6px 12px;font-size:12px;border:1px solid color-mix(in srgb,var(--tone) 20%,transparent);background:color-mix(in srgb,var(--tone) 9%,transparent)}.event+.event{margin-top:4px}.event.warn{--tone:var(--warn)}.event.error{--tone:var(--danger)}.event strong{color:var(--tone);text-transform:uppercase}
  .tools{border-top:1px solid var(--border);padding-top:12px}.tools .actions{gap:2px}pre{font-size:12px;padding:12px;margin:12px 0 0;color:var(--muted);background:var(--subtle);border-radius:6px;max-height:192px;overflow:auto}
  :global(svg.spin){animation:spin 1s linear infinite}@keyframes spin{to{transform:rotate(360deg)}}
</style>
