<script lang="ts">
  import {ArrowLeft,ArrowRight,CircleCheck,Download,Globe,Mic,Pause,Sparkles} from '@lucide/svelte'
  import {app,keyName} from './desktop.svelte'
  import Permissions from './setup/Permissions.svelte'
  import ConfirmKey from './setup/ConfirmKey.svelte'
  import Shortcut from './Shortcut.svelte'
  import icon from './brand/icon-128.png'
  const l=$derived(app.l)
  const t=$derived(app.t)
  const p=$derived(app.prefs!)
  const mac=$derived(app.health?.os==='macos')
  const steps=$derived(['welcome','features',...(mac?['permissions']:[]),'hotkey','try','done'])
  const features=[{id:'handsFree',icon:Mic,color:'#3b82f6'},{id:'ai',icon:Sparkles,color:'#f59e0b'},{id:'deploy',icon:Globe,color:'#10b981'}]
  let index=$state(0)
  let saving=$state(false)
  let confirmed=$state(false)
  const page=$derived(steps[index])
  const key=$derived(keyName(p.shortcutHandsFree,t))
  const model=$derived(app.selected)
  const local=$derived(p.workMode==='local')
  const ready=$derived(!!p.shortcutHandsFree&&app.health?.keys&&(!mac||app.health.microphone==='authorized')&&(local?model?.installed:p.workMode==='server'?!!p['server.url']:!!p['cloudAsr.activeProfileId']))
  async function finish(){saving=true;await app.save({onboardingComplete:true});saving=false}
</script>
<div class="guide">
  <section aria-label={l('welcome.title')}>
    {#key page}
      <div aria-live="polite">
        {#if page==='welcome'}
          <div class="center">
            <img src={icon} width="80" height="80" alt="SayIt"/>
            <h1>{l('welcome.title')}</h1>
            <p class="help tagline">{l('welcome.tagline')}</p><p class="help faint">{l('welcome.subtitle')}</p>
          </div>
        {:else if page==='features'}
          <h2>{l('welcome.featuresTitle')}</h2>
          <div class="fields">
            {#each features as feature}
              <div class="inline"><span class="feature" style:color={feature.color}><feature.icon size={21}/></span>
                <div><strong>{l(`welcome.feature.${feature.id}.title`)}</strong><p class="help">{l(`welcome.feature.${feature.id}.desc`)}</p></div>
              </div>
            {/each}
          </div>
        {:else if page==='permissions'}
          <h2 class="compact">{l('welcome.permissionsTitle')}</h2><p class="help center caption">{l('welcome.permissionsDesc')}</p><Permissions/>
        {:else if page==='hotkey'}
          <ConfirmKey bind:confirmed bind:saving/>
        {:else if page==='try'}
          <h2>{l('welcome.tryTitle')}</h2>
          <div class="fields">
            <div class="group"><Shortcut name="shortcutHandsFree" label={l('welcome.handsFreeShortcut')} hint={l('welcome.clickToChange')} allowClear={false}/></div>
            <div class="group">
              <div class="row"><div><strong>{l('welcome.currentMode')}</strong><small>{l(local?'mode.local':p.workMode==='server'?'mode.server':'mode.cloudApi')}</small></div>
                {#if ready}<small class="good">{l('workMode.badge.ready')}</small>{:else}<small>{l('welcome.needsSetup')}</small>{/if}
              </div>
              {#if local&&model&&!model.installed}
                <div class="row download">
                  <span>{model.name}<small>{Math.round(model.bytes/1048576)} MB</small></span>
                  {#if app.progress?.id===model.id}
                    <button onclick={()=>app.model('pause',model.id)} aria-label={t('Pause download','暂停下载')}><Pause size={14}/>{Math.floor(100*app.progress.bytes/Math.max(1,app.progress.total))}%</button>
                  {:else}<button disabled={!!app.progress} onclick={()=>app.model('download',model.id)}><Download size={14}/>{model.partial?t('Resume','继续'):l('local.download')}</button>{/if}
                </div>
              {/if}
            </div>
            <div class="group">
              <label for="try-it"><strong>{l(ready?'welcome.voiceTestReady':'welcome.voiceTest')}</strong></label>
              {#if ready}<small>{l('welcome.testHint',{key})}</small>{/if}
              <textarea id="try-it" rows="3" disabled={!ready} placeholder={ready?l('welcome.testPlaceholder',{key}):l('welcome.testUnavailable')}></textarea>
              {#if !ready}<small>{l('welcome.testUnavailableHint',{key})}</small>{/if}
            </div>
          </div>
        {:else}
          <div class="center"><span class="done good"><CircleCheck size={32}/></span>
            <h2 class="compact">{l('welcome.readyTitle')}</h2><p class="help">{l('welcome.readyHint',{key})}</p><small class="faint">{l('welcome.readySubHint')}</small>
          </div>
        {/if}
      </div>
    {/key}
    {#if app.problem}<small class="danger problem" role="alert">{app.problem}</small>{/if}
    <footer class="row">
      <div class="dots" aria-hidden="true">{#each steps as step}<i class={{current:page===step}}></i>{/each}</div>
      <div class="actions">
        {#if index>0}<button class="quiet" disabled={saving||app.busy} onclick={()=>index--}><ArrowLeft size={14}/>{l('common.back')}</button>
        {:else}<button class="quiet" disabled={saving} onclick={finish}>{l('common.skip')}</button>{/if}
        <button class="primary" disabled={saving||app.busy} onclick={()=>page==='done'?finish():index++}>{l(page==='done'?'welcome.start':'common.next')}<ArrowRight size={14}/></button>
      </div>
    </footer>
  </section>
</div>
<style>
  .guide{display:grid;position:fixed;inset:0;place-items:center;z-index:100;background:color-mix(in srgb,var(--bg) 95%,transparent);backdrop-filter:blur(5px)}section{width:min(512px,100vw);max-height:90vh;overflow:auto;padding:32px 24px}.center,h2{text-align:center}h1{font:800 30px/36px Nunito,sans-serif;letter-spacing:-.025em}h2{font-weight:700;font-size:20px;margin-bottom:20px}h2.compact{margin-bottom:8px}.caption{margin-bottom:20px}img,.done{margin:0 auto 24px;display:block;border-radius:16px}.tagline{font-size:16px;margin-top:12px}.faint{opacity:.75;margin-top:6px}.feature,.done{display:grid;place-items:center;flex-shrink:0;background:color-mix(in srgb,currentColor 10%,transparent)}.feature{width:42px;height:42px;border-radius:12px}.done{width:64px;height:64px;border-radius:50%}.group{padding:16px}.download,.problem{margin-top:12px}.problem{overflow-wrap:anywhere}textarea{width:100%;margin-top:8px;resize:none;padding:12px}footer{margin-top:32px}.dots{display:flex;gap:6px}i{border-radius:4px;background:color-mix(in srgb,var(--muted) 20%,transparent);width:6px;height:6px;transition:width .2s}i.current{background:var(--primary);width:24px}footer button{font-size:14px;padding:8px 16px}footer .primary{padding-inline:20px}
</style>
