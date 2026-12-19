<script lang="ts">
  import {CircleCheck, Info, Pencil, Plus, RefreshCw, Trash2, X} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import Editor from './Editor.svelte'
  import {grade, latency, missing, subtitle, test, title, type Check, type Kind, type Service} from './services'

  let {kind}:{kind:Kind}=$props()
  const l=$derived(app.l), p=$derived(app.prefs!)
  const ai=$derived(kind==='ai')
  const base=$derived(ai?'cloudAi':'cloudAsr')
  const profiles=$derived((p[`${base}.profiles`] as Service[]) ?? [])
  const active=$derived(String(p[`${base}.activeProfileId`] ?? ''))
  const checks=$derived((p.serviceChecks as Record<string,Check>) ?? {})
  const inactive=$derived(!ai ? '' : !p.aiEnabled ? l('ai.inactiveAiOff') : p.workMode==='server' && p['server.aiSource']!=='custom' ? app.t('Your server handles AI cleanup. You can still edit and test these services.','当前由你的服务器进行 AI 整理，仍可编辑和测试下方服务。') : '')
  let editor=$state<{initial?:Service}>(), removing=$state<Service>()
  let confirm:HTMLDialogElement
  let pending=$state<string[]>([]), total=$state(0), writing=$state(false)
  let notice=$state(''), detail=$state(''), warning=$state(false)
  const busy=$derived(writing || total>0)
  function status(profile:Service) {
    const problem=missing(profile), check=checks[profile.id]
    if (pending.includes(profile.id)) return {text:l(`${kind}.status.testing`), hint:l(`${kind}.status.testingHint`),tone:''}
    if (problem) return {text:l(ai?'ai.status.incomplete':'asr.status.needsSetup'),hint:problem,tone:'slow'}
    if (!check) return {text:l(`${kind}.status.untested`),hint:l(`${kind}.status.untestedHint`),tone:''}
    const when=new Date(check.at).toLocaleString(), reason=check.reason || l('common.unknownReason')
    const stale=Date.now()-check.at>86400000
    const time=check.latencyMs
    const rating=time==null ? undefined : grade(time,check.audioSec)
    const hint=ai ? l('ai.status.whenKnown',{when,verdict:l(check.ok?'ai.status.verdictPass':'ai.status.verdictFail')}) + (check.ok?'':`: ${reason}`) :
      check.ok ? [l('asr.status.availableHint',{when}),check.tested].filter(Boolean).join(' · ') : l('asr.status.unavailableHint',{when,reason})
    return {text:check.ok ? time==null ? l(`${kind}.status.available`) : latency(time) : l(`${kind}.status.unavailable`),
      hint:hint+(rating?` · ${rating.label}`:'')+(stale?(ai?` · ${l('ai.status.staleNote')}`:l('asr.staleSuffix')):''),
      tone:check.ok ? stale?'':rating?.tone ?? 'fast' : 'bad'}
  }
  function feedback(message:string, extra='', warn=false) {
    notice=message;detail=extra;warning=warn
  }
  async function persist(next:Service[],id:string,clear:string[]) {
    writing=true
    const nextChecks={...checks}
    for(const key of clear) delete nextChecks[key]
    const ok=await app.save({[`${base}.profiles`]:next,[`${base}.activeProfileId`]:id,serviceChecks:nextChecks})
    writing=false
    return ok
  }
  async function select(id:string) {
    if(id===active)return
    writing=true
    await app.save({[`${base}.activeProfileId`]:id})
    writing=false
  }
  async function remove() {
    if(!removing)return
    const id=removing.id
    const next=profiles.filter(item=>item.id!==id)
    if(await persist(next,id===active?next[0]?.id ?? '':active,[id])) {
      feedback(''); confirm.close()
    }
  }
  function unchanged(saved:Service|undefined, other:Service) {
    return saved && Object.keys(other).every(key=>Reflect.get(saved,key)===Reflect.get(other,key))
  }
  async function submit(targets:Service[], run:boolean) {
    const first=targets[0]
    const index=profiles.findIndex(item=>item.id===first.id)
    const next=profiles.slice()
    if(index<0)next.push(...targets)
    else next.splice(index,1,...targets)
    const clear=index>=0 && !unchanged(profiles[index],first)?[first.id]:[]
    if(!await persist(next,index<0?first.id:active,clear))return false
    const saved=profiles.filter(profile=>targets.some(row=>row.id===profile.id))
    const problem=missing(saved[0])
    if(run)void check(saved)
    else if(!ai)feedback(problem?l('asr.msg.savedWithMissing',{missing:problem}):l('asr.msg.saved'),'',!!problem)
    else if(problem)feedback(l(first.model?'ai.msg.savedNoKey':'ai.msg.savedNoModel',{count:targets.length}),'',true)
    else feedback(l(targets.length===1?'ai.msg.savedOne':'ai.msg.savedCount',{count:targets.length}))
    return true
  }
  async function check(list:Service[],all=false) {
    const ready=list.filter(profile=>!missing(profile))
    if(!ready.length) {
      const first=list[0]
      feedback(all ? l(`${kind}.msg.nothingToTest`) : ai ? l('ai.msg.incompleteCard',{title:title(first)}) : l('asr.msg.missingBeforeTest',{label:title(first),missing:missing(first)}),'',true)
      return
    }
    const language=app.t('en','zh')
    const audioSec=ai?undefined:language==='zh'?3.05:10.84
    total=ready.length;pending=ready.map(s=>s.id);feedback('')
    const results=await Promise.all(ready.map(async profile=>{
      const label=title(profile)
      let outcome:Check, summary:string, extra=''
      try {
        const result=await test(kind,language,profile)
        if(!ai && !result.text.trim())throw new Error(l('asr.msg.emptyText'))
        const ms=result.elapsedMs, rating=grade(ms,audioSec)
        outcome={ok:true,at:Date.now(),latencyMs:ms,audioSec}
        const values={model:label,label,latency:latency(ms),grade:rating.label,sec:audioSec?.toFixed(1) ?? ''}
        if(ai) {
          summary=l(rating.tone==='bad'?'ai.msg.tooSlow':rating.tone==='slow'?'ai.msg.slow':'ai.msg.ok',values)
          extra=[l('ai.detail.provider',{value:subtitle(profile)}),l('ai.detail.model',{value:profile.model}),l('ai.detail.roundTrip',values),l('ai.detail.reply',{value:result.text}),l('ai.detail.time',{value:new Date().toLocaleString()})].join('\n')
        } else {
          outcome.tested=`${result.model} · ${result.route}`
          summary=l('asr.msg.testOk',{...values,label:outcome.tested,model:result.model})
          extra=`${outcome.tested}\n${l('asr.msg.testDetail',{text:result.text})}`
        }
      } catch(e) {
        const message=String(e)
        outcome={ok:false,at:Date.now(),reason:message}
        summary=ai?l('ai.msg.modelFailed',{model:label,message}):`${label}: ${l('asr.msg.testFailed',{message})}`
      }
      pending=pending.filter(id=>id!==profile.id)
      return {profile,outcome,summary,extra}
    }))
    const updated={...checks}
    for(const result of results) {
      const current=profiles.find(s=>s.id===result.profile.id)
      if(unchanged(current,result.profile)) updated[result.profile.id]=result.outcome
    }
    await app.save({serviceChecks:updated})
    total=0
    if(all || list.length>1) {
      const ok=results.filter(r=>r.outcome.ok).length
      const counts=[ok,results.length-ok,list.length-ready.length]
      const parts=counts.map((count,i)=>count ? l(`${kind}.msg.${['batchOk','batchFail','batchSkipped'][i]}`,{count}) : '').filter(Boolean).join(l('common.listSeparator'))
      feedback(l(`${kind}.msg.batchDone`,{parts}),[...results.map(r=>r.summary),...(results.length>1?[l(`${kind}.msg.batchNote`)]:[])].join('\n'),counts[1]>0)
    } else feedback(results[0].summary,results[0].extra,!results[0].outcome.ok)
  }
