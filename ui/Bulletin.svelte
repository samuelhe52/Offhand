<script module lang="ts">
  // Unlike a remote notice, the cleanup hint is dismissed only for this run.
  let hiddenFor = $state('')
</script>

<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {Info, Megaphone, TriangleAlert, X} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import {openLink} from './engines/services'

  type Notice = {
    id:string; level:'info'|'warning'|'critical'; title:string; body:string|null; dismissible:boolean
    linkUrl:string|null; linkLabel:string|null; expires:number|null
  }
  const p=$derived(app.prefs!), l=$derived(app.l)
  const server=$derived(String(p['server.url']??'').trim())
  const locale=$derived(app.t('en','zh-CN'))
  const dismissed=$derived(Array.isArray(p.dismissedNoticeIds)?p.dismissedNoticeIds.filter((id):id is string=>typeof id==='string'):[])
  const custom=$derived(p['server.aiSource']==='custom')
  const identity=$derived(`${server}\n${custom?'custom':'managed'}`)
  const unavailable=$derived(p.workMode==='server' && p['server.aiAvailable']===false && p.aiEnabled && hiddenFor!==identity)
  const icons={info:Info,warning:TriangleAlert,critical:Megaphone}
  let item=$state.raw<Notice|null>(null)
  const visible=$derived(item && (!item.dismissible || !dismissed.includes(item.id))?item:null)

  $effect(()=>{
    const address=server, language=locale
    item=null
    if(!address)return
    let active=true, expiry:number|undefined
    async function refresh(){
      const next=await invoke<Notice|null>('notice',{server:address,locale:language}).catch(()=>null)
      if(!active)return
      clearTimeout(expiry)
      item=next
      if(next?.expires!=null && next.expires-Date.now()<3*60*60*1000){
        expiry=window.setTimeout(()=>item=null,Math.max(0,next.expires-Date.now()))
      }
    }
    void refresh()
    const timer=window.setInterval(refresh,3*60*60*1000)
    return ()=>{active=false;clearInterval(timer);clearTimeout(expiry)}
  })

  function dismiss(){
    if(visible?.dismissible)void app.save({dismissedNoticeIds:[...dismissed,visible.id].slice(-50)})
  }
</script>

{#if visible}
  {const Icon=$derived(icons[visible.level])}
  {const link=$derived(visible.linkUrl)}
  <aside class={visible.level}>
    <Icon size={20}/>
    <div>
      <h4>{visible.title}</h4>
      {#if visible.body||link}
        <p>{visible.body??''}{#if link}{visible.body?' ':''}<button class="link" title={link} onclick={()=>link && openLink(link)}>{visible.linkLabel||link.replace(/\/+$/,'')}</button>{/if}</p>
      {/if}
    </div>
    {#if visible.dismissible}<button class="icon" aria-label={l('notice.dismiss')} onclick={dismiss}><X size={16}/></button>{/if}
  </aside>
{/if}

{#if unavailable}
  <aside class={custom?'info':'warning'}>
    {#if custom}<Info size={20}/>{:else}<TriangleAlert size={20}/>{/if}
    <div>
      <h4>{l(custom?'serverAi.switchedTitle':'serverAi.unavailableTitle')}</h4>
      <p>{custom?l('serverAi.switchedBody',{model:app.ai?.model||l('serverAi.yourModel')}):l('serverAi.unavailableBody')}</p>
      <div class="actions">
        <button class={custom?'link':'primary'} onclick={()=>app.page='providers'}>{l('serverAi.configure')}</button>
        {#if !custom}<button onclick={()=>app.save({aiEnabled:false})}>{l('serverAi.rawOnly')}</button>{/if}
      </div>
    </div>
    <button class="icon" aria-label={l('notice.dismiss')} onclick={()=>hiddenFor=identity}><X size={16}/></button>
  </aside>
{/if}

<style>
  aside{--tone:#3b82f6;display:flex;align-items:flex-start;gap:12px;padding:14px 16px;margin-bottom:24px;border-radius:12px;border:1px solid color-mix(in srgb,var(--tone) 40%,transparent);background:color-mix(in srgb,var(--tone) 10%,transparent);color:var(--text)}
  aside.warning{--tone:#f59e0b}aside.critical{--tone:#ef4444}aside>:global(svg){color:var(--tone);margin-top:2px}
  aside>div{min-width:0;flex:1;overflow-wrap:anywhere}h4{font-weight:600}p{margin-top:4px;font-size:12px;line-height:1.625;color:var(--muted);white-space:pre-line}
  .actions{margin-top:12px;flex-wrap:wrap}.actions button{min-height:28px;padding:4px 12px;font-size:12px}button.link{display:inline;min-height:0;font-size:12px;padding:0;text-decoration:underline;text-underline-offset:2px;overflow-wrap:anywhere;max-width:100%}
  button.icon{width:24px;height:24px;min-height:24px;border-radius:50%}
</style>
