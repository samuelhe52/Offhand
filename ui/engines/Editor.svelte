<script lang="ts">
  import {onMount, untrack} from 'svelte'
  import {ExternalLink, Eye, EyeOff, Plus, X} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import type {Profile, AiService} from '../routes'
  import {blurb, consoleUrl, missing, openLink, origin, platformName, providerHint, providerName, recognitionModel, type Service, type Kind} from './services'

  let {kind, initial, profiles, active, close, submit}: {
    kind:Kind; initial?:Service; profiles:Service[]; active:string; close:()=>void;
    submit:(targets:Service[], run:boolean)=>Promise<boolean>
  } = $props()
  const l=$derived(app.l), t=$derived(app.t)
  const asr=$derived(kind==='asr')
  const preferred=$derived(t('openrouter','deepseek'))
  const byProvider=$derived.by(()=>{
    const groups=new Map<string,typeof app.catalog.asr>()
    if(asr) for(const model of app.catalog.asr) {
      const group=groups.get(model.provider)
      if(group)group.push(model)
      else groups.set(model.provider,[model])
    }
    return groups
  })
  const providers=$derived(asr ? Array.from(byProvider.keys()) :
    [preferred,...app.catalog.ai.map(s=>s.id).filter(id=>id!==preferred)])
  const faithful='你是一个语音转文字助手。请将用户的语音内容准确转写为文字，保持原意，适当添加标点符号，不要添加任何额外的解释或评论。'
  const polish=`你是语音文本精炼助手。输入是 ASR 语音识别的原始转写，你的任务是清洗为可直接使用的干净文本。
核心原则：保留用户全部有效信息，只清除语音噪声和识别错误。
处理规则：
1. 移除口语填充词（嗯、啊、那个、就是说、然后呢）和无意义的重复、犹豫。
2. 识别自我修正——"不对"、"不是"、"应该是"、"改到"后以最终表达为准，删除前序错误。
3. 修正明显的语音识别错误：同音字、音近字、专有名词、英文大小写、数字和时间。
4. 添加标点符号，必要时分段。中英文混合保留合理空格。
5. 检测到"第一/第二/首先/然后"等结构化表达时，输出为有序列表。
约束：不添加原文没有的内容，不改变用户核心语义；不回答、解释、总结或续写文本中提到的问题。
只输出精炼后的文本。`
  function defaults(provider:string, id:string):Profile {
    const service=asr ? undefined : app.catalog.ai.find(s=>s.id===provider)
    let previous:Service|undefined
    for (const saved of profiles) {
      if (saved.provider===provider && saved.id!==id && (!asr || (!saved.apiUrl && provider!=='openai_compat'))) previous=saved
    }
    const credentials=previous && 'console' in previous ? previous : undefined
    return {id,provider,model:service?.models[0] ?? byProvider.get(provider)?.[0].id ?? '',
      name:'',apiUrl:previous?.apiUrl ?? service?.url ?? '',apiKey:previous?.apiKey ?? '',console:credentials?.console ?? 'new',
      otherKey:credentials?.otherKey ?? '',appId:credentials?.appId ?? '',workspaceId:credentials?.workspaceId ?? '',
      protocol:'auto',omniPrompt:faithful}
  }
  function start() {
    const provider=initial?.provider ?? (!asr && profiles.find(p=>p.id===active)?.provider || providers[0])
    if (initial && 'console' in initial) {
      const selected=recognitionModel(initial)
      return {...initial, provider:selected?.provider ?? provider, model:selected && selected.provider!=='openai_compat' ? selected.id : initial.model}
    }
    const fresh=defaults(provider, initial?.id ?? crypto.randomUUID())
    return initial ? {...fresh,...initial} : fresh
  }
  let draft=$state(untrack(start))
  let reuse=$state(untrack(()=>!initial && !!draft.apiKey))
  let models=$state<string[]>(untrack(()=>draft.model ? [draft.model] : []))
  let input=$state(''), error=$state(''), saving=$state(false), reveal=$state(false), workspaceVisible=$state(false)
  let dialog:HTMLDialogElement
  onMount(()=>dialog.showModal())
  function menuLabel(id:string) {
    const options=byProvider.get(id)
    const label=providerName(kind,id)
    return options?.length===1 && id!=='openai_compat' ? `${label} · ${options[0].id}` : label
  }
  const choices=$derived(byProvider.get(draft.provider) ?? [])
  const vendors=$derived.by(()=>{
    const groups=new Map<string,string[]>()
    if(draft.provider==='openrouter') for(const model of choices) {
      const vendor=model.id.split('/')[0]
      const group=groups.get(vendor)
      if(group)group.push(model.id)
      else groups.set(vendor,[model.id])
    }
    return groups
  })
  const option=$derived(choices.find(m=>m.id===draft.model) ?? choices[0])
  const ai=$derived<AiService|undefined>(app.catalog.ai.find(s=>s.id===draft.provider))
  const compat=$derived(asr && draft.provider==='openai_compat')
  const optional=$derived(asr ? !compat : draft.provider==='openrouter')
  const doubao=$derived(asr && draft.provider==='doubao')
  const legacy=$derived(doubao && draft.console==='legacy')
  const keyLabel=$derived(legacy ? 'Access Token' : 'API Key')
  const url=$derived(consoleUrl(kind,draft.provider))
  const display=$derived(providerName(kind,draft.provider))
  const platform=$derived(asr ? platformName(draft.provider) : display)
  const targets=$derived(input.trim() && !models.includes(input.trim()) ? [...models,input.trim()] : models)
  const canTest=$derived(!asr && targets.length>0 && !missing({id:draft.id, provider:draft.provider, apiKey:draft.apiKey, apiUrl:draft.apiUrl.trim() || (optional ? ai?.url ?? '' : ''), model:targets[0]}))
  function add() {
    models=targets
    input=''
  }
  function changeProvider(provider:string) {
    draft=defaults(provider,draft.id)
    models=[draft.model]; input=''; error=''; reuse=!!draft.apiKey; reveal=false; workspaceVisible=false
  }
  function changeAddress(value:string) {
    const base=!asr && optional ? ai?.url ?? '' : ''
    if(origin(draft.apiUrl.trim() || base)!==origin(value.trim() || base)) {
      draft.apiKey=''; draft.otherKey=''; reuse=false; reveal=false
    }
    draft.apiUrl=value; error=''
  }
  function changeModel(model:string) {
    if(!choices.find(m=>m.id===model)?.customUrl) changeAddress('')
    draft.model=model
  }
  function switchConsole(value:string) {
    if(value===draft.console) return
    const key=draft.apiKey
    draft.apiKey=draft.otherKey; draft.otherKey=key; draft.console=value; reveal=false; reuse=false
  }
  function keyHint() {
    const key=draft.apiKey.trim()
    if(!key) return ''
    if(/\s/.test(key)) return l(asr?'asr.hint.key':'aiProvider.keyHasSpace')
    if(!key.startsWith('sk-') && ['deepseek','qwen'].includes(draft.provider)) {
      if(!asr) return l('aiProvider.keyPrefix',{provider:display})
      return l(draft.provider==='qwen'?'asr.hint.bailianKey':'asr.hint.deepseekKey')
    }
    return asr && draft.provider==='xai' && !key.startsWith('xai-') ? l('asr.hint.xaiKey') : ''
  }
  async function save(run:boolean) {
    const apiUrl=draft.apiUrl.trim() || (!asr && optional ? ai?.url ?? '' : '')
    if(!apiUrl && !asr) {error=l(ai?.keyless?'ai.err.ollamaUrlEmpty':'ai.err.apiUrlEmpty');return}
    if(apiUrl && (!origin(apiUrl) || apiUrl.includes('#'))) {error=l(/^https?:\/\//i.test(apiUrl)?'aiProvider.urlInvalid':'aiProvider.urlNeedsScheme');return}
    const apiKey=draft.apiKey.trim()
    const next:Service[]=asr ? [{...draft,name:draft.name.trim(),model:draft.model.trim() || option.id,apiKey,apiUrl:option.customUrl?apiUrl:'',appId:draft.appId.trim(),workspaceId:draft.workspaceId.trim()}] :
      (targets.length?targets:['']).map((model,index)=>({id:index?crypto.randomUUID():draft.id,model,provider:draft.provider,apiUrl,apiKey:ai?.keyless?'':apiKey}))
    saving=true
    if(await submit(next,run)) close()
    else {error=app.problem;saving=false}
  }
</script>
<dialog bind:this={dialog} aria-labelledby="editor-title" oncancel={e=>{if(saving)e.preventDefault()}} onclose={close}>
  <div class="row"><h2 id="editor-title">{l(`${kind}.${initial?'editorEdit':'editorNew'}`)}</h2><button class="icon" aria-label={l('common.close')} disabled={saving} onclick={close}><X size={17}/></button></div>
  <fieldset class="fields" disabled={saving}>
    <label>{l(`${kind}.provider`)}
      <select value={draft.provider} onchange={e=>changeProvider(e.currentTarget.value)}>
        {#each providers as id}<option value={id}>{menuLabel(id)}</option>{/each}
      </select>
      {#if asr}<small>{providerHint(draft.provider)}</small>{/if}
    </label>
    {#if asr}
      <label>{l('asr.cardName')}<input bind:value={draft.name} placeholder={display}/><small>{l('asr.cardNameHint')}</small></label>
    {/if}
    {#if !asr || option.customUrl}
      <label>{l(optional?`${kind}.apiUrlOptional`:!asr && ai?.keyless?'ai.ollamaUrl':`${kind}.apiUrl`)}
        <input type="url" autocomplete="off" spellcheck="false" value={draft.apiUrl} placeholder={asr ? (compat?'http://127.0.0.1:8000/v1':'https://') : ai?.url} oninput={e=>changeAddress(e.currentTarget.value)}/>
        {#if optional}<small>{l(`${kind}.apiUrlOptionalHint`)}</small>{:else if asr}<small>{l('asr.apiUrlHint')}</small>{/if}
      </label>
    {/if}
    {#if compat}
      <label>{l('asr.protocol')}<select bind:value={draft.protocol}>
        {#each ['auto','transcriptions','chat','chat_standard'] as protocol}<option value={protocol}>{l(`asr.protocol.${protocol}`)}</option>{/each}
      </select><small>{l('asr.protocolHint')}</small></label>
    {/if}
    {#if compat}
      <label>{l('asr.model')}<input bind:value={draft.model} placeholder={option.id}/><small>{l('asr.modelFreeTextHint')}</small></label>
    {:else if choices.length>1}
      <label>{l('asr.model')}
        <select value={draft.model} onchange={e=>changeModel(e.currentTarget.value)}>
          {#if vendors.size}
            {#each vendors as [vendor,items]}
              <optgroup label={vendor}>
                {#each items as id}<option value={id}>{id===choices[0].id ? l('asr.modelDefaultOption',{model:id}) : id}</option>{/each}
              </optgroup>
            {/each}
          {:else}
            {#each choices as m,i}<option value={m.id}>{i===0 ? l('asr.modelDefaultOption',{model:m.id}) : m.id}</option>{/each}
          {/if}
        </select>
        <small>{vendors.size?l('asr.modelHintRouted'):draft.provider==='groq'?l('asr.modelHint'):blurb(option)}</small>
      </label>
    {/if}
    {#if doubao}
      <div><div class="row"><span>{l('asr.consoleVersion')}</span><div class="actions" role="group" aria-label={l('asr.consoleVersionLabel')}>
        {#each ['new','legacy'] as choice}<button aria-pressed={draft.console===choice} onclick={()=>switchConsole(choice)}>{l(`asr.console.${choice}`)}</button>{/each}
      </div></div><small>{l(legacy?'asr.consoleLegacyHint':'asr.consoleNewHint')}</small></div>
      {#if legacy}<label>App ID<input bind:value={draft.appId} placeholder={l('asr.appIdPlaceholder')}/>{#if draft.appId.trim() && !/^\d+$/.test(draft.appId.trim())}<small class="warning">{l('asr.hint.appId')}</small>{/if}</label>{/if}
    {/if}
    {#if asr || !ai?.keyless}
      <div><label for="api-key">{keyLabel}</label>
        <div class="secret"><input id="api-key" type={reveal?'text':'password'} autocomplete="off" spellcheck="false" bind:value={draft.apiKey} oninput={()=>reuse=false} placeholder={asr?l('asr.keyPlaceholder',{keyLabel,platform}):l('ai.keyPlaceholder')}/>
          <button class="icon" aria-pressed={reveal} aria-label={t('Show key','显示密钥')} onclick={()=>reveal=!reveal}>{#if reveal}<EyeOff size={15}/>{:else}<Eye size={15}/>{/if}</button>
        </div>
        {#if reuse}<small>{l(`${kind}.keyReused`,{provider:display})}</small>{/if}
        {#if keyHint()}<small class="warning">{keyHint()}</small>{/if}
        {#if url}<div class="actions links"><button class="link" onclick={()=>openLink(url)}>{l(`${kind}.openConsole`,{provider:display,platform})}<ExternalLink size={12}/></button>
          {#if doubao && t('en','zh')==='zh'}<button class="link" onclick={()=>openLink('https://my.feishu.cn/wiki/V4vLw2UfDiWcATkK2dyckhvynzc')}>{l('asr.howToGetKey')}<ExternalLink size={12}/></button>{/if}
        </div>{/if}
      </div>
    {/if}
    {#if asr && option.workspace}
      <div><label for="workspace">{l('asr.workspaceId')}</label><div class="secret"><input id="workspace" type={workspaceVisible?'text':'password'} autocomplete="off" placeholder={l('asr.workspacePlaceholder')} bind:value={draft.workspaceId}/><button class="icon" aria-label={t('Show workspace ID','显示工作空间 ID')} aria-pressed={workspaceVisible} onclick={()=>workspaceVisible=!workspaceVisible}>{#if workspaceVisible}<EyeOff size={15}/>{:else}<Eye size={15}/>{/if}</button></div><small>{l('asr.workspaceHint')}</small></div>
    {/if}
    {#if asr && option.integrated}
      <div><div class="row"><label for="prompt">System Prompt</label><div class="actions" role="group" aria-label={l('asr.systemPromptPreset')}>
        <button aria-pressed={draft.omniPrompt===faithful} onclick={()=>draft.omniPrompt=faithful}>{l('asr.omniPreset.faithful')}</button>
        <button aria-pressed={draft.omniPrompt===polish} onclick={()=>draft.omniPrompt=polish}>{l('asr.omniPreset.polish')}</button>
      </div></div><textarea id="prompt" rows="5" bind:value={draft.omniPrompt}></textarea><small>{l('asr.omniNote')}</small></div>
    {/if}
    {#if !asr}
      <div><label for="model-input">{l('ai.model')}</label>
        <div class="actions tags">{#each models as model}<button aria-label={l('ai.removeModel',{model})} onclick={()=>models=models.filter(m=>m!==model)}>{model}<X size={13}/></button>{/each}</div>
        <div class="actions"><input id="model-input" list="recommendations" placeholder={l('ai.modelPlaceholder')} bind:value={input} onkeydown={e=>{if(e.key==='Enter'&&!e.isComposing)add()}}/>
          <datalist id="recommendations">{#each ai?.models ?? [] as model}<option value={model}></option>{/each}</datalist>
          <button disabled={!input.trim()} onclick={add}><Plus size={14}/>{l('ai.addAnother')}</button>
        </div><small>{l('ai.multiModelHint')}</small>
      </div>
    {/if}
    {#if error}<small role="alert" class="danger">{error}</small>{/if}
    <div class="actions end">
      <button class={{primary:asr}} onclick={()=>save(false)}>{l(saving?'common.saving':'common.save')}</button>
      {#if !asr}<button class="primary" disabled={!canTest} onclick={()=>save(true)}>{targets.length>1?l('ai.saveAndTestCount',{count:targets.length}):l('ai.saveAndTest')}</button>{/if}
    </div>
  </fieldset>
</dialog>
<style>
  dialog{width:520px;max-width:94vw;max-height:90vh;overflow:auto}fieldset{border:none;padding:0;margin:16px 0 0;min-width:0;grid-template-columns:minmax(0,1fr)}label{display:grid;gap:5px;color:var(--muted);min-width:0}input,select,textarea{width:100%;min-width:0}textarea,.secret,.tags{margin-top:5px}.secret{position:relative}.secret input{padding-right:38px}.secret button{position:absolute;right:2px;top:50%;transform:translateY(-50%)}small{line-height:1.45;overflow-wrap:anywhere}div>small{margin-top:5px}button[aria-pressed=true],.tags button{background:var(--active)}.links,.tags{flex-wrap:wrap}.links button{padding:0;font-size:12px;text-decoration:underline}.tags button{font-size:12px;min-height:26px;padding:3px 8px;white-space:normal;overflow-wrap:anywhere;margin-bottom:6px}.actions button{flex-shrink:0;max-width:100%}
</style>