</script>
<section class="group">
  <div class="row heading">
    <div><div class="actions"><h2>{l(`${kind}.title`)}</h2><span class="info" title={l(ai?'ai.pickAdvice':'asr.help')} aria-label={l(`${kind}.helpAria`)}><Info size={14}/></span>{#if inactive}<span class="badge">{l('ai.inactiveBadge')}</span>{/if}</div>
      <small>{inactive || l(`${kind}.desc`)}</small></div>
    <div class="actions tools">
      <button disabled={busy || !profiles.length} onclick={()=>check(profiles,true)}><RefreshCw size={14}/>{total?l(`${kind}.testingBatch`,{done:total-pending.length,total}):l(`${kind}.testAll`)}</button>
      <button disabled={busy} onclick={()=>editor={}}><Plus size={14}/>{l('common.new')}</button>
    </div>
  </div>
  {#if !profiles.length}<p class="empty">{l(`${kind}.empty`)}</p>
  {:else}
    <div class={['cards',{inactive:!!inactive}]}>
      {#each profiles as profile (profile.id)}
        {const state=$derived(status(profile))}
        {const label=$derived(title(profile))}
        {const selected=$derived(active===profile.id)}
        <div class={['service',{selected}]}>
          <button class="choose" aria-pressed={selected} aria-label={l('common.cardStatusAria',{title:label,subtitle:subtitle(profile),status:state.text})} title={`${label} · ${subtitle(profile)}\n${state.hint}`} disabled={busy} onclick={()=>select(profile.id)}></button>
          <div class="actions first">
            {#if selected}<span class="good" title={l('common.inUse')}><CircleCheck size={15}/></span>{/if}
            <span class="truncate">{label}</span><span class={['chip',state.tone]}>{state.text}</span>
          </div>
          <div class="row bottom"><small class="truncate">{subtitle(profile)}</small>
            <div class="actions icons">
              <button class="icon" disabled={busy} title={l('common.test')} aria-label={l(`${kind}.testAria`,{title:label})} onclick={()=>check([profile])}><RefreshCw size={13}/></button>
              <button class="icon" disabled={busy} title={l('common.edit')} aria-label={l(`${kind}.editAria`,{title:label})} onclick={()=>editor={initial:profile}}><Pencil size={13}/></button>
              <button class="icon danger" disabled={busy} title={l('common.delete')} aria-label={l(`${kind}.deleteAria`,{title:label})} onclick={()=>{removing=profile;confirm.showModal()}}><Trash2 size={13}/></button>
            </div>
          </div>
        </div>
      {/each}
    </div>
  {/if}
  {#if notice}
    <div class="notice row" role="status"><div><span class={{warning,good:!warning}}>{notice}</span>{#if detail}<small>{detail}</small>{/if}</div><button class="icon" aria-label={l('common.close')} onclick={()=>feedback('')}><X size={14}/></button></div>
  {/if}
</section>
{#if editor}<Editor {kind} initial={editor.initial} {profiles} {active} {submit} close={()=>editor=undefined}/>{/if}
<dialog bind:this={confirm} aria-labelledby="remove-service" onclose={()=>removing=undefined}>
  <h2 id="remove-service">{l(`${kind}.deleteTitle`)}</h2>
  {#if removing}<p>{l(`${kind}.deleteBody`,{name:title(removing)})}</p>{/if}
  <div class="actions end"><button disabled={writing} onclick={()=>confirm.close()}>{l('common.cancel')}</button><button class="danger" disabled={writing} onclick={remove}>{l('common.delete')}</button></div>
</dialog>
<style>
  .group{min-width:0;container-type:inline-size}.heading{align-items:flex-start;margin-bottom:12px}.heading small{margin-top:3px}.tools,.good,.chip{flex-shrink:0}.info{color:var(--muted);cursor:help}.info,.good{display:inline-flex}.cards{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px}.service,.empty{border:1px solid var(--border);border-radius:8px}.service{position:relative;padding:10px;font-size:12px;line-height:16px}.service:hover{background:var(--hover)}.service.selected{border-color:var(--primary);background:var(--active)}.choose{position:absolute;inset:0;width:100%;height:100%;border:0;background:transparent;box-shadow:none}.choose:hover{background:transparent}.first{gap:6px;min-height:22px;font-weight:500}.bottom{margin-top:5px;min-height:18px;gap:4px}.bottom small{line-height:16px;font-size:11px}.chip{margin-left:auto;font-size:11px;border-radius:5px;background:var(--subtle);color:var(--muted);padding:3px 5px}.fast,.bad,.slow{background:color-mix(in srgb,currentColor 10%,transparent)}.fast{color:var(--good)}.slow{color:var(--warn)}.bad{color:var(--danger)}.icons{display:none;position:relative;gap:1px;height:18px}.service:hover .icons,.service:focus-within .icons{display:flex}.icons button{width:22px;height:22px;min-height:22px;padding:2px;color:var(--muted);border-radius:4px}.icons button:hover{background:var(--hover);color:var(--text)}.icons button.danger:hover{color:var(--danger)}.inactive:not(:hover,:focus-within){opacity:.6}.empty{padding:16px;border-style:dashed}.notice{margin-top:12px;background:var(--subtle);border-radius:8px;padding:10px 12px;font-size:13px;overflow-wrap:anywhere}.notice small{white-space:pre-line}.notice button{flex-shrink:0}dialog{max-width:400px;overflow-wrap:anywhere}dialog p{margin:12px 0 20px}@container(max-width:580px){.cards{grid-template-columns:repeat(2,minmax(0,1fr))}.heading{flex-wrap:wrap}}
</style>
