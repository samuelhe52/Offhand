<script lang="ts">
  import {onMount} from 'svelte'
  import {app} from './desktop.svelte'
  import Switch from './Switch.svelte'
  import Controls from './Controls.svelte'
  import Permissions from './setup/Permissions.svelte'
  const l=$derived(app.l)
  const t=$derived(app.t)
  const p=$derived(app.prefs!)
  const mac=$derived(app.health?.os==='macos')
  onMount(()=>{void app.readPrefs().catch(app.error)})
  const retention=[[7,'7d'],[30,'1m'],[90,'3m'],[-1,'forever']] as const
  const logs=[[7,'7d'],[15,'15d'],[30,'1m'],[90,'3m']] as const
</script>
<div class="page-title"><h1>{l('settings.title')}</h1></div>
<div class="stack">
  <div class="group row">
    <div><h2><label for="language">{l('settings.general.language.title')}</label></h2><p class="help">{l('settings.general.language.hint')}</p></div>
    <select id="language" value={p['ui.language']} onchange={async e=>{const input=e.currentTarget;if(!await app.save({'ui.language':input.value}))input.value=p['ui.language']}}>
      <option value="system">{l('language.auto')}</option><option value="zh-CN">{l('language.zhCN')}</option><option value="en">{l('language.en')}</option>
    </select>
  </div>
  <div class="group fields">
    <h2>{l('settings.app.title')}</h2>
    <div>
      <Switch name="launchAtLogin" label={l(mac?'settings.app.autoLaunchMac':'settings.app.autoLaunch')} hint={l(mac?'settings.app.autoLaunchDescMac':'settings.app.autoLaunchDesc')}/>
      <Switch name="startHidden" label={t('Start in the background','启动时隐藏主窗口')} hint={t('Open Offhand from the menu bar or system tray.','可从菜单栏或系统托盘打开 Offhand。')}/>
    </div>
  </div>
  {#if mac}<div class="group fields"><h2>{l('settings.macPermissions.title')}</h2><Permissions/></div>{/if}
  <Controls/>
  <div class="group retention">
    <Switch name="historyEnabled" label={l('settings.history.title')} hint={l('settings.history.desc')}/>
  </div>
  <div class="group retention">
    <Switch name="audioRetentionEnabled" disabled={!p.historyEnabled} label={l('settings.audio.title')} hint={l('settings.audio.desc')}/>
    {#if p.audioRetentionEnabled}
      <div class="row duration">
        <span class="help">{l('settings.audio.retentionLabel')}</span>
        <div role="group" aria-label={l('settings.audio.retentionLabel')}> 
          {#each retention as [days,label]}
            <button disabled={!p.historyEnabled} aria-pressed={p.audioRetentionDays===days} onclick={()=>app.save({audioRetentionDays:days})}>{l(`settings.retention.${label}`)}</button>
          {/each}
          {#if !retention.some(([days])=>days===p.audioRetentionDays)}<button aria-pressed="true" disabled>{p.audioRetentionDays} {t('days','天')}</button>{/if}
        </div>
      </div>
    {/if}
  </div>
  <div class="group row">
    <div><h2>{l('settings.log.title')}</h2><p class="help">{l('settings.log.desc')}</p></div>
    <div role="group" aria-label={l('settings.log.title')}>
      {#each logs as [days,label]}
        <button aria-pressed={(p.logRetentionDays??30)===days} onclick={()=>app.save({logRetentionDays:days})}>{l(`settings.retention.${label}`)}</button>
      {/each}
    </div>
  </div>
</div>
<style>
  .group p{margin-top:4px}.retention :global(strong){font-size:18px;font-weight:600;line-height:26px}.retention :global(small){font-size:14px;line-height:20px;margin-top:4px}.duration{padding-top:16px;margin-top:16px;border-top:1px solid var(--border);flex-wrap:wrap}[role=group]{display:flex;flex-wrap:wrap;background:var(--subtle);border-radius:8px;padding:3px;gap:2px}[role=group] button{background:transparent;border:none;box-shadow:none;font-size:12px;min-height:26px;padding:4px 10px;color:var(--muted)}[role=group] button[aria-pressed=true]{background:var(--card);color:var(--text);box-shadow:0 1px 3px #0002}
</style>
