<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {ChevronDown, CircleCheck, Cloud, Cpu, Info, Pause, Play, Server} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import type {Profile} from './routes'
  import Advanced from './engines/Advanced.svelte'
  import Models from './engines/Models.svelte'
  import Services from './engines/Services.svelte'
  import PrivateServer from './engines/PrivateServer.svelte'
  import {missing, origin, recognitionModel, test, title, type Result} from './engines/services'
  import english from '../fixtures/en.wav?url'
  import chinese from '../fixtures/zh.wav?url'

  const l=$derived(app.l), t=$derived(app.t), p=$derived(app.prefs!)
  const mode=$derived(p.workMode), local=$derived(mode==='local'), server=$derived(mode==='server')
  const modes=[{id:'local',key:'local',icon:Cpu},{id:'cloud_api',key:'cloudApi',icon:Cloud},{id:'server',key:'server',icon:Server}]
  const profile=$derived((p['cloudAsr.profiles'] as Profile[] | undefined)?.find(item=>item.id===p['cloudAsr.activeProfileId']))
  const language=$derived(String(p['cloudAsr.language'] || 'auto'))
  const languages='zh yue en ja ko ar bg bs ca cs da de el es fa fi fr hi hr hu id it mk ms nl pl pt ro ru sk sv th tr uk ur vi'.split(' ')
  const names=$derived(new Intl.DisplayNames([t('en','zh-CN')],{type:'language'}))
  const address=$derived(String(p['server.url'] ?? ''))
  const problem=$derived(local ? app.selected?.installed?'':l('modeStatus.modelNotDownloaded') : server ? origin(address)?'':l('server.urlEmpty') : profile?missing(profile):l('modeStatus.noAsrService'))
  let config:HTMLElement, audio:HTMLAudioElement
  let connection=$state('disconnected')
  let advanced=$state(false), testing=$state(false), playing=$state(false), dirty=$state(false), moving=$state(false), loading=$state(false)
  let devices=$state<string[]>(), hardwareError=$state(false)
  let sample=$state('')
  const clip=$derived(sample || (local && app.selected?.languages.length===1 && app.selected.languages[0]==='en'?'en':t('en','zh')))
  let result=$state<Result>(), failure=$state('')
  const locked=$derived(testing || moving || loading || connection==='connecting' || app.busy)
  onMount(()=>{
    invoke<string[]>('accelerators').then(list=>devices=list).catch(()=>hardwareError=true)
    void app.refreshHealth().catch(app.error)
    const timer=window.setInterval(()=>{
      if(!local || document.hidden)return
      const idle=p['localAsr.unloadIdleSeconds']
      const loaded=app.health?.loaded
      if(loaded ? idle!==null || loaded!==app.selected?.id : idle!==0 && app.selected?.installed) void app.refreshHealth().catch(app.error)
    },2000)
    return ()=>window.clearInterval(timer)
  })
  function reset() {result=undefined;failure='';audio.pause();playing=false}
  async function switchMode(workMode:string) {
    if(mode!==workMode && await app.save({workMode})) {reset();dirty=false;sample='';connection='disconnected'}
  }
  async function play() {
    if(!audio.paused) {audio.pause(); audio.currentTime=0;return}
    try {await audio.play()} catch(e) {app.error(e)}
  }
  async function run() {
    testing=true;reset()
    try {
      result=await test(local?'local':server?'trial':'asr',clip,mode==='cloud_api'?profile:undefined,server?address:undefined)
      if(server)connection='connected'
    } catch(e) {failure=String(e);if(server)connection='error'}
    finally {testing=false;if(local) void app.refreshHealth().catch(app.error)}
  }
