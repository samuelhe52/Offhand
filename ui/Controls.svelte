<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {CircleHelp,RefreshCw} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import Switch from './Switch.svelte'
  import Shortcut from './Shortcut.svelte'
  import VoiceAction from './setup/VoiceAction.svelte'
  const l=$derived(app.l)
  const t=$derived(app.t)
  const p=$derived(app.prefs!)
  const mac=$derived(app.health?.os==='macos')
  const system=$derived(app.mics.find(m=>m.default))
  let testing=$state(false)
  let peak=$state<number>()
  let testError=$state('')
  let help=$state('')
  async function test(){
    testing=true;peak=undefined;testError=''
    try{peak=await invoke<number>('test_microphone')}
    catch(error){testError=String(error)}
    finally{testing=false;await app.refreshHealth().catch(app.error)}
  }
</script>
<div class="group fields">
  <div><h2>{l('settings.shortcuts.title')}</h2><small>{l('settings.shortcuts.escHint')}</small></div>
  {#each ['handsFree','ptt'] as shortcut}
    {const label=$derived(l(`settings.shortcuts.${shortcut}`))}
    <div class="shortcut">
      <Shortcut name={shortcut==='ptt'?'shortcutPTT':'shortcutHandsFree'} {label} hint={l(`settings.shortcuts.${shortcut}Desc`)}/>
      <button class="icon" aria-label={l('settings.helpAria',{label})} aria-expanded={help===shortcut} onclick={()=>help=help===shortcut?'':shortcut}><CircleHelp size={14}/></button>
      {#if help===shortcut}<small class="explanation">{l(`settings.shortcuts.${shortcut}Help${mac?'Mac':''}`)}</small>{/if}
    </div>
  {/each}
  <VoiceAction action="translate"/>
  <VoiceAction action="ask"/>
</div>
<div class="group fields">
  <h2>{l('mic.title')}</h2>
  <div>
    <label for="input">{l('mic.select')}</label>
    <div class="actions devices">
      <select id="input" value={p.selectedMic} disabled={testing} onchange={async e=>{peak=undefined;testError='';const input=e.currentTarget;if(!await app.save({selectedMic:input.value}))input.value=p.selectedMic}}>
        <option value="">{system?l('mic.systemDefaultWith',{device:system.name}):l('mic.systemDefault')}</option>
        {#if p.selectedMic && !app.mics.some(m=>m.id===p.selectedMic)}<option value={p.selectedMic}>{l('mic.unavailable')}</option>{/if}
        {#each app.mics as mic}<option value={mic.id}>{mic.name||l('mic.unnamed',{id:mic.id.slice(0,8)})}</option>{/each}
      </select>
      <button class="icon" disabled={testing} aria-label={t('Refresh','刷新')} onclick={()=>app.devices().catch(app.error)}><RefreshCw size={14}/></button>
      <button disabled={testing||app.busy} onclick={test}>{l(testing?'mic.testing':'mic.test')}</button>
    </div>
    {#if testing||peak!==undefined}
      <div class="actions result" role="status"><progress aria-label={l('mic.test')} max="1" value={peak}></progress>{#if peak!==undefined}<small>{Math.round(peak*100)}%</small>{/if}</div>
    {:else if testError}<small role="alert" class="danger">{testError}</small>{/if}
  </div>
  <Switch name="micNoiseSuppression" label={t('Reduce background noise','降低背景噪声')}/>
</div>
<div class="group fields">
  <h2>{l('settings.prefs.title')}</h2>
  <Switch name="readySoundEnabled" label={l('settings.prefs.readySound')} hint={l('settings.prefs.readySoundDesc')}/>
  <Switch name="muteSystemAudioWhileRecording" label={l('settings.prefs.muteSystemAudio')} hint={l('settings.prefs.muteSystemAudioDesc')}/>
  <Switch name="protectClipboard" label={l('settings.prefs.protectClipboard')} hint={l('settings.prefs.protectClipboardDesc')}/>
  <Switch name="showTranscriptOnFailure" checked={p.showTranscriptOnFailure!==false} label={t('Show transcript when paste fails','粘贴失败时显示转写结果')} hint={t('When off, SayIt sounds one bell without showing a popup, copying the transcript or retrying.','关闭后只响一声提示音，不弹窗、不复制转写结果，也不重试。')}/>
  {#if p.showTranscriptOnFailure===false&&!p.historyEnabled}<small class="warning">{t('History is off. A failed paste may be unrecoverable.','历史记录已关闭。粘贴失败后文字可能无法恢复。')}</small>{/if}
</div>
<style>
  .devices,.result{margin-top:8px}.devices select,progress{flex:1;min-width:0}progress{accent-color:var(--good);height:8px}h2+small{margin-top:4px}.group.fields>:global(.line){margin-top:0}.shortcut{position:relative;padding-left:24px}.shortcut>.icon{position:absolute;left:0;top:0;width:20px;min-height:20px;height:20px;color:var(--muted);padding:0}.explanation{margin-top:10px;padding:12px;background:var(--side);border-radius:8px;white-space:pre-line}
</style>
