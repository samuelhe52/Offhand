<script lang="ts">
  import { tick } from 'svelte'
  import { List, Pencil, Plus, X } from '@lucide/svelte'
  import { app } from '../desktop.svelte'
  import { identified, moved } from './lists'
  import Toggle from './Toggle.svelte'
  import Grip from './Grip.svelte'
  import Help from './Help.svelte'

  type Replacement = {id:string;from:string;to:string;enabled:boolean}
  const toggles = [
    ['autoSegment','autoSegment'],['normalizeNumbers','normalizeNumbers'],
    ['stripTrailingPunctuation','stripTrailing'],['punctuationToSpace','punctuationToSpace']
  ] as const
  const defaults = {autoSegment:true,normalizeNumbers:true,stripTrailingPunctuation:false,punctuationToSpace:false}
  const l = $derived(app.l)
  const p = $derived(app.prefs!)
  const options = $derived({...defaults,...p.textPostProcess as Partial<typeof defaults>})
  const rules = $derived(identified((p.textReplacements as Replacement[] | undefined) ?? [],'replace').map(item=>({
    ...item,enabled:item.enabled!==false,to:item.to??''
  })))
  const enabled = $derived(rules.filter(rule=>rule.enabled).length)
  let from = $state('')
  let to = $state('')
  let editing = $state('')
  let fromField=$state<HTMLInputElement>()!
  let bulk = $state(false)
  let text = $state('')
  let result = $state('')
  const duplicate = $derived(!!from.trim() && rules.some(rule=>rule.id!==editing && rule.from===from.trim()))
  const invalid = $derived(!from.trim() || duplicate)
  function save(textReplacements:Replacement[]) {return app.save({textReplacements})}
  function move(a:number,b:number) {return save(moved(rules,a,b))}
  function toggle(rule:Replacement,enabled:boolean) {
    return save(rules.map(item=>item.id===rule.id?{...item,enabled}:item))
  }
  function clear() {editing='';from='';to=''}
  async function edit(rule:Replacement) {
    bulk=false
    editing=rule.id
    from=rule.from
    to=rule.to
    await tick()
    fromField.focus()
  }
  async function remove(id:string) {
    if(await save(rules.filter(rule=>rule.id!==id)) && editing===id) clear()
  }
  async function submit() {
    if(invalid) return
    const values = {from:from.trim(),to:to.trim()}
    const next = editing ? rules.map(rule=>rule.id===editing?{...rule,...values}:rule)
      : [...rules,{id:crypto.randomUUID(),...values,enabled:true}]
    if(await save(next)) {clear();fromField.focus()}
  }
  async function importRules() {
    // Only split at the first separator; the replacement may itself contain commas.
    const changes = new Map<string,string>()
    for(const line of text.split(/\r?\n/)) {
      const separator = /\t|=>|->|，|,/.exec(line)
      const find = (separator ? line.slice(0,separator.index) : line).trim()
      if(find) changes.set(find,separator ? line.slice(separator.index+separator[0].length).trim() : '')
    }
    if(!changes.size) {result=l('textReplace.importNothing');return}
    let updated=0
    const next = rules.map(rule=>{
      const replacement = changes.get(rule.from)
      if(replacement===undefined) return rule
      changes.delete(rule.from)
      if(replacement===rule.to) return rule
      updated++
      return {...rule,to:replacement}
    })
    for(const [from,to] of changes) next.push({id:crypto.randomUUID(),from,to,enabled:true})
    if((updated || changes.size) && !await save(next)) return
    result=l(updated?'textReplace.importedWithUpdates':'textReplace.imported',{added:changes.size,updated})
    text=''
  }
</script>

