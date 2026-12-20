<script lang="ts">
  import { invoke } from '@tauri-apps/api/core'
  import { app, type AppPromptRule } from './desktop.svelte'
  import type { Model } from './routes'
  import Shortcut from './Shortcut.svelte'
  import Help from './customize/Help.svelte'
  import Toggle from './customize/Toggle.svelte'
  import Context from './customize/Context.svelte'
  import Presets from './customize/Presets.svelte'
  import Rules from './customize/Rules.svelte'
  import { choices, orderedRules, type Preset, type PromptLanguage } from './customize/prompts'

  const p = $derived(app.prefs!)
  const l = $derived(app.l)
  const t = $derived(app.t)
  const language:PromptLanguage = $derived(p['ai.builtinPromptLanguage']==='en' ? 'en' : 'zh-CN')
  const definitions = $derived(app.library!.presets[language])
  const saved = $derived((p.promptPresets as Preset[] | undefined) ?? [])
  const presets = $derived(choices(definitions,saved,language))
  const rules = $derived(orderedRules(p.appPromptRules as AppPromptRule[] | undefined,app.library!.rules))
  const canClean = $derived(p.aiEnabled || !!p.shortcutToggleAi)
  const seconds = $derived(p.aiMinDurationSec ?? 0)
  const mode = $derived(p.workMode)
  const profile = $derived(app.asr?.id)
  let integrated = $state(false)
  $effect(()=>{
    if(mode!=='cloud_api') return
    void profile
    let current = true
    invoke<Model|null>('active_model').then(model=>{if(current) integrated=!!model?.integrated}).catch(app.error)
    return ()=>{ current=false }
  })
  async function changeDuration(input:HTMLInputElement) {
    const value = Math.max(0,Math.min(300,Math.round(input.valueAsNumber || 0)))
    input.value = String(value)
    if(value!==seconds && !await app.save({aiMinDurationSec:value})) input.value = String(seconds)
  }
</script>

<div class="page-title">
  <div class="actions"><h1>{l('nav.aiInstructions')}</h1><Help label={l('nav.aiInstructions')} text={l('aiInstructions.subtitle')}/></div>
</div>
<div class="stack">
  <section class="group">
    <div class="line main-toggle">
      <div>
        <h2>{l('titleBar.aiCleanup')}</h2>
        <small>{l(p.aiEnabled ? 'aiProofread.onDesc':'aiProofread.offDesc')}</small>
      </div>
      <Toggle name="aiEnabled" label={l('titleBar.aiCleanup')} checked={p.aiEnabled}/>
    </div>
    <Shortcut name="shortcutToggleAi" label={l('aiProofread.shortcutLabel')} hint={l('aiProofread.shortcutDesc')}/>
    <div class="line">
      <div>
        <div class="actions threshold">
          <label for="threshold" class={{inert:!canClean}}>{l('aiProofread.minDurationLabel')}</label>
          {#if canClean}
            <span class={{badge:true,highlight:seconds>0}}>{seconds ? l('aiProofread.minDurationActiveHint',{seconds}) : t('Any speech','有说话就整理')}</span>
          {/if}
        </div>
        <small id="threshold-info">{canClean ? l('aiProofread.minDurationDesc') : l('aiProofread.minDurationDisabled')}</small>
        {#if canClean}
          <small id="speech-time">{t('Count only speech, not pauses. Set 0–300 seconds. At 0, silence is still skipped.','只计算实际说话的时间，不计停顿。可设 0–300 秒；设为 0 也会跳过静音。')}</small>
        {/if}
        {#if p.workMode==='cloud_api' && integrated}
          <small class="warning">{t('Omni can still rewrite short speech during recognition.','Omni 在识别时仍可能改写短语音。')}</small>
        {/if}
      </div>
      <div class="actions unit">
        <input id="threshold" type="number" min="0" max="300" step="1" value={seconds} disabled={!canClean}
          aria-describedby={canClean?'threshold-info speech-time':'threshold-info'} placeholder={l('aiProofread.minDurationOff')}
          onchange={e=>changeDuration(e.currentTarget)} onkeydown={e=>{if(e.key==='Enter') e.currentTarget.blur()}}/>
        {l('aiProofread.seconds')}
      </div>
    </div>
  </section>
  <Context {language}/>
  <section class="group row">
    <div>
      <h2 class={{inert:!canClean}}>{l('hotwordInject.title')}</h2>
      <small>{l(canClean ? 'hotwordInject.desc':'aiInstructions.requiresAiCleanup')}</small>
    </div>
    <Toggle name="injectHotwordsToPrompt" label={l('hotwordInject.title')} checked={canClean && !!p.injectHotwordsToPrompt} disabled={!canClean}/>
  </section>
  <Presets {presets} {definitions} {language} {saved} {rules}/>
  <Rules {rules} {presets}/>
</div>

<style>
  small {margin-top:4px; line-height:1.55}
  .threshold {flex-wrap:wrap; font-weight:500}
  .badge {border-radius:24px; font-size:12px}
  .highlight {color:var(--primary); background:color-mix(in srgb,var(--primary) 10%,transparent)}
  .unit,.inert {color:var(--muted)}
  .unit input {width:68px; text-align:right; font-variant-numeric:tabular-nums}
  .main-toggle {margin-bottom:20px}
</style>
