<script lang="ts">
  import { Download, FolderPlus, Plus, Search, Upload, X } from '@lucide/svelte'
  import { invoke } from '@tauri-apps/api/core'
  import { open, save } from '@tauri-apps/plugin-dialog'
  import { app, type WordGroup } from './desktop.svelte'
  import Delivery from './customize/Delivery.svelte'
  import WordCard from './customize/WordCard.svelte'
  import TextProcessing from './customize/TextProcessing.svelte'
  import { identified, moved } from './customize/lists'
  import { activeWords, builtInWords, limit, parse, unique, type Category, type WordMap } from './customize/words'

  const p = $derived(app.prefs!)
  const l = $derived(app.l)
  const t = $derived(app.t)
  const raw = $derived(identified((p.customHotwordThemes as WordGroup[] | undefined) ?? [],'theme'))
  const customActive = $derived((p.customThemeActive as Record<string,boolean> | undefined) ?? {})
  const builtinActive = $derived((p.builtinSetActive as Record<string,boolean> | undefined) ?? {})
  const builtinWords = $derived((p.builtinSetWords as WordMap | undefined) ?? {})
  const extras = $derived((p.builtinSetExtraWords as WordMap | undefined) ?? {})
  const custom:Category[] = $derived(raw.map(group=>{
    const words = unique(group.words ?? [])
    return {...group, words, active:!!words.length && customActive[group.id]===true}
  }))
  const builtin:Category[] = $derived(app.library.groups.map(group=>{
    const words = builtInWords(group.words,builtinWords[group.id],extras[group.id])
    return {id:group.id,name:group.id==='ai'?l('dict.aiSet'):group.name,words,defaults:group.words,active:!!words.length && builtinActive[group.id]===true}
  }))
  const active = $derived(activeWords(builtin,custom))
  const categories = $derived([...custom,...builtin])
  let processing = $state(false)
  let search = $state('')
  let name = $state('')
  let dismissed = $state(false)
  let dialog:HTMLDialogElement
  let importing = $state(false)
  let transferring = $state(false)
  let destination = $state('')
  let imported = $state<string[]>([])
  let importedName = $state('')
  const fileFilters = [{name:'UTF-8',extensions:['txt']}]
  const query = $derived(search.trim().toLowerCase())
  const sort = $derived(!query && custom.length>1)
  const visible = $derived(query ? categories.filter(group=>group.name.toLowerCase().includes(query) || group.words.some(word=>word.toLowerCase().includes(query))) : categories)
  const duplicate = (value:string)=>custom.some(group=>group.name.toLowerCase()===value.trim().toLowerCase())
  const key = (group:Category)=>(group.defaults?'builtin:':'custom:')+group.id
  const target = $derived(categories.find(group=>key(group)===destination))
  const transferLabel = $derived(importing?t('Import hotwords','导入热词'):t('Export hotwords','导出热词'))

  function create(value:string, words:string[]) {
    const group = {id:`theme_${crypto.randomUUID()}`,name:value.trim(),words}
    return app.save({customHotwordThemes:[group,...raw],customThemeActive:{...customActive,[group.id]:false}})
  }
  async function add() {
    if(name.trim() && !duplicate(name) && await create(name,[])) {name='';search=''}
  }
  function move(from:number,to:number) {return app.save({customHotwordThemes:moved(raw,from,to)})}
  function remove(id:string) {
    const customThemeActive = {...customActive}
    delete customThemeActive[id]
    return app.save({customHotwordThemes:raw.filter(group=>group.id!==id),customThemeActive})
  }
  function update(group:Category,words:string[],enabled:boolean) {
    const id = group.id
    const active = !!words.length && enabled
    if(group.defaults) {
      const builtinSetActive = {...builtinActive,[id]:active}
      if(group.words===words) return app.save({builtinSetActive})
      const defaults = new Set(group.defaults)
      const builtinSetExtraWords = {...extras,[id]:words.filter(word=>!defaults.has(word))}
      return app.save({builtinSetWords:{...builtinWords,[id]:words},builtinSetExtraWords,builtinSetActive})
    }
    const customThemeActive = {...customActive,[id]:active}
    if(group.words===words) return app.save({customThemeActive})
    return app.save({customHotwordThemes:raw.map(item=>item.id===id?{...item,words}:item),customThemeActive})
  }
  async function transfer(read:boolean) {
    importing = read
    destination = ''
    if(read) {
      try {
        const path = await open({multiple:false,directory:false,filters:fileFilters})
        if(!path) return
        imported = parse(await invoke<string>('read_words',{path}))
        if(!imported.length) {app.inform(t('No hotwords found in this file.','文件中没有热词。'));return}
        importedName = path.split(/[\\/]/).pop()!.replace(/\.txt$/i,'')
      } catch(error) {app.error(error);return}
    }
    dialog.showModal()
  }
  async function finish() {
    if(transferring) return
    transferring=true
    try {
      if(importing) {
        if(!target && (!importedName.trim() || duplicate(importedName))) return
        const ok = target ? await update(target,unique(target.words.concat(imported)),target.active) : await create(importedName,imported)
        if(!ok) return
        search=''
        imported=[]
      } else {
        const path = await save({defaultPath:'offhand-hotwords.txt',filters:fileFilters})
        if(!path) return
        const words = target ? target.words : Array.from(active)
        await invoke('write_words',{path,text:words.join('\n')+'\n'})
        app.inform(l('history.savedTo',{path}))
      }
      dialog.close()
    } catch(error) {app.error(error)} finally {transferring=false}
  }
