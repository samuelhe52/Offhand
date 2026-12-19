<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {Clock, Mic, Type, X, Zap} from '@lucide/svelte'
  import {app,keyName} from './desktop.svelte'
  import Bulletin from './Bulletin.svelte'
  const l=$derived(app.l), t=$derived(app.t)
  const stats=$derived(app.totals)
  const shortcut=$derived(keyName(app.prefs!.shortcutHandsFree,t))
  const cards=[[Clock,'statTotalTime'],[Mic,'statChars'],[Zap,'statSavedTime'],[Type,'statSpeed']] as const
  const recent=$derived(app.recent.find(r=>r.llmText||r.asrText))
  let feedback=$state(''),sending=$state(false),exclude=$state(false)
  const attached=$derived(exclude?undefined:recent)
  const server=$derived(String(app.prefs!['server.url']??'').trim())
  const chars=$derived(stats.characters)
  function compact(n:number){
    if(t('en','zh')==='en')return new Intl.NumberFormat('en',{notation:'compact',maximumFractionDigits:1}).format(n)
    if(n<1000)return String(n)
    const scale=n>=10000?10000:1000
    return l(scale===10000?'home.compactTenThousand':'home.compactThousand',{value:(n/scale).toFixed(1)})
  }
  async function send(){
    if(sending||feedback.trim().length<2||!server)return
    sending=true
    try{
      await invoke('feedback',{message:feedback.trim(),server,transcript:attached?{asr_text:attached.asrText,ai_text:attached.llmText,duration_sec:attached.durationSec}:null})
      feedback='';exclude=false;app.inform(l('feedback.sent'))
    }catch(error){app.error(error)}finally{sending=false}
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
<Bulletin/>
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
<h2>{l('feedback.title')}</h2>
<form class="group" onsubmit={e=>{e.preventDefault();void send()}}>
  {#if attached}
    <div class="attachment">
      <button type="button" class="icon" aria-label={l('feedback.removeTranscript')} onclick={()=>exclude=true}><X size={13}/></button>
      {l('feedback.lastTranscript')}<blockquote class="truncate">{attached.llmText||attached.asrText}</blockquote>
    </div>
  {/if}
  <textarea aria-label={l('feedback.title')} maxlength="1000" rows="2" bind:value={feedback} placeholder={l('feedback.placeholder')}></textarea>
  <div class="row">
    <small>
      {#if feedback.trim().length>0}
        {#if server}{t('Send to','发送至')} {server}{:else}<button type="button" class="link" onclick={()=>app.page='speech'}>{t('Set up a private server to send feedback.','请先设置用于提交反馈的私有服务器。')}</button>{/if}
      {/if}
    </small>
    <button class={{primary:!!server&&feedback.trim().length>=2}} disabled={!server||feedback.trim().length<2||sending}>{l(sending?'feedback.sending':'feedback.send')}</button>
  </div>
</form>
<style>
  .intro{margin:16px 0 32px}.tip{padding:20px;text-align:center;border:1px solid var(--border);background:color-mix(in srgb,var(--subtle) 35%,transparent);border-radius:12px;margin-bottom:24px}.tip kbd{font-size:12px}.stats{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px}.stat{display:flex;align-items:center;gap:16px}.glyph{color:var(--muted);background:var(--subtle);border-radius:8px;width:44px;height:44px;flex-shrink:0;display:grid;place-items:center}.statValue{font-size:24px;line-height:32px;font-weight:700}.statValue span{font-size:14px;line-height:20px;color:var(--muted);font-weight:400}h2{margin:24px 0 12px}form.group{padding:16px;box-shadow:none}.attachment{border-radius:8px;padding:8px 12px;background:color-mix(in srgb,var(--subtle) 70%,transparent);color:var(--muted);margin-bottom:8px}.attachment button{float:right;height:20px;min-height:20px;width:20px}blockquote{margin-top:4px;border-left:2px solid var(--dim);padding-left:8px;opacity:.78;user-select:text}textarea{resize:none;background:transparent;border:0;outline:none!important;width:100%;padding:3px 0}.row>button{border-radius:16px;min-height:28px;padding:4px 16px;font-size:12px}.row>button:disabled{background:var(--subtle);border-color:transparent}.row small{overflow-wrap:anywhere}
  @media(max-width:880px){.stat{gap:10px;padding:16px}.statValue{font-size:21px}.glyph{width:36px;height:36px}}
</style>
