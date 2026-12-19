<script lang="ts">
  import { onDestroy, onMount, untrack } from 'svelte'
  import { Crosshair, Trash2 } from '@lucide/svelte'
  import { invoke } from '@tauri-apps/api/core'
  import { app, type AppPromptRule } from '../desktop.svelte'
  import { presetName, type Preset } from './prompts'

  let {rule, presets, save, cancel, remove}:{
    rule?:AppPromptRule; presets:Preset[]; save:(rule:AppPromptRule)=>Promise<boolean>;
    cancel:()=>void; remove?:()=>Promise<void>
  } = $props()
  const l = $derived(app.l)
  const mac = $derived(app.health?.os==='macos')
  const field = (key:string)=>l(`appPrompt.${key}${mac?'Mac':''}`)
  const seconds = 5
  let nameField=$state<HTMLInputElement>()!
  let saving = $state(false)
  let deleting = $state(false)
  let prompt = $state('')
  let name = $state('')
  let process = $state('')
  let presetId = $state('')
  let remaining = $state(0)
  let detecting = $state(false)
  let hint = $state('')
  let timer:number
  let disposed = false
  const processes = $derived(process.split(/[,，\n]/).map(v=>v.trim()).filter(Boolean))
  const legacyMatcher = $derived(rule && !rule.matcher.processNames?.length && (rule.matcher.windowClasses?.length || rule.matcher.automationIds?.length || rule.matcher.windowTitleIncludes?.length))
  const chosen = $derived(presets.some(p=>p.id===presetId) ? presetId : '')
  const dirty = $derived(!rule || name!==rule.name || prompt!==rule.promptAppend || chosen!==(rule.presetId||'') || process!==(rule.matcher.processNames||[]).join(', '))
  const valid = $derived(name.trim() && (processes.length || legacyMatcher))
  function load(source?:AppPromptRule) {
    name = source?.name ?? ''
    process = source?.matcher.processNames?.join(', ') ?? ''
    prompt = source?.promptAppend ?? ''
    presetId = source?.presetId ?? ''
  }
  untrack(()=>load(rule))
  onMount(()=>{if(!rule)nameField.focus()})
  onDestroy(()=>{disposed=true; clearInterval(timer)})
  function detect() {
    hint = ''
    remaining = seconds
    detecting=true
    timer = window.setInterval(async ()=>{
      if(--remaining>0) return
      clearInterval(timer)
      try {
        const current = await invoke<{processName:string;windowTitle?:string;bundleId?:string}|null>('active_app')
        if(disposed) return
        const program = ((mac && current?.bundleId) || current?.processName || '').trim()
        if(!program) hint = field('detectMissing')
        else if(/^(?:sayit(?:-desktop)?(?:\.exe)?|com\.sayit\.app|io\.github\.samuelhe52\.sayit)$/i.test(program)) hint = l('appPrompt.detectSayIt')
        else {
          process = program
          hint = l('appPrompt.detectFound',{process,title:current?.windowTitle?l('appPrompt.detectTitle',{title:current.windowTitle}):''})
        }
      } catch { hint = field('detectFailed') }
      finally {detecting=false}
    },1000)
  }
  async function submit() {
    if(!valid || saving || detecting) return
    const id = rule?.id ?? `custom_${crypto.randomUUID()}`
    const next:AppPromptRule = {
      id,appId:id,enabled:true,builtin:false,...rule,
      name:name.trim(),matcher:{...rule?.matcher,processNames:processes},presetId:chosen||undefined,promptAppend:prompt.trim()
    }
    saving=true
    if(await save(next)) load(next)
    saving=false
  }
  async function reset() {
    const original = app.library!.rules.find(item=>item.id===rule?.id)
    if(!original) return
    saving=true
    if(await save(original)) load(original)
    saving=false
  }
</script>

<form class={{creating:!rule}} onsubmit={e=>{e.preventDefault();void submit()}}>
  {#if !rule?.builtin}
    <div class="pair">
      <label>{l('appPrompt.appName')}
        <input bind:this={nameField} bind:value={name} placeholder={l('appPrompt.appNamePlaceholder')}/>
      </label>
      <div>
        <label for={rule?`process-${rule.id}`:'new-process'}>{field('processName')}</label>
        <div class="actions">
          <input id={rule?`process-${rule.id}`:'new-process'} bind:value={process} placeholder={field('processPlaceholder')}/>
          <button type="button" disabled={detecting || saving} onclick={detect}>
            <Crosshair size={14}/>{remaining ? l('appPrompt.detectCountdown',{seconds:remaining}) : l('appPrompt.detectCurrent')}
          </button>
        </div>
      </div>
    </div>
    <small aria-live="polite">{remaining ? l('appPrompt.switchHint') : hint || l(mac?'appPrompt.detectHintMac':'appPrompt.detectHint',{seconds})}</small>
  {/if}
  <label>{l('appPrompt.basePreset')}
    <select value={chosen} onchange={e=>presetId=e.currentTarget.value}>
      <option value="">{l('appPrompt.inheritGlobal')}</option>
      {#each presets as preset (preset.id)}<option value={preset.id}>{presetName(preset)}</option>{/each}
    </select>
  </label>
  <label>{l('appPrompt.appendPrompt')}
    <textarea rows={rule?1:2} bind:value={prompt} placeholder={l(rule?'appPrompt.appendPlaceholder':'appPrompt.appendPlaceholderNew')}></textarea>
  </label>
  <div class="actions end">
    {#if rule?.builtin}
      <button type="button" disabled={saving} onclick={reset}>{l('appPrompt.restoreDefault')}</button>
    {:else if rule}
      {#if deleting}
        <button type="button" onclick={()=>deleting=false}>{l('appPrompt.cancel')}</button>
        <button type="button" class="danger" onclick={remove}>{l('appPrompt.confirmDelete')}</button>
      {:else}
        <button type="button" disabled={saving} onclick={()=>deleting=true}><Trash2 size={14}/>{l('appPrompt.delete')}</button>
      {/if}
    {/if}
    {#if !deleting}<button type="button" disabled={saving} onclick={cancel}>{l('appPrompt.cancel')}</button>{/if}
    <button type="submit" class="primary" disabled={!dirty || !valid || saving || detecting}>{l(saving?'appPrompt.saving':rule?'appPrompt.saveRule':'appPrompt.add')}</button>
  </div>
</form>

<style>
  form {display:grid; gap:12px; grid-template-columns:minmax(0,1fr); padding:12px 16px; border-top:1px solid var(--border)}
  .creating {border:1px dashed var(--border); border-radius:8px; padding:16px}
  .pair {display:grid; gap:12px; grid-template-columns:repeat(auto-fit,minmax(min(258px,100%),1fr))}
  label {display:grid; font-size:12px; gap:5px}
  .pair .actions {margin-top:5px}
  input,select,textarea {width:100%; font-weight:400; font-size:14px}
  textarea {font-size:12px; field-sizing:content; min-height:36px; max-height:160px}
  small {overflow-wrap:anywhere}
  .end {flex-wrap:wrap}
</style>
