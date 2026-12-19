<script lang="ts">
  import { tick } from 'svelte'
  import { Pencil, Plus, Trash2 } from '@lucide/svelte'
  import { app, keyName, type AppPromptRule, type Preferences } from '../desktop.svelte'
  import Shortcut from '../Shortcut.svelte'
  import { baseHash, languageOf, presetName, type Choice, type Preset, type PromptLanguage } from './prompts'
  import { moved } from './lists'
  import Help from './Help.svelte'
  import Grip from './Grip.svelte'

  let {presets, definitions, saved, language, rules}:{
    presets:Choice[]; definitions:Preset[]; saved:Preset[]; language:PromptLanguage; rules:AppPromptRule[]
  } = $props()
  const l = $derived(app.l)
  const p = $derived(app.prefs!)
  const shortcuts = $derived((p.presetShortcuts as Record<string,string> | undefined) ?? {})
  const active = $derived(presets.find(item=>item.id===p.activePresetId)?.id ?? presets[0]?.id)
  const custom = $derived(presets.slice(definitions.length))
  const sort = $derived(custom.length>1)
  let editor=$state<HTMLDivElement>()!
  let draft = $state<Preset>()
  let shortcut = $state('')
  let removing = $state('')
  let saving = $state(false)
  const creating = $derived(draft && !presets.some(item=>item.id===draft?.id))
  const missing = $derived(!draft?.name.trim() ? (!draft?.systemPrompt.trim() ? 'missingBoth':'missingName') : !draft.systemPrompt.trim() ? 'missingPrompt':'')

  async function start(preset?:Preset) {
    removing = ''
    draft = preset ? {...preset} : {id:crypto.randomUUID(),name:'',systemPrompt:''}
    shortcut = shortcuts[draft.id] || ''
    await tick()
    editor?.querySelector<HTMLElement>('input:not(:disabled),textarea')?.focus()
    editor?.scrollIntoView({block:'nearest'})
  }
  function template(id:string) {
    const source = presets.find(item=>item.id===id)
    if(draft && source) draft.systemPrompt = source.systemPrompt
  }
  function restore() {
    const original = definitions.find(item=>item.id===draft?.id)
    if(draft && original) draft.systemPrompt = original.systemPrompt
  }
  async function save() {
    if(!draft || missing || saving) return
    const {id,systemPrompt} = draft
    const original = definitions.find(item=>item.id===id)
    let promptPresets:Preset[]
    if(original) {
      promptPresets = saved.filter(item=>item.id!==id || languageOf(item)!==language)
      if(systemPrompt!==original.systemPrompt) {
        promptPresets.push({id,name:original.name,systemPrompt,builtin:true,builtinPromptLanguage:language,builtinPromptBaseHash:baseHash(original.systemPrompt)})
      }
    } else {
      const item = {id,name:draft.name.trim(),systemPrompt}
      promptPresets = creating ? [...saved,item] : saved.map(old=>old.id===id?item:old)
    }
    const patch:Partial<Preferences> = {promptPresets}
    if((shortcuts[id]||'')!==shortcut) {
      const next = {...shortcuts}
      delete next[id]
      if(shortcut) {
        for(const key in next) if(next[key]===shortcut) delete next[key]
        next[id] = shortcut
      }
      patch.presetShortcuts = next
    }
    saving = true
    if(await app.save(patch)) draft = undefined
    saving = false
  }
  async function remove(id:string) {
    if(removing!==id) {removing=id; return}
    const presetShortcuts = {...shortcuts}
    delete presetShortcuts[id]
    const patch:Partial<Preferences> = {promptPresets:saved.filter(item=>item.id!==id),presetShortcuts}
    if(active===id) patch.activePresetId = 'intent'
    if(rules.some(rule=>rule.presetId===id)) patch.appPromptRules = rules.map(rule=>rule.presetId===id ? {...rule,presetId:undefined} : rule)
    if(await app.save(patch)) {
      if(draft?.id===id) draft=undefined
      removing=''
    }
  }
  async function changeLanguage(next:PromptLanguage) {
    if(next===language) return
    saving = true
    if(await app.save({'ai.builtinPromptLanguage':next})) draft=undefined
    saving = false
  }
  function move(from:number,to:number) {
    const ids = new Set(definitions.map(item=>item.id))
    return app.save({promptPresets:[...saved.filter(item=>ids.has(item.id)), ...moved(custom,from,to)]})
  }
  async function select(input:HTMLInputElement) {
    if(!await app.save({activePresetId:input.value})) {
      const group = input.closest('section')!
      for(const radio of group.querySelectorAll<HTMLInputElement>('input[type=radio]')) radio.checked=radio.value===active
    }
  }