</script>

<div class="page-title">
  <div class="inline">
    <h1>{l('nav.hotwords')}</h1>
    <div class="tabs" role="group" aria-label={l('nav.hotwords')}>
      <button class="quiet" aria-pressed={!processing} onclick={()=>processing=false}>{l('dict.tabHotwords')}</button>
      <button class="quiet" aria-pressed={processing} onclick={()=>processing=true}>{l('dict.tabTextProcess')}</button>
    </div>
  </div>
  {#if !processing}
    <div class="actions tools">
      <span class="muted">{active.size} / {limit}</span>
      <label class="search"><Search size={16}/><input type="search" aria-label={l('dict.searchPlaceholder')} placeholder={l('dict.searchPlaceholder')} bind:value={search}/></label>
      <button class="icon" title={t('Import hotwords','导入热词')} aria-label={t('Import hotwords','导入热词')} onclick={()=>transfer(true)}><Upload size={16}/></button>
      <button class="icon" title={l('history.export')} aria-label={l('history.export')} onclick={()=>transfer(false)}><Download size={16}/></button>
    </div>
  {/if}
</div>
{#if processing}
  <TextProcessing/>
{:else}
  <div class="fields">
    <Delivery count={active.size}/>
    {#if active.size>200 && !dismissed}
      <div class="actions warning">
        <span>{#each l('dict.countHint',{count:active.size}).split('**') as part,i}{#if i%2}<b>{part}</b>{:else}{part}{/if}{/each}</span>
        <button class="icon" aria-label={l('dict.dismissHint')} onclick={()=>dismissed=true}><X size={13}/></button>
      </div>
    {/if}
    <form onsubmit={e=>{e.preventDefault();void add()}}>
      <div class="actions">
        <FolderPlus size={16} class="muted"/>
        <input bind:value={name} placeholder={l('dict.newCategoryPlaceholder')} aria-label={l('dict.newCategoryPlaceholder')}/>
        <button type="submit" disabled={!name.trim() || duplicate(name)}><Plus size={14}/>{l('dict.add')}</button>
      </div>
      {#if duplicate(name)}<small class="warning">{t('A category with this name already exists.','已有同名分类。')}</small>{/if}
    </form>
    {#if sort}<small>{l('dict.orderHint')}</small>{/if}
    <div class="fields">
      {#each visible as group,index (key(group))}
        <WordCard {group} {index} {sort} {move} {query} count={custom.length} {active} {update} {remove}/>
      {:else}
        <p class="empty">{l(query?'dict.noMatch':'dict.empty')}</p>
      {/each}
    </div>
    {#if !query && categories.length && !active.size}<small class="empty">{l('dict.emptyWithCategories')}</small>{/if}
  </div>
{/if}

<dialog bind:this={dialog} aria-labelledby="word-transfer" oncancel={e=>{if(transferring)e.preventDefault()}}>
  <form class="fields" onsubmit={e=>{e.preventDefault();void finish()}}>
    <div class="row"><h2 id="word-transfer">{transferLabel}</h2><button type="button" class="icon" disabled={transferring} aria-label={l('common.close')} onclick={()=>dialog.close()}><X size={16}/></button></div>
    {#if importing}<small>{t(`Add ${imported.length} words. Duplicates are skipped. New categories start turned off.`,`添加 ${imported.length} 个热词，自动跳过重复词。新分类默认关闭。`)}</small>{/if}
    <label>{t('Category','分类')}
      <select bind:value={destination}>
        <option value="">{importing?t('New category','新建分类'):t('Active hotwords','生效的热词')}</option>
        {#each categories as group (key(group))}<option value={key(group)}>{group.name} ({group.words.length})</option>{/each}
      </select>
    </label>
    {#if importing && !target}
      <input aria-label={l('dict.newCategoryPlaceholder')} placeholder={l('dict.newCategoryPlaceholder')} bind:value={importedName}/>
      {#if duplicate(importedName)}<small class="warning">{t('A category with this name already exists.','已有同名分类。')}</small>{/if}
    {/if}
    <div class="actions end">
      <button type="button" disabled={transferring} onclick={()=>dialog.close()}>{l('common.cancel')}</button>
      <button class="primary" type="submit" disabled={transferring || (importing ? !target && (!importedName.trim() || duplicate(importedName)) : !(target ? target.words.length : active.size))}>{transferLabel}</button>
    </div>
  </form>
</dialog>

<style>
  .page-title {flex-wrap:wrap; margin-bottom:16px}
  .inline {gap:16px}
  .tabs {display:flex; gap:4px; padding:2px; border:1px solid var(--border); border-radius:8px}
  .tabs button {font-size:12px; padding:4px 12px; color:var(--muted); min-height:26px; border-radius:6px}
  .tabs button[aria-pressed=true] {color:var(--text); background:var(--active); font-weight:500}
  .tools {gap:6px}
  .tools span {margin-right:4px; font-variant-numeric:tabular-nums}
  .search {position:relative; display:flex; align-items:center; font-weight:400}
  .search :global(svg) {position:absolute; color:var(--muted); left:10px; pointer-events:none}
  .search input[type=search] {padding-left:32px; width:208px}
  .actions.warning {font-size:12px}
  form .actions input {flex:1}
  .empty {margin-top:0; padding:16px}
  dialog {width:460px}
  dialog label {display:grid; gap:6px}
</style>
