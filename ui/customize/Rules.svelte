<script lang="ts">
  import { ChevronDown, ChevronUp, Plus } from '@lucide/svelte'
  import { app, type AppPromptRule } from '../desktop.svelte'
  import { moved } from './lists'
  import { ruleName, type Preset } from './prompts'
  import Help from './Help.svelte'
  import Grip from './Grip.svelte'
  import Toggle from './Toggle.svelte'
  import RuleEditor from './RuleEditor.svelte'

  let {rules,presets}:{rules:AppPromptRule[]; presets:Preset[]} = $props()
  const l = $derived(app.l)
  const mac = $derived(app.health?.os==='macos')
  let creating = $state(false)
  let expanded = $state<Record<string,boolean>>({})
  function matcher({matcher}:AppPromptRule) {
    if(matcher.processNames?.length) return l(mac?'appPrompt.matcherProcessMac':'appPrompt.matcherProcess',{value:matcher.processNames.join(', ')})
    const labels:string[] = []
    function add(key:string,values?:string[]) { if(values?.length) labels.push(l(`appPrompt.${key}`,{value:values.join(', ')})) }
    add('matcherWindow',matcher.windowTitleIncludes)
    add('matcherClass',matcher.windowClasses)
    add('matcherControl',matcher.automationIds)
    return labels.join(' | ')
  }
  function move(from:number,to:number) {return app.save({appPromptRules:moved(rules,from,to)})}
  function update(rule:AppPromptRule) {
    return app.save({appPromptRules:rules.map(item=>item.id===rule.id?rule:item)})
  }
  function prioritize(rule:AppPromptRule) {
    return app.save({appPromptRules:[rule,...rules.filter(item=>item.id!==rule.id)]})
  }
  async function create(rule:AppPromptRule) {
    const ok = await prioritize(rule)
    if(ok) creating=false
    return ok
  }
  function toggle(rule:AppPromptRule,enabled:boolean) {
    return enabled ? prioritize({...rule,enabled}) : update({...rule,enabled})
  }
  async function remove(rule:AppPromptRule) {
    const ok = await app.save({appPromptRules:rules.filter(item=>item.id!==rule.id)})
    if(ok) delete expanded[rule.id]
  }
</script>

<section class="group fields">
  <div class="row header">
    <div>
      <div class="actions">
        <h2>{l('appPrompt.title')}</h2>
        <Help label={l('appPrompt.title')} text={[l(mac?'appPrompt.descMac':'appPrompt.desc'),l('appPrompt.orderHint')].join('\n\n')}/>
      </div>
      <small>{l('appPrompt.shortDesc')}</small>
    </div>
    {#if !creating}<button onclick={()=>creating=true}><Plus size={14}/>{l('appPrompt.newRule')}</button>{/if}
  </div>
  {#if creating}<RuleEditor {presets} save={create} cancel={()=>creating=false}/>{/if}
  <div class="rules">
    {#each rules as rule,index (rule.id)}
      <div class="rule" data-order={index}>
        <div class="actions bar">
          {#if rules.length>1}<Grip {index} count={rules.length} label={l('appPrompt.drag',{name:ruleName(rule)})} {move}/>{/if}
          <button class="quiet disclosure" aria-expanded={!!expanded[rule.id]} onclick={()=>expanded[rule.id]=!expanded[rule.id]}>
            {#if expanded[rule.id]}<ChevronUp size={14}/>{:else}<ChevronDown size={14}/>{/if}
            <strong class="truncate">{ruleName(rule)}</strong>
            <span class="kind">{l(rule.builtin?'appPrompt.builtin':'appPrompt.custom')}</span>
            <small class="truncate" title={matcher(rule)}>{matcher(rule)}</small>
          </button>
          <Toggle label={ruleName(rule)} checked={rule.enabled} onchange={enabled=>toggle(rule,enabled)}/>
        </div>
        {#if expanded[rule.id]}
          <RuleEditor {rule} {presets} save={update} remove={()=>remove(rule)} cancel={()=>expanded[rule.id]=false}/>
        {/if}
      </div>
    {/each}
  </div>
</section>

<style>
  .header {align-items:flex-start}
  .rules {display:grid; grid-template-columns:minmax(0,1fr); gap:8px}
  .rule {border:1px solid var(--border); border-radius:8px; min-width:0}
  .bar {background:color-mix(in srgb,var(--subtle) 30%,var(--card)); padding:5px 14px 5px 10px; border-radius:8px}
  button.disclosure {flex:1; min-width:0; justify-content:flex-start; gap:8px; text-align:left; font-size:14px; padding:5px 0}
  .kind {color:var(--muted); border:1px solid var(--border); padding:1px 5px; font-size:12px; border-radius:4px; flex:none}
  .bar small {margin:0; flex:1; color:var(--muted)}
</style>
