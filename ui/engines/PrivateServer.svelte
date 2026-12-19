<script lang="ts">
  import {untrack} from 'svelte'
  import {Info} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import {origin, test} from './services'
  let {address, dirty=$bindable(), connection=$bindable()}:{address:string;dirty:boolean;connection:string}=$props()
  const l=$derived(app.l), t=$derived(app.t)
  let draft=$state(untrack(()=>address)), saving=$state(false), message=$state(''), warning=$state(false)
  const language=$derived(String(app.prefs!['server.language'] || 'auto'))
  function update(value:string) {
    draft=value;dirty=value.trim()!==address;message=''
  }
  async function save(clear=false) {
    const url=clear?'':draft.trim()
    warning=true
    if(!clear && !url) {message=l('server.urlEmpty');return}
    if(url && (!origin(url) || url.includes('#') || url.includes('?'))) {message=l('aiProvider.urlInvalid');return}
    saving=true;message=''
    try {
      if(!await app.save({'server.url':url})) {message=l('server.saveFailed');return}
      dirty=false;draft=url
      if(!url){connection='disconnected';return}
      connection='connecting'
      const result=await test('server',t('en','zh'),undefined,url)
      connection='connected'
      warning=result.model!=='asr+llm'
      message=l(!warning?'server.allGood':result.model==='asr'?'server.noAi':'server.asrNotReady',{prefix:l('server.savedPrefix')})
    } catch(e) {connection='error';message=l('server.savedButUnreachable',{message:String(e)})}
    finally {saving=false}
  }
</script>
<section class="group fields">
  <div>
    <div class="actions"><h2 id="address">{l('server.title')}</h2><span title={t('Use the address of a private SayIt server you trust.','请使用你信任的私有 SayIt 服务器地址。')}><Info size={14}/></span>{#if dirty}<span class="badge warning">{l('server.unsaved')}</span>{/if}</div>
    <small>{l('server.desc')}</small>
  </div>
  <form class="actions" onsubmit={e=>{e.preventDefault();void save()}}>
    <input aria-labelledby="address" type="url" autocomplete="off" spellcheck="false" placeholder="https://" disabled={saving} value={draft} oninput={e=>update(e.currentTarget.value)}/>
    <button class="primary" disabled={saving}>{l(saving?'server.savingAndTesting':'server.saveAndTest')}</button>
    <button type="button" disabled={saving || (!draft && !address)} onclick={()=>save(true)}>{l('server.restoreDefault')}</button>
  </form>
  {#if message}<small class={{warning,good:!warning}} role="status">{message}</small>{/if}
</section>
<section class="group row">
  <div><div class="actions"><h2 id="server-language">{l('server.languageTitle')}</h2><span title={l('server.languageNote')}><Info size={14}/></span></div><small>{l('server.languageShortNote')}</small></div>
  <select aria-labelledby="server-language" value={language} onchange={e=>app.save({'server.language':e.currentTarget.value})}>
    <option value="auto">{l('common.auto')}</option><option value="zh">{l('local.lang.zh')}</option><option value="en">{l('local.lang.en')}</option>
  </select>
</section>
<style>form{flex-wrap:wrap}input{flex:1;min-width:160px}small{margin-top:4px;overflow-wrap:anywhere}</style>
