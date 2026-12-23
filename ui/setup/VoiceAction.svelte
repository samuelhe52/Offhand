<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {Eye,EyeOff,Info,X} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import {openLink} from '../engines/services'
  import type {AiProfile} from '../routes'
  import Shortcut from '../Shortcut.svelte'
  import Switch from '../Switch.svelte'
  let {action}:{action:'ask'|'translate'}=$props()
  const ask=$derived(action==='ask')
  const name=$derived(ask?'shortcutAsk':'shortcutTranslate')
  const p=$derived(app.prefs!)
  const l=$derived(app.l)
  const t=$derived(app.t)
  const languages='en zh-Hans zh-Hant yue ja ko fr de es pt-BR pt-PT it ru ar hi bn ur id ms th vi fil tr fa he pl nl sv nb da fi el cs sk hu ro bg uk hr sr sl lt lv et sw ta te mr gu pa kn ml my km lo mn ne'.split(' ')
  const languageNames=$derived(new Intl.DisplayNames([t('en','zh-CN')],{type:'language'}))
  const options=$derived(languages.map(code=>{
    const local=languageNames.of(code)??code
    const native=new Intl.DisplayNames([code],{type:'language'}).of(code)
    return {code,label:native&&native!==local?`${local} · ${native}`:local}
  }))
  let expanded=$state(false)
  const language=$derived(String(p['translate.targetLanguage']||'en'))
  const profiles=$derived((p['cloudAi.profiles']??[]) as AiProfile[])
  const profileKey=$derived(`${action}.aiProfileId`)
  const profileId=$derived(String(p[profileKey]??''))
  const selected=$derived(profiles.find(profile=>profile.id===profileId))
  const defaultLabel=$derived(l(ask?'voiceActions.model.askAuto':'voiceActions.model.followCurrent'))
  const promptKey=$derived(`${action}.prompt`)
  const builtin=$derived(app.library[action][p['ai.builtinPromptLanguage']==='en'?'en':'zh-CN'])
  const prompt=$derived(String(p[promptKey]??''))
  const mode=$derived(String(p['ask.searchMode']||'auto'))
  const saved=$derived(p['ask.hasSearchApiKey']===true)
  let draft=$state('')
  let reveal=$state(false)
  let testing=$state(false)
  let result=$state('')
  let error=$state('')
  let help=$state(false)
  function label(profile:AiProfile){
    return `${app.catalog.ai.find(service=>service.id===profile.provider)?.name??profile.provider} · ${profile.model}`
  }
  type SearchProfile={model:string;builtin:boolean;reuseKey:boolean}
  let effective=$state<SearchProfile|null>(null)
  $effect(()=>{
    if(!ask||!expanded)return
    void profiles
    void p['cloudAi.activeProfileId']
    let current=true
    effective=null
    invoke<SearchProfile|null>('test_search',{profileId,key:'',preview:true})
      .then(profile=>{if(current)effective=profile})
      .catch(e=>{if(current)app.error(e)})
    return ()=>{current=false}
  })
  const hasKey=$derived(!!draft.trim()||saved||effective?.reuseKey)
  const preview=$derived(mode==='off'?'Off':mode==='auto'?(effective?.builtin?'Builtin':hasKey?'AutoExternal':'None'):hasKey?'External':'NeedKey')
  let revision=0
  function reset(){revision++;result='';error=''}
  async function saveKey(value:string){
    const writing=draft
    reset()
    if(await app.save({'ask.searchApiKey':value}) && writing===draft){draft='';reveal=false}
  }
  async function test(){
    reset()
    const run=revision
    testing=true
    try{
      const ms=await invoke<number>('test_search',{key:draft.trim(),profileId,preview:false})
      if(run===revision)result=t(`Search works · ${ms} ms`,`搜索正常 · ${ms} 毫秒`)
    }catch(e){if(run===revision)error=String(e)}finally{testing=false}
  }
  async function change(input:HTMLSelectElement,key:string,previous:string){
    reset()
    if(!await app.save({[key]:input.value}))input.value=previous
  }
  async function savePrompt(input:HTMLTextAreaElement){
    const value=!input.value.trim()||input.value.trim()===builtin.trim()?'':input.value
    if(value===prompt||await app.save({[promptKey]:value}))input.value=value||builtin
  }