</script>

<section class="group fields">
  <div class="row header">
    <div class="actions"><h2>{l('promptPreset.title')}</h2><Help label={l('promptPreset.title')} text={l('promptPreset.desc')}/></div>
    <div class="actions">
      <div role="group" aria-label={l('promptPreset.promptLanguage')} class="languages">
        {#each ['zh-CN','en'] as lang}
          <button class="quiet" aria-pressed={language===lang} disabled={saving} onclick={()=>changeLanguage(lang as PromptLanguage)}>{l(lang==='en'?'promptPreset.languageEn':'promptPreset.languageZh')}</button>
        {/each}
      </div>
      <button disabled={saving} onclick={()=>start()}><Plus size={13}/>{l('promptPreset.new')}</button>
    </div>
  </div>
  {#if draft}
    {#key draft.id}
      <div class="editor" bind:this={editor}>
        <strong>{creating ? l('promptPreset.createTitle') : l('promptPreset.editTitle',{name:presetName(draft)})}</strong>
        <label>{l('promptPreset.name')}
          {#if draft.builtin}
            <input disabled value={presetName(draft)}/>
          {:else}
            <input placeholder={l('promptPreset.namePlaceholder')} bind:value={draft.name}/>
          {/if}
        </label>
        {#if creating}
          <label>{l('promptPreset.template')}
            <select onchange={e=>template(e.currentTarget.value)}>
              <option value="">{l('promptPreset.noTemplate')}</option>
              {#each presets as preset (preset.id)}
                <option value={preset.id}>{preset.builtin ? l('promptPreset.builtinSuffix',{name:presetName(preset)}) : preset.name}</option>
              {/each}
            </select>
            <small>{l('promptPreset.templateHint')}</small>
          </label>
        {/if}
        <label>{l('promptPreset.systemPrompt')}
          <small>{l('promptPreset.systemPromptHint')}</small>
          <textarea rows="8" bind:value={draft.systemPrompt} placeholder={l('promptPreset.systemPromptPlaceholder')}></textarea>
        </label>
        <div class="shortcut">
          <Shortcut name="presetShortcuts" label={l('promptPreset.shortcut')} hint={l(app.health?.os==='macos'?'promptPreset.shortcutHintMac':'promptPreset.shortcutHint')}
            value={shortcut} onchange={value=>shortcut=value}/>
        </div>
        <div class="actions end">
          {#if missing}<small>{l(`promptPreset.${missing}`)}</small>{/if}
          {#if draft.builtin}<button class="quiet" disabled={saving} onclick={restore}>{l('promptPreset.restoreDefault')}</button>{/if}
          <button disabled={saving} onclick={()=>draft=undefined}>{l('promptPreset.cancel')}</button>
          <button class="primary" disabled={!!missing || saving} onclick={save}>{l('promptPreset.save')}</button>
        </div>
      </div>
    {/key}
  {/if}
  <div class="choices" role="radiogroup" aria-label={l('promptPreset.title')}>
    {#each presets as preset,i (preset.id)}
      <div class={{choice:true,selected:active===preset.id}} data-order={preset.builtin?undefined:i}>
        {#if sort && !preset.builtin}
          <Grip index={i-definitions.length} count={custom.length} label={l('promptPreset.drag',{name:presetName(preset)})} {move}/>
        {:else if sort}<span class="spacer"></span>{/if}
        <label class="inline">
          <input type="radio" name="active-preset" value={preset.id} checked={active===preset.id} onchange={e=>select(e.currentTarget)}/>
          <span class="description">
            <span class="actions">
              <span class="truncate">{presetName(preset)}</span>
              {#if preset.builtin}<span class="tag">{l('promptPreset.builtin')}</span>{/if}
              {#if preset.modified}<span class="tag modified">{l(preset.updateAvailable?'promptPreset.updateAvailable':'promptPreset.modified')}</span>{/if}
              {#if shortcuts[preset.id]}<span class="tag">{keyName(shortcuts[preset.id],app.t)}</span>{/if}
            </span>
            {#if preset.builtin}<small class="truncate" title={l(`promptPreset.builtinDesc.${preset.id}`)}>{l(`promptPreset.builtinDesc.${preset.id}`)}</small>{/if}
          </span>
        </label>
        <div class="actions controls">
          <button class="icon" disabled={saving} title={l('promptPreset.edit')} aria-label={`${l('promptPreset.edit')} ${presetName(preset)}`} onclick={()=>start(preset)}><Pencil size={14}/></button>
          {#if !preset.builtin}
            {#if removing===preset.id}
              <button onclick={()=>removing=''}>{l('common.cancel')}</button>
              <button class="danger" onclick={()=>remove(preset.id)}>{l('common.delete')}</button>
            {:else}
              <button class="icon danger" disabled={saving} title={l('promptPreset.delete')} aria-label={`${l('promptPreset.delete')} ${preset.name}`} onclick={()=>remove(preset.id)}><Trash2 size={14}/></button>
            {/if}
          {/if}
        </div>
      </div>
    {/each}
  </div>
</section>

<style>
  section,.choices,.editor {min-width:0; grid-template-columns:minmax(0,1fr)}
  .header {flex-wrap:wrap}
  .header button {padding:4px 9px; min-height:28px; font-size:12px}
  .languages {display:flex; gap:4px}
  .languages button {color:var(--muted)}
  .languages button[aria-pressed=true] {background:var(--active); color:var(--text)}
  .editor {display:grid; gap:12px; border:1px solid color-mix(in srgb,var(--primary) 30%,transparent); padding:16px; border-radius:8px; background:var(--subtle); overflow-wrap:anywhere}
  .editor label {display:grid; gap:6px; font-size:12px; font-weight:500; min-width:0}
  .editor input,.editor select,.editor textarea {width:100%; min-width:0; background:var(--card); font-weight:400}
  .editor small {font-weight:400}
  .editor textarea {font-size:12px; line-height:1.5; resize:vertical}
  .shortcut {border-top:1px solid var(--border); padding-top:12px}
  .end {flex-wrap:wrap}
  .end small {margin-right:auto}
  .choices {display:grid; gap:8px}
  .choice {display:flex; gap:8px; align-items:center; border:1px solid var(--border); border-radius:8px; padding:0 10px; min-width:0}
  .choice:hover {background:var(--hover)}
  .choice.selected {background:color-mix(in srgb,var(--primary) 5%,var(--card)); border-color:color-mix(in srgb,var(--primary) 40%,var(--card))}
  .choice label {cursor:pointer; flex:1; padding:11px 0; min-width:0; font-weight:500}
  .choice input {accent-color:var(--primary); appearance:auto; width:16px; height:16px; flex:none; margin:0}
  .description {min-width:0}
  .tag {flex:none; font-size:12px; line-height:16px; font-weight:400; color:var(--muted); border-radius:4px; border:1px solid var(--border); padding:0 4px}
  .tag.modified {color:var(--warn)}
  .description small {font-weight:400; line-height:16px}
  .spacer {width:22px}
  .controls {gap:2px; color:var(--muted)}
</style>
