<script lang="ts">
  import { Pencil, RotateCcw, X } from '@lucide/svelte'
  import { app } from '../desktop.svelte'
  import type { AiProfile } from '../routes'
  import { missing, title, subtitle } from '../engines/services'
  import type { PromptLanguage } from './prompts'
  import Help from './Help.svelte'
  import Toggle from './Toggle.svelte'

  let {language}:{language:PromptLanguage} = $props()
  const p = $derived(app.prefs!)
  const l = $derived(app.l)
  const c = (key:string)=>l(`settings.contextAware.${key}`)
  const enabled = $derived(p.aiEnabled && p.contextAwareWritingEnabled)
  const instructions = $derived([
    c(app.health?.os==='macos'?'infoFunctionMac':'infoFunction'), c('infoUsage'), c('infoPrinciple')
  ].join('\n\n'))
  const original = $derived(app.library!.selection[language])
  const profileId = $derived(String(p.contextSelectionAiProfileId ?? ''))
  const profiles = $derived((p['cloudAi.profiles'] as AiProfile[] | undefined) ?? [])
  const options = $derived(profiles.map(profile=>({
    id:profile.id, title:`${title(profile)} · ${subtitle(profile)}`, complete:!missing(profile)
  })))
  const selected = $derived(options.find(item=>item.id===profileId))
  let dialog:HTMLDialogElement
  let draft = $state('')
  let saving = $state(false)
  function edit() {
    draft = String(p.contextSelectionEditPrompt ?? '').trim() || original
    dialog.showModal()
  }
  async function savePrompt(reset=false) {
    saving = true
    const text = reset ? original : draft.trim()
    const saved = await app.save({contextSelectionEditPrompt:text===original ? '' : text})
    saving = false
    if(saved) {
      if(reset) draft = original
      else dialog.close()
    }
  }
  async function choose(select:HTMLSelectElement) {
    if(!await app.save({contextSelectionAiProfileId:select.value})) select.value = profileId
  }
</script>

<section class="group">
  <div class="row lead">
    <div>
      <div class="actions"><h2 class={{inert:!p.aiEnabled}}>{c('title')}</h2><Help label={c('infoAria')} text={instructions}/></div>
      {#if p.aiEnabled}
        <small>{c('descContinue')}</small><small>{c('descSelection')}</small>
      {:else}
        <small>{l('aiInstructions.requiresAiCleanup')}</small>
      {/if}
      <button class="link" onclick={edit}><Pencil size={14}/>{c('editPrompt')}</button>
    </div>
    <Toggle name="contextAwareWritingEnabled" label={c('title')} checked={enabled} disabled={!p.aiEnabled}/>
  </div>
  {#if enabled}
    <div class="row profile">
      <div>
        <label for="selection-profile">{c('model')}</label>
        <small>{c(options.some(item=>item.complete)?'modelDesc':'modelEmpty')}</small>
      </div>
      <select id="selection-profile" value={profileId} onchange={e=>choose(e.currentTarget)}>
        <option value="">{c('sameModel')}</option>
        {#if profileId && !selected}<option value={profileId} disabled>{c('modelMissingOption')}</option>{/if}
        {#each options as item (item.id)}
          {#if item.complete || item.id===profileId}
            <option value={item.id} disabled={!item.complete}>{item.title}{item.complete?'':` · ${l('ai.status.incomplete')}`}</option>
          {/if}
        {/each}
      </select>
    </div>
    {#if profileId && !selected?.complete}<small class="warning">{c(selected?'modelIncomplete':'modelMissing')}</small>{/if}
  {/if}
</section>

<dialog bind:this={dialog} aria-labelledby="edit-prompt" oncancel={e=>{if(saving)e.preventDefault()}}>
  <div class="fields">
    <div>
      <div class="row"><h2 id="edit-prompt">{c('promptTitle')}</h2><button class="icon" aria-label={l('common.close')} disabled={saving} onclick={()=>dialog.close()}><X size={16}/></button></div>
      <p class="help">{c('promptDesc')}</p>
    </div>
    <textarea rows="14" spellcheck="false" bind:value={draft} aria-label={c('promptEditorAria')}></textarea>
    <div class="row">
      <button class="quiet" disabled={saving || draft===original} onclick={()=>savePrompt(true)}><RotateCcw size={14}/>{c('resetPrompt')}</button>
      <div class="actions">
        <button disabled={saving} onclick={()=>dialog.close()}>{l('common.cancel')}</button>
        <button class="primary" disabled={saving || !draft.trim()} onclick={()=>savePrompt()}>{saving?c('savingPrompt'):l('common.save')}</button>
      </div>
    </div>
  </div>
</dialog>

<style>
  .lead {align-items:flex-start}
  .inert {color:var(--muted)}
  small {margin-top:4px; line-height:1.55}
  .link {padding:4px 0; margin-top:6px; font-size:12px; min-height:24px}
  .profile {border-top:1px solid var(--border); margin-top:16px; padding-top:16px; flex-wrap:wrap}
  .profile div {flex:1 1 230px}
  select {width:224px; text-overflow:ellipsis}
  dialog {width:720px}
  textarea {width:100%; resize:vertical; font-size:12px; line-height:1.5}
</style>