</script>
<div>
  <Shortcut {name} label={l(`voiceActions.${action}.title`)} hint={l(`voiceActions.${action}.desc`)}/>
  {#if p[name]}
    {#if !profiles.length}<small class="warning">{l('voiceActions.noAi')}</small>{/if}
    <details class="editor" bind:open={expanded}>
      <summary>{l('voiceActions.details')} <span class="summary">{ask?'':`${languageNames.of(language)} · `}{selected?label(selected):defaultLabel}</span></summary>
      {#if expanded}
      <div class="fields">
        {#if !ask}
          <label class="row"><span>{l('voiceActions.translate.target')}<small>{l('voiceActions.translate.targetDesc')}</small></span>
            <select value={language} onchange={e=>change(e.currentTarget,'translate.targetLanguage',language)}>
              {#each options as option}<option value={option.code}>{option.label}</option>{/each}
            </select>
          </label>
        {/if}
        <label class="row"><span>{l('voiceActions.model.label')}<small>{l(ask?'voiceActions.model.askDesc':'voiceActions.model.desc')}</small></span>
          <select value={selected?.id??''} onchange={e=>change(e.currentTarget,profileKey,selected?.id??'')}>
            <option value="">{defaultLabel}</option>
            {#each profiles as profile}<option value={profile.id}>{label(profile)}</option>{/each}
          </select>
        </label>
        {#if profileId&&!selected}<small class="warning">{l('voiceActions.model.missing')}</small>{/if}
        {#if ask}
          <div>
            <div class="row">
              <div class="actions"><label for="search-mode">{l('voiceActions.search.label')}</label><button class="icon" aria-expanded={help} aria-label={l('voiceActions.search.label')} title={l('voiceActions.search.help')} onclick={()=>help=!help}><Info size={14}/></button></div>
              <select id="search-mode" value={mode} onchange={e=>change(e.currentTarget,'ask.searchMode',mode)}>
                {#each ['auto','external','off'] as option}<option value={option}>{l(`voiceActions.search.${option}`)}</option>{/each}
              </select>
            </div>
            {#if help}<small class="helpText">{l('voiceActions.search.help')}</small>{/if}
            {#if effective}<small class={{warning:preview==='None'||preview==='NeedKey'}}>{l(`voiceActions.search.preview${preview}`,{model:effective.model})}</small>{/if}
          </div>
          {#if mode!=='off'}
            <div>
              <label for="search-key">{l('voiceActions.search.keyLabel')}</label>
              <div class="actions key">
                <input id="search-key" autocomplete="off" type={reveal?'text':'password'} placeholder={saved?t('Key saved. Type to replace','密钥已保存，输入新密钥即可替换'):l('voiceActions.search.keyPlaceholder')} bind:value={draft} oninput={reset} onchange={()=>{if(draft.trim())void saveKey(draft.trim())}}/>
                {#if saved&&!draft}
                  <button class="icon" aria-label={t('Clear saved key','清除已保存的密钥')} title={t('Clear saved key','清除已保存的密钥')} onclick={()=>saveKey('')}><X size={15}/></button>
                {:else}
                  <button class="icon" aria-label={reveal?t('Hide key','隐藏密钥'):t('Show key','显示密钥')} onclick={()=>reveal=!reveal}>{#if reveal}<EyeOff size={15}/>{:else}<Eye size={15}/>{/if}</button>
                {/if}
                <button disabled={testing} onclick={test}>{l(testing?'voiceActions.search.testing':'voiceActions.search.test')}</button>
              </div>
              <small>{l('voiceActions.search.keyHint')} <button class="link" onclick={()=>openLink('https://platform.deepseek.com/api_keys')}>{l('voiceActions.search.keyLink')}</button></small>
              {#if result}<small role="status" class="good">{result}</small>{:else if error}<small role="alert" class="danger">{error}</small>{/if}
            </div>
          {/if}
          <Switch name="ask.useSelection" checked={p['ask.useSelection']===true} label={l('voiceActions.ask.useSelection')} hint={l('voiceActions.ask.useSelectionDesc')}/>
        {/if}
        <details class="prompt">
          <summary>{l('voiceActions.prompt.label')} {#if prompt}<span class="badge">{l('voiceActions.prompt.customized')}</span>{/if}</summary>
          <div class="row">
            <small>{l(`voiceActions.${action}.promptHint`,{placeholder:'{{language}}'})}</small>
            {#if prompt}<button class="link" onclick={()=>app.save({[promptKey]:''})}>{l('promptPreset.restoreDefault')}</button>{/if}
          </div>
          <textarea aria-label={l('voiceActions.prompt.label')} rows="8" value={prompt||builtin} onchange={e=>savePrompt(e.currentTarget)}></textarea>
        </details>
      </div>
      {/if}
    </details>
  {/if}
</div>
<style>
  .editor{border-radius:8px;background:var(--side);margin-top:12px;padding:10px 14px}summary{cursor:pointer;font-size:13px;font-weight:500}.summary{font-size:12px;color:var(--muted);margin-left:10px;font-weight:400;overflow-wrap:anywhere}.fields{margin-top:16px;font-size:13px}.key{margin:6px 0}select{max-width:48%;font-size:12px}input{flex:1;min-width:0;font-size:12px}.link{font-size:12px;padding:0;min-height:0;text-decoration:underline}.helpText{white-space:pre-line;margin:8px 0}.prompt{border-top:1px solid var(--border);padding-top:14px}.prompt .row{margin:8px 0}textarea{width:100%;resize:vertical;line-height:1.5;font-size:12px}.warning{margin-top:10px}
</style>