</script>
<div class="page-title"><div><h1>{l('nav.voiceEngine')}</h1><p class="help">{l('voiceEngine.subtitle')}</p></div></div>
<div class="stack">
  <section class="group fields">
    <div class="row"><h2>{l('workMode.title')}</h2>
      {#if server && address}
        <span class={['status',{good:connection==='connected',warning:connection==='error'}]} role="status">{l(`status.${connection}`)}</span>
      {:else if problem}
        <button class="status warning" title={l('workMode.tooltipJump',{hint:l('workMode.hintBlocked',{reason:problem})})} onclick={()=>config.scrollIntoView({behavior:'smooth'})}>{l('workMode.badge.needsSetup')}</button>
      {:else}<span class="status good">{l('workMode.badge.ready')}</span>{/if}
    </div>
    <div class="modes">
      {#each modes as item}
        <button class="mode" disabled={locked} aria-pressed={mode===item.id} onclick={()=>switchMode(item.id)}>
          <span class="symbol"><item.icon size={19}/></span>
          <span class="actions">{#if mode===item.id}<CircleCheck class="good" size={15}/>{/if}{l(`mode.${item.key}`)}</span>
          <small>{l(`workMode.${item.key}.desc`)}</small>
        </button>
      {/each}
    </div>
    <small class="privacy">{l(`workMode.${local?'local':server?'server':'cloudApi'}.privacy`)}</small>
  </section>
  <div class="stack config" bind:this={config}>
    {#if local}
      <Models {devices} {locked} bind:loading/>
    {:else if server}
      <PrivateServer {address} bind:dirty bind:connection/>
    {:else}
      <Services kind="asr"/>
      <section class="group row">
        <div><div class="actions"><h2 id="cloud-language">{l('cloudAsrLanguage.title')}</h2><span title={l('cloudAsrLanguage.help')}><Info size={14}/></span></div><small>{l('cloudAsrLanguage.desc')}</small>
          {#if language!=='auto' && profile && !recognitionModel(profile)?.language}<small class="warning">{l('cloudAsrLanguage.unsupported',{name:title(profile)})}</small>{/if}
        </div>
        <select aria-labelledby="cloud-language" value={language} onchange={e=>app.save({'cloudAsr.language':e.currentTarget.value})}>
          <option value="auto">{l('common.auto')}</option>
          {#each languages as code}<option value={code}>{names.of(code)}</option>{/each}
        </select>
      </section>
    {/if}
  </div>
  <section class="group fields">
    <div class="row review">
      <div><h2>{l('asrTest.title')}</h2><small>{clip==='zh'?l('asrTest.desc'):t('Tests speed and accuracy with a built-in English clip. AI cleanup is not included.','使用内置的英文音频测试识别速度和准确度，不经过 AI 整理。')}</small></div>
      <div class="actions">
        <audio bind:this={audio} src={clip==='zh'?chinese:english} onplay={()=>playing=true} onpause={()=>playing=false}></audio>
        <select aria-label={t('Test clip','测试音频')} disabled={testing} value={clip} onchange={e=>{reset();sample=e.currentTarget.value}}><option value="zh">{l('local.lang.zh')}</option><option value="en">{l('local.lang.en')}</option></select>
        <button onclick={play}>{#if playing}<Pause size={14}/>{l('asrTest.pause')}{:else}<Play size={14}/>{l('asrTest.play')}{/if}</button>
        <button disabled={locked || dirty || !!problem} title={problem} onclick={run}>{l(testing?'asrTest.testing':'asrTest.start')}</button>
      </div>
    </div>
    {#if dirty}<small class="warning">{l('asrTest.unsavedWarning')}</small>{/if}
    {#if failure}<div class="row"><small role="alert" class="danger">{l('asrTest.failed',{message:failure})}</small><button disabled={locked || dirty || !!problem} onclick={run}>{l('common.retry')}</button></div>{/if}
    {#if result}
      <div class="result" role="status"><div class="inline"><span class="badge">{l(local?'asrTest.modeLocal':server?'asrTest.modeServer':'asrTest.modeCloudApi')}</span><span class="badge">{server?l('asrTest.serverModel'):result.model}</span>
        <small>{l('asrTest.audioLen',{sec:(clip==='zh'?3.05:10.84).toFixed(1)})}</small><small>{l('asrTest.elapsed',{ms:result.elapsedMs})}</small></div>
        <p>{result.text || l('asrTest.noResult')}</p>
      </div>
    {/if}
  </section>
  {#if local}
    <button class="quiet advanced" aria-expanded={advanced} onclick={()=>advanced=!advanced}><ChevronDown size={16}/>{l('voiceEngine.advanced')}<small>{l('voiceEngine.advancedDesc')}</small></button>
    {#if advanced}<Advanced {devices} {hardwareError} {locked} bind:moving/>{/if}
  {/if}
</div>
<style>
  .config,.group{min-width:0}.config{scroll-margin-top:20px}
  .modes{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}
  .mode{display:block;position:relative;text-align:left;white-space:normal;padding:16px;background:transparent;font-size:14px;font-weight:400}
  .mode:hover{background:var(--hover)}.mode[aria-pressed=true]{border-color:var(--primary);background:var(--active)}
  .mode .actions{padding-right:24px;font-weight:500}.symbol{position:absolute;right:12px;top:13px;color:var(--muted)}.mode[aria-pressed=true] .symbol{color:var(--text)}
  small{margin-top:4px}.mode small{line-height:16px}.privacy{margin-top:-4px;line-height:19px}
  .status{border:none;border-radius:20px;display:inline-flex;align-items:center;gap:6px;background:color-mix(in srgb,currentColor 9%,transparent);padding:3px 10px;font-size:12px;line-height:18px;min-height:24px}
  .status::before{content:'';width:6px;height:6px;border-radius:50%;background:currentColor}
  .review,.result .inline{flex-wrap:wrap}.result{padding:12px;border:1px solid var(--border);border-radius:8px;background:var(--subtle)}.result p{user-select:text;margin:8px 0 0;white-space:pre-wrap;overflow-wrap:anywhere}
  .advanced{padding:6px 3px;justify-content:flex-start;color:var(--muted);text-align:left;white-space:normal}.advanced small,.result small{margin:0}.advanced::after{content:'';flex:1;height:1px;background:var(--border)}.advanced[aria-expanded=true] :global(svg){transform:rotate(180deg)}
</style>
