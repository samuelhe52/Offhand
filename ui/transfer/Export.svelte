<script lang="ts">
  import {untrack} from 'svelte'
  import {Archive, ArrowRightLeft, Download, KeyRound, SlidersHorizontal, Sparkles, Tags, TriangleAlert} from '@lucide/svelte'
  import {app, type PromptPreset, type WordGroup} from '../desktop.svelte'
  import type {Selection} from './messages'
  import Dialog from './Dialog.svelte'

  let {onclose,onexport}:{onclose:()=>void; onexport:(selection:Selection)=>void}=$props()
  const l=$derived(app.l)
  const p=untrack(()=>app.prefs!)
  const groups=(p.customHotwordThemes as WordGroup[]|undefined)??[]
  const presets=((p.promptPresets as PromptPreset[]|undefined)??[]).filter(p=>!p.builtin&&!app.library.presets.en.some(b=>b.id===p.id))
  const rules=(p.textReplacements as unknown[]|undefined)?.length ?? 4
  let all=$state(true)
  let selectedGroups=$state(groups.map(g=>g.id))
  let selectedPresets=$state(presets.map(p=>p.id))
  let replacements=$state(rules>0)
  const count=$derived(selectedGroups.length+selectedPresets.length+Number(replacements))
  function submit() {
    onexport(all?{mode:'settings'}:{mode:'selected',groups:selectedGroups,presets:selectedPresets,replacements})
  }
</script>

<Dialog title={l('configTransfer.exportTitle')} description={l('configTransfer.exportDesc')} {onclose}>
  {#snippet icon()}<Archive size={17}/>{/snippet}
  <div class="tabs">
    <button aria-pressed={all} onclick={()=>all=true}>{l('configTransfer.fullConfig')}</button>
    <button aria-pressed={!all} onclick={()=>all=false}>{l('configTransfer.selectedConfig')}</button>
  </div>
  {#if all}
    <div class="transfer-panel">
      <div class="row"><SlidersHorizontal size={16}/><span>{l('configTransfer.appSettings')}</span><small>{l('configTransfer.appSettingsMeta')}</small></div>
      <div class="row"><KeyRound size={16}/><span>{l('configTransfer.aiProviders')}</span><span class="badge warning">{l('configTransfer.containsKeys')}</span></div>
      <div class="row"><Tags size={16}/><span>{l('configTransfer.hotwordGroups')}</span><small>{groups.length?l('configTransfer.groupCount',{count:groups.length}):l('configTransfer.none')}</small></div>
      <div class="row"><ArrowRightLeft size={16}/><span>{l('configTransfer.textReplacements')}</span><small>{rules?l('configTransfer.ruleCount',{count:rules}):l('configTransfer.none')}</small></div>
      <div class="row"><Sparkles size={16}/><span>{l('configTransfer.promptPresets')}</span><small>{presets.length?l('configTransfer.presetCount',{count:presets.length}):l('configTransfer.none')}</small></div>
    </div>
    <div class="transfer-note"><TriangleAlert size={15}/>{l('configTransfer.keyWarning')}</div>
    <small>{l('configTransfer.noHistory')}</small>
  {:else}
    <section>
      <div class="row heading"><Tags size={14}/><span>{l('configTransfer.hotwordGroups')}</span>
        {#if groups.length>1}<button class="link" onclick={()=>selectedGroups=selectedGroups.length===groups.length?[]:groups.map(g=>g.id)}>{l(selectedGroups.length===groups.length?'configTransfer.clear':'configTransfer.selectAll')}</button>{/if}
      </div>
      <div class="transfer-panel">
        {#each groups as group (group.id)}
          <label class="row"><input type="checkbox" value={group.id} bind:group={selectedGroups}/><span class="truncate">{group.name}</span><small>{l('configTransfer.wordCount',{count:group.words.length})}</small></label>
        {:else}<small>{l('configTransfer.noHotwords')}</small>{/each}
      </div>
    </section>
    <section>
      <div class="row heading"><ArrowRightLeft size={14}/><span>{l('configTransfer.textReplacements')}</span></div>
      <div class="transfer-panel">
        {#if rules}<label class="row"><input type="checkbox" bind:checked={replacements}/><span>{l('configTransfer.allReplacementRules')}</span><small>{l('configTransfer.ruleCount',{count:rules})}</small></label>
        {:else}<small>{l('configTransfer.noReplacements')}</small>{/if}
      </div>
    </section>
    <section>
      <div class="row heading"><Sparkles size={14}/><span>{l('configTransfer.promptPresets')}</span>
        {#if presets.length>1}<button class="link" onclick={()=>selectedPresets=selectedPresets.length===presets.length?[]:presets.map(p=>p.id)}>{l(selectedPresets.length===presets.length?'configTransfer.clear':'configTransfer.selectAll')}</button>{/if}
      </div>
      <div class="transfer-panel">
        {#each presets as preset (preset.id)}
          <label class="row"><input type="checkbox" value={preset.id} bind:group={selectedPresets}/><span class="truncate">{preset.name}</span></label>
        {:else}<small>{l('configTransfer.noPresets')}</small>{/each}
      </div>
    </section>
    <small>{l(groups.length||presets.length||rules?'configTransfer.safeToShare':'configTransfer.nothingToShare')}</small>
  {/if}
  {#snippet footer()}
    <small>{all?l('configTransfer.singleJson'):count?l('configTransfer.selectedCount',{count}):l('configTransfer.nothingSelected')}</small>
    <div class="actions"><button class="quiet" onclick={onclose}>{l('configTransfer.cancel')}</button>
      <button class="primary" disabled={!all&&!count} onclick={submit}><Download size={14}/>{l('configTransfer.export')}</button>
    </div>
  {/snippet}
</Dialog>

<style>
  .tabs{display:flex;gap:2px;border-radius:9px;background:var(--subtle);padding:3px}
  .tabs button{flex:1;border:0;background:transparent;box-shadow:none;color:var(--muted);font-size:12px}
  .tabs button[aria-pressed=true]{background:var(--card);color:var(--text);box-shadow:0 1px 3px #0002}
  span:not(.badge){flex:1;min-width:0}.row :global(svg),.heading,.link{color:var(--muted)}
  .heading{font-size:12px;gap:6px;margin-bottom:6px}.link{min-height:0;padding:0;font-size:12px}
  label{cursor:pointer}label:hover{background:var(--hover)}input[type=checkbox]{width:17px;height:17px;min-height:0;accent-color:var(--primary);margin:0}input:not(:checked)+span{color:var(--muted)}
</style>
