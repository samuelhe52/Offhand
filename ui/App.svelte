<script lang="ts">
  import './theme.css'
  import {onMount} from 'svelte'
  import {getCurrentWindow} from '@tauri-apps/api/window'
  import {listen} from '@tauri-apps/api/event'
  import {invoke} from '@tauri-apps/api/core'
  let ready=$state(false)
  import { AudioLines, BookOpen, Clock, Cloud, Cpu, House, Info, Minus, Settings, Sparkles, Square, WandSparkles, Wifi, X } from '@lucide/svelte'
  import { app } from './desktop.svelte'
  import Home from './Home.svelte'
  import History from './History.svelte'
  import Speech from './Speech.svelte'
  import Hotwords from './Hotwords.svelte'
  import Cleanup from './Cleanup.svelte'
  import Providers from './Providers.svelte'
  import SettingsSheet from './SettingsSheet.svelte'
  import Welcome from './Welcome.svelte'
  import Notices from './Notices.svelte'
  import icon from './brand/app-icon-28.png'
  import retina from './brand/app-icon-28@2x.png'

  const win=getCurrentWindow()
  const pages=[
    {id:'home',name:'home',Icon:House,Page:Home},
    {id:'history',name:'history',Icon:Clock,Page:History},
    {id:'speech',name:'voiceEngine',Icon:AudioLines,Page:Speech},
    {id:'hotwords',name:'hotwords',Icon:BookOpen,Page:Hotwords},
    {id:'cleanup',name:'aiInstructions',Icon:WandSparkles,Page:Cleanup},
    {id:'providers',name:'aiService',Icon:Sparkles,Page:Providers},
  ]
  const Page=$derived((pages.find(p=>p.id===app.page)??pages[0]).Page)
  const p=$derived(app.prefs)
  const mac=$derived(app.health?.os==='macos')
  const l=$derived(app.l)
  const mode=$derived(p?.workMode)
  const ModeIcon=$derived(mode==='local'?Cpu:mode==='server'?Wifi:Cloud)
  const modeLabel=$derived(l(mode==='local'?'mode.local':mode==='server'?'mode.server':'mode.cloudApi'))
  const detail=$derived(mode==='local'?app.selected?.installed&&app.selected.name:mode==='server'?String(p?.['server.url']??''):app.asr?.model)
  const status=$derived(detail?l('mode.tooltipDetail',{mode:modeLabel,detail}):l('mode.tooltipNotReady',{mode:modeLabel,reason:l('mode.notReadyFallback')}))
  const theme=$derived(p?.theme==='system'?(matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light'):p?.theme??'light')
  $effect(()=>{
    document.documentElement.lang=app.t('en','zh-CN')
    document.documentElement.dataset.theme=theme
    if(p)void win.setTheme(theme==='dark'?'dark':'light').catch(app.error)
  })
  async function refresh(){
    try{await app.refreshHealth(false,!!app.health&&!app.health.keys)}catch(e){app.error(e)}
  }
  onMount(()=>{
    void app.load()
    let previous=''
    function update({phase}:{phase:string}) {
      ready=phase==='ready'
      if(phase==='install_error' && previous!==phase)app.sheet='about'
      previous=phase
    }
    const off=listen<{phase:string}>('update-status',e=>update(e.payload))
    void off.then(()=>invoke<{phase:string}>('update_action',{action:'status'})).then(v=>{if(!previous)update(v)}).catch(app.error)
    const retry=window.setInterval(()=>{if(app.health&&!app.health.keys)void refresh()},2000)
    return ()=>{void off.then(fn=>fn());window.clearInterval(retry);app.close()}
  })
</script>
<svelte:window onfocus={refresh}/>
{#snippet brand()}
  <div class="brand" data-tauri-drag-region><img src={icon} srcset={`${retina} 2x`} alt=""/>SayIt</div>
{/snippet}
{#if !app.loading}
  {#if p&&app.health&&app.totals&&app.library&&app.catalog}
    <header data-tauri-drag-region>
      {#if !mac}{@render brand()}{/if}
      <div class="space" data-tauri-drag-region></div>
      <button type="button" class="ai quiet" role="switch" aria-checked={p.aiEnabled} aria-label={l('titleBar.aiCleanupToggle')} title={l('titleBar.presetTooltip',{name:app.preset})} onclick={()=>app.command('toggle-default-ai')}><WandSparkles size={14}/>{l('titleBar.aiCleanup')}<span></span></button>
      {#if !mac}
        <div class="windows">
          <button class="icon" aria-label={l('window.minimize')} onclick={()=>win.minimize()}><Minus size={14}/></button>
          <button class="icon" aria-label={l('window.maximize')} onclick={()=>win.toggleMaximize()}><Square size={11}/></button>
          <button class="icon close" aria-label={l('window.close')} onclick={()=>win.close()}><X size={16}/></button>
        </div>
      {/if}
    </header>
    <div class="workspace" inert={!p.onboardingComplete}>
      <aside>
        {#if mac}{@render brand()}{/if}
        <nav>
          {#each pages as {id,name,Icon}}
            {#if id==='speech'}<hr/>{/if}
            <button type="button" aria-current={id===app.page?'page':undefined} onclick={()=>app.page=id}><Icon size={16}/>{l(`nav.${name}`)}</button>
          {/each}
        </nav>
        <footer>
          <button class="icon" title={l('nav.settings')} aria-label={l('nav.settings')} onclick={()=>app.sheet='general'}><Settings size={16}/></button>
          <button class={['icon',{ready:ready&&!app.busy}]} title={l('nav.about')} aria-label={l('nav.about')} onclick={()=>app.sheet='about'}><Info size={16}/></button>
          <button class="icon" title={status} aria-label={status} onclick={()=>app.page='speech'}><ModeIcon size={16}/></button>
        </footer>
      </aside>
      {#key app.page}<main><div class="content"><Page/></div></main>{/key}
    </div>
    {#if !p.onboardingComplete}<Welcome/>{/if}
    {#if app.sheet}<SettingsSheet/>{:else}<Notices/>{/if}
  {:else}
    <section class="empty"><h2>SayIt</h2><p>{app.problem}</p><button onclick={()=>app.load()}>{app.t('Try again','重试')}</button></section>
  {/if}
{/if}
<style>
  .ready{position:relative}.ready::after{content:'';position:absolute;top:3px;right:3px;width:7px;height:7px;border-radius:50%;background:var(--primary)}
  header,footer,.brand,.workspace,.windows{display:flex;align-items:center}header{height:40px;background:var(--side);border-bottom:1px solid var(--border);padding-left:12px}header .space{height:100%;flex:1}.brand{gap:9px;font:800 14px/20px Nunito,system-ui;letter-spacing:.1px}.brand img{width:28px;height:28px;pointer-events:none}aside .brand{padding:0 8px 16px;gap:10px;font-size:16px}
  .workspace{align-items:stretch;height:calc(100% - 40px)}aside{padding:16px 12px;display:flex;flex-direction:column;flex-shrink:0;width:192px;background:var(--side);border-right:1px solid var(--border)}
  /* Keep the 2px focus outline and its 2px offset inside the scrollport. */
  nav{display:flex;flex-direction:column;gap:4px;overflow:auto;padding:4px;margin:-4px;scroll-padding:4px}
  nav button{padding:8px 12px;gap:12px;background:transparent;justify-content:start;color:var(--muted);font-size:14px;line-height:20px;border:none}nav button[aria-current=page]{background:var(--active);color:var(--text);font-weight:500}nav hr{margin:12px 6px}footer{gap:4px;margin-top:auto;padding-top:8px}main{flex:1;overflow:auto;padding:32px;min-width:0}.content{max-width:896px;margin:0 auto}
  header .ai{margin-right:12px;gap:6px;font-size:12px;padding:4px 8px;min-height:27px}.ai span{border-radius:10px;width:28px;height:16px;background:var(--dim);padding:2px}.ai span::before{content:'';display:block;width:12px;height:12px;border-radius:50%;background:white;transition:transform .15s}.ai[aria-checked=true] span{background:var(--primary)}.ai[aria-checked=true] span::before{transform:translateX(12px)}.windows button{width:44px;height:39px;border-radius:0;color:var(--text)}.windows .close:hover{background:var(--danger);color:white}
</style>