<div class="stack">
  <section class="group">
    <h2>{l('textFormat.title')}</h2>
    <small>{l(p.aiEnabled?'textFormat.descAiOn':'textFormat.desc')}</small>
    <div class="options">
      {#each toggles as [key,copy]}
        <div class="row option">
          <div>
            <div class="actions">
              <strong class={{muted:p.aiEnabled}}>{l(`textFormat.${copy}.title`)}</strong>
              <Help label={l(`textFormat.${copy}.title`)} text={l(`textFormat.${copy}.help`)+(p.aiEnabled?'':l('textFormat.aiNote'))}/>
            </div>
            <small class={{inert:p.aiEnabled}}>{l(p.aiEnabled?'textFormat.inertByAi':`textFormat.${copy}.hint`)}</small>
          </div>
          <Toggle label={l(`textFormat.${copy}.title`)} checked={options[key]} disabled={p.aiEnabled} onchange={value=>app.save({textPostProcess:{...options,[key]:value}})}/>
        </div>
      {/each}
    </div>
  </section>
  <section class="group fields">
    <div>
      <div class="actions"><h2>{l('textReplace.title')}</h2><Help label={l('textReplace.title')} text={l('textReplace.orderHint')}/></div>
      <small>{l('textReplace.desc')}{#if rules.length}{l('textReplace.counts',{total:rules.length,enabled})}{/if}</small>
    </div>
    {#if bulk}
      <div class="bulk">
        <small>{l('textReplace.batchHelp',{arrow:'=>'})}<br/>{l('textReplace.batchExample')}<br/>Cloud Code =&gt; Claude Code<br/>{l('textReplace.batchDeleteHint')}</small>
        <textarea rows="6" bind:value={text} aria-label={l('textReplace.batch')} placeholder={l('textReplace.batchPlaceholder')}></textarea>
        <div class="row">
          <small role="status">{result}</small>
          <div class="actions">
            <button onclick={()=>{bulk=false;text='';result=''}}>{l('textReplace.done')}</button>
            <button disabled={!text.trim()} onclick={importRules}><Plus size={14}/>{l('textReplace.import')}</button>
          </div>
        </div>
      </div>
    {:else}
      <form onsubmit={e=>{e.preventDefault();void submit()}}>
        <div class="actions">
          <input aria-label={l('textReplace.from')} placeholder={l('textReplace.from')} bind:value={from} bind:this={fromField}/>
          <input aria-label={l('textReplace.to')} placeholder={l('textReplace.to')} bind:value={to}/>
          {#if editing}
            <button class="primary" type="submit" disabled={invalid}>{l('common.save')}</button>
            <button type="button" onclick={clear}>{l('common.cancel')}</button>
          {:else}
            <button type="submit" disabled={invalid}><Plus size={14}/>{l('textReplace.add')}</button>
            <button type="button" onclick={()=>bulk=true}><List size={14}/>{l('textReplace.batch')}</button>
          {/if}
        </div>
        {#if duplicate}<small class="warning">{app.t('This text already has a replacement. Edit the existing rule instead.','已有相同原文，请编辑已有规则。')}</small>{/if}
      </form>
    {/if}
    {#if rules.length}
      <div class="table">
        <div class="columns header"><span></span><span>{l('textReplace.from')}</span><span>{l('textReplace.toShort')}</span></div>
        {#each rules as rule,index (rule.id)}
          <div class={{columns:true,disabled:!rule.enabled,editing:editing===rule.id}} data-order={index}>
            <Grip {index} count={rules.length} label={l('textReplace.dragHandle',{name:rule.from})} {move}/>
            <span class="truncate source" title={rule.from}>{rule.from}</span>
            <span class="truncate muted" title={rule.to}>{#if rule.to}{rule.to}{:else}<i>{l('textReplace.deleteMark')}</i>{/if}</span>
            <button class="icon" title={l('common.edit')} aria-label={`${l('common.edit')} ${rule.from}`} onclick={()=>edit(rule)}><Pencil size={14}/></button>
            <Toggle label={rule.from} checked={rule.enabled} onchange={value=>toggle(rule,value)}/>
            <button class="icon" title={l('common.delete')} aria-label={l('textReplace.deleteRule',{name:rule.from})} onclick={()=>remove(rule.id)}><X size={14}/></button>
          </div>
        {/each}
      </div>
    {:else}<small class="empty">{l('textReplace.empty')}</small>{/if}
  </section>
</div>

<style>
  h2+small,.group>small {margin-top:4px}
  .options {margin-top:8px}
  .option {padding:12px 0}
  .option+.option,.columns+.columns {border-top:1px solid var(--border)}
  .inert {font-style:italic}
  form input {flex:1; width:0}
  .bulk,.table {border:1px solid var(--border); border-radius:8px}
  .bulk {padding:12px}
  .bulk textarea {width:100%; margin:8px 0}
  .columns {display:grid; gap:8px; grid-template-columns:22px repeat(2,minmax(0,1fr)) 32px 37px 32px; padding:6px 12px; align-items:center}
  .header {font-size:12px; color:var(--muted); background:var(--subtle); border-radius:8px 8px 0 0}
  .columns span:nth-child(3) {padding-left:12px; border-left:1px solid var(--border)}
  .columns:not(.header):hover,.editing {background:var(--hover)}
  .disabled .source {text-decoration:line-through; color:var(--muted)}
  .empty {padding:14px}
</style>
