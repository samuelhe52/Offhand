<script lang="ts">
  import {Clock, Copy, Mic, Type, Zap} from '@lucide/svelte'
  import {app,keyName} from './desktop.svelte'
  import Permissions from './setup/Permissions.svelte'
  const l=$derived(app.l), t=$derived(app.t)
  const stats=$derived(app.totals)
  const health=$derived(app.health!)
  const blocked=$derived(health.os==='macos'&&(!health.permission||health.microphone!=='authorized'))
  const shortcut=$derived(keyName(app.prefs!.shortcutHandsFree,t))
  const cards=[[Clock,'statTotalTime'],[Mic,'statChars'],[Zap,'statSavedTime'],[Type,'statSpeed']] as const
  const recent=$derived(app.recent.map(r=>({...r,text:r.llmText||r.asrText})).filter(r=>r.text.trim()))
  const clock=$derived(new Intl.DateTimeFormat(t('en','zh-CN'),{month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}))
  const chars=$derived(stats.characters)
  function compact(n:number){
    if(t('en','zh')==='en')return new Intl.NumberFormat('en',{notation:'compact',maximumFractionDigits:1}).format(n)
    if(n<1000)return String(n)
    const scale=n>=10000?10000:1000
    return l(scale===10000?'home.compactTenThousand':'home.compactThousand',{value:(n/scale).toFixed(1)})
  }
</script>
{#snippet chip(key:string)}
  {const parts=$derived(l(key).split('{key}'))}
  {parts[0]}<kbd>{shortcut}</kbd>{parts[1]??''}
{/snippet}
{#snippet time(minutes:number)}
  {#if minutes>=60}{Math.floor(minutes/60)} <span>{l('home.unitHours')}</span>{/if}
  {#if minutes<60||minutes%60!==0}{minutes%60} <span>{l('home.unitMinutes')}</span>{/if}
{/snippet}
<h1>{l('home.title')}</h1>
<p class="intro help">{@render chip('home.subtitle')}</p>
{#if blocked}
  <section class="group setup"><h2>{t('Offhand needs your permission first','请先授予 Offhand 权限')}</h2><Permissions/></section>
{/if}
{#if health.previousApp}
  <p class="setup warning">{t('SayIt Local is still open and answers the same shortcut, so your text could appear twice. Quit it, and turn off its Open at login setting.','SayIt Local 仍在运行，也会响应同一个快捷键，文字可能出现两次。请退出它，并关闭它的“登录时自动启动”。')}</p>
{/if}
{#if !blocked&&!health.keys&&health.keyError}
  <p class="setup warning">{#if health.os==='macos'}{l('permissions.restartHint')}{:else}{t('Shortcuts are not working: ','快捷键无法使用：')}{health.keyError}{/if}</p>
{/if}
{#if !stats.seconds&&!chars}<p class="tip help">{@render chip('home.newUserHint')}</p>{/if}
<section class="stats">
  {#each cards as [Icon,key]}
    <div class="group stat"><div class="glyph"><Icon size={20}/></div><div>
      <p class="help">{l(`home.${key}`)}</p>
      <p class="statValue">
        {#if key==='statTotalTime'}{@render time(Math.round(stats.seconds/60))}
        {:else if key==='statChars'}{compact(chars)} <span>{l('home.unitChars')}</span>
        {:else if key==='statSavedTime'}{@render time(Math.round(chars/50))}
        {:else}{stats.seconds>60?Math.round(chars*60/stats.seconds):0} <span>{l('home.unitCharsPerMinute')}</span>{/if}
      </p>
    </div></div>
  {/each}
</section>
{#if recent.length}
  <div class="row heading"><h2>{t('Recent dictations','最近的听写')}</h2><button class="link" onclick={()=>app.page='history'}>{t('View all','查看全部')}</button></div>
  <section class="group recent">
    {#each recent as entry (entry.id)}
      <div class="row">
        <small>{clock.format(entry.timestamp)}</small><span class="truncate">{entry.text}</span>
        <button class="icon" title={l('record.copy')} aria-label={l('record.copy')} onclick={()=>app.copy(entry.text)}><Copy size={14}/></button>
      </div>
    {/each}
  </section>
{/if}
<style>
  .intro{margin:16px 0 32px}.setup{margin-bottom:24px}.setup h2{margin:0 0 14px}.tip{padding:20px;text-align:center;border:1px solid var(--border);background:color-mix(in srgb,var(--subtle) 35%,transparent);border-radius:12px;margin-bottom:24px}.tip kbd{font-size:12px}.stats{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px}.stat{display:flex;align-items:center;gap:16px}.glyph{color:var(--muted);background:var(--subtle);border-radius:8px;width:44px;height:44px;flex-shrink:0;display:grid;place-items:center}.statValue{font-size:24px;line-height:32px;font-weight:700}.statValue span{font-size:14px;line-height:20px;color:var(--muted);font-weight:400}.heading{margin:24px 0 12px}.recent{padding:8px 16px}.recent .row{gap:12px;padding:6px 0}.recent .row+.row{border-top:1px solid var(--border)}.recent small{flex-shrink:0;min-width:104px}.recent span{flex:1;user-select:text}
  @media(max-width:880px){.stat{gap:10px;padding:16px}.statValue{font-size:21px}.glyph{width:36px;height:36px}}
</style>
