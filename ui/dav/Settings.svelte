<script lang="ts">
  import {onMount} from 'svelte'
  import {Eye, EyeOff, LoaderCircle, RotateCcw, X} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import Switch from '../Switch.svelte'
  import {configure, counts, defaultUrl, describe, destination, hasSavedPassword, intervals, list, settings, type Login} from './model'

  let {onclose,browse}: {onclose:()=>void; browse:(login:Login)=>void} = $props()
  const l = $derived(app.l)
  const t = $derived(app.t)
  const saved = !!settings().login.url
  let draft = $state(settings())
  if (!draft.login.url) draft.login.url = defaultUrl
  let dialog:HTMLDialogElement
  let revealed = $state(false)
  let task = $state('')
  let failure = $state('')
  let testCount = $state<number>()
  let confirmingRemoval = $state(false)
  const url = $derived(draft.login.url.trim())
  const folder = $derived(destination(url))
  const warning = $derived.by(()=>{
    if (!url) return ''
    if (/^http:\/\//i.test(url)) return l('webdav.error.urlInsecure')
    if (!/^https:\/\//i.test(url)) return l('webdav.error.urlScheme')
    try {
      const value = new URL(url)
      if (value.username || value.password || value.hash || value.search || url.includes('\\')) return describe('invalidUrl',url)
      return ''
    } catch { return describe('invalidUrl',url) }
  })
  const canKeep = $derived(hasSavedPassword(draft.login))
  const ready = $derived(!!url && !warning && !!draft.login.username.trim() && (canKeep || !!draft.login.password))
  const showPassword = $derived(revealed ? t('Hide password','隐藏密码') : t('Show password','显示密码'))
  onMount(()=>dialog.showModal())

  function changed(identity:boolean) {
    failure = ''
    testCount = undefined
    confirmingRemoval = false
    if (identity) {
      draft.confirmed = null
      draft.enabled = false
      draft.login.password = ''
      revealed = false
    }
  }

  async function run(kind:'test'|'save'|'remove') {
    if (task) return
    task = kind
    failure = ''
    testCount = undefined
    try {
      if (kind === 'test') {
        testCount = (await list(draft.login,false)).length
      } else {
        await configure(kind === 'remove' ? null : draft)
        dialog.close()
      }
    } catch (e) { failure = describe(e,url) }
    finally { task = '' }
  }
</script>

<dialog bind:this={dialog} aria-labelledby="dav-heading" {onclose} oncancel={e=>{if (task === 'save' || task === 'remove') e.preventDefault()}}>
  <div class="row heading">
    <h2 id="dav-heading">{l('webdav.settingsTitle')}</h2>
    <button class="icon" aria-label={l('common.close')} disabled={!!task} onclick={()=>dialog.close()}><X size={17}/></button>
  </div>
  <fieldset disabled={!!task}>
    <div class="fields">
      <div>
        <label for="dav-url">{l('webdav.url')}</label>
        <input id="dav-url" type="url" autocomplete="off" spellcheck="false" placeholder={defaultUrl} bind:value={draft.login.url} oninput={()=>changed(true)}/>
        {#if warning}<small class="danger">{warning}</small>
        {:else}<small>{t('Enter an existing folder. SayIt Local only reads the original backups here.', '请填写已有文件夹的地址。SayIt Local 只会读取这里的原版备份。')}</small>{/if}
      </div>
      <div class="credentials">
        <div>
          <label for="dav-user">{l('webdav.username')}</label>
          <input id="dav-user" autocomplete="off" spellcheck="false" bind:value={draft.login.username} oninput={()=>changed(true)}/>
        </div>
        <div>
          <label for="dav-password">{l('webdav.password')}</label>
          <div class="secret">
            <input id="dav-password" type={revealed ? 'text':'password'} autocomplete="off" bind:value={draft.login.password}
              placeholder={canKeep ? t('Leave blank to keep','留空保留已保存的密码') : ''}
              oninput={event=>{changed(false);if (!event.currentTarget.value) revealed=false}}
              onkeydown={event=>{if(event.key==='Enter' && ready) void run('test')}}/>
            <button class="icon" disabled={!draft.login.password} title={showPassword} aria-label={showPassword} onclick={()=>revealed=!revealed}>
              {#if revealed}<EyeOff size={15}/>{:else}<Eye size={15}/>{/if}
            </button>
          </div>
        </div>
      </div>
      <small>{l('webdav.jianguoyunHint')}</small>
    </div>
    <button class="link restore" disabled={!ready} onclick={()=>browse($state.snapshot(draft.login))}>
      <RotateCcw size={14}/>{t('Restore an original backup (read-only)','恢复原版备份（只读）')}
    </button>
    <hr/>
    <label class="permission">
      <input type="checkbox" disabled={!ready} checked={draft.confirmed === folder} onchange={e=>{
        draft.confirmed = e.currentTarget.checked ? folder : null
        if (!draft.confirmed) draft.enabled = false
      }}/>
      <span>{t('Allow backups and removal of old SayIt Local copies only in:', '仅允许在以下目录备份和清理 SayIt Local 的旧备份：')}</span>
    </label>
    {#if url && !warning}
      <p class="address" dir="ltr">{folder}</p>
      <small>{l('webdav.urlHint')}</small>
    {/if}
    <hr/>
    <div class="options">
      <h4>{l('webdav.contentTitle')}</h4>
      <div class="row"><span>{l('webdav.includeConfig')}</span><small>{l('webdav.always')}</small></div>
      <Switch name="webdav.includeHistory" label={l('webdav.includeHistory')} checked={draft.history} onchange={value=>draft.history=value}/>
      <Switch name="webdav.includeAudio" label={l('webdav.includeAudio')} checked={draft.audio} onchange={value=>draft.audio=value}/>
      {#if draft.audio}
        <small class="warning">{l('webdav.audioOnHint')}</small>
        {#if !draft.history}<small>{t('Without History, recordings restore as separate files without linked playback.','不含历史记录时，录音会恢复为独立文件，无法在历史记录中播放。')}</small>{/if}
      {/if}
    </div>
    <hr/>
    <div class="options">
      <div class="row muted">
        <span>{l('webdav.intervalLabel')}</span>
        <div class="choices" role="group" aria-label={l('webdav.intervalLabel')}>
          {#each Object.entries(intervals) as [hours,key]}
            <button aria-pressed={draft.hours===Number(hours)} onclick={()=>draft.hours=Number(hours)}>{l(`webdav.interval.${key}`)}</button>
          {/each}
        </div>
      </div>
      <div>
        <div class="row muted">
          <span>{l('webdav.keepLabel')}</span>
          <div class="choices" role="group" aria-label={l('webdav.keepLabel')}>
            {#each counts as n}
              <button aria-pressed={draft.keep===n} onclick={()=>draft.keep=n}>{n}</button>
            {/each}
          </div>
        </div>
        <small>{l('webdav.keepHint')}</small>
      </div>
    </div>
  </fieldset>
  <div class="actions footer">
    <div aria-live="polite">
      {#if failure}<small class="danger">{failure}</small>
      {:else if testCount !== undefined}<small class="good">{l('webdav.testOk',{count:testCount})}</small>
      {:else if saved}
        {#if confirmingRemoval}
          <button class="link danger" disabled={!!task} onclick={()=>run('remove')}>{t('Confirm disconnect','确认断开连接')}</button>
          <button class="quiet" disabled={!!task} onclick={()=>confirmingRemoval=false}>{l('common.cancel')}</button>
        {:else}
          <button class="link muted" disabled={!!task} onclick={()=>confirmingRemoval=true}>{t('Forget server','移除服务器')}</button>
        {/if}
      {/if}
    </div>
    <button disabled={!ready || !!task} onclick={()=>run('test')}>
      {#if task==='test'}<LoaderCircle class="spin" size={15}/>{/if}{l('webdav.test')}
    </button>
    <button class="primary" disabled={!ready || !!task} onclick={()=>run('save')}>{l('webdav.done')}</button>
  </div>
</dialog>

<style>
  dialog{width:520px}.heading{margin-bottom:16px}fieldset{border:none;padding:0;margin:0;min-width:0}
  label{display:block;color:var(--muted);font-weight:400;margin-bottom:4px}input:not([type=checkbox]){width:100%;height:36px}
  .credentials{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px}.secret{position:relative}
  .secret #dav-password{padding-right:36px}.secret button{position:absolute;right:2px;top:2px}
  .restore{margin-top:10px}.permission{display:flex;gap:8px;color:var(--text);align-items:baseline;cursor:pointer}
  .permission input{margin:0}.address{font-size:12px;font-weight:500;overflow-wrap:anywhere;user-select:text;-webkit-user-select:text}
  .options{display:grid;gap:12px}.options :global(.line+.line){margin:0}.options :global(strong){font-weight:400}.options .row small{flex-shrink:0}
  .choices{display:flex;background:var(--subtle);padding:3px;border-radius:8px;gap:2px}
  .choices button{font-size:12px;padding:3px 12px;min-height:24px;border:0;background:transparent;border-radius:6px}
  .choices button[aria-pressed=true]{background:var(--card);box-shadow:0 1px 2px #0002;color:var(--text)}
  .footer{margin-top:20px}.footer>div{flex:1;overflow-wrap:anywhere}.footer .danger{color:var(--danger)}.footer .muted{color:var(--muted)}
  small{font-size:11px;line-height:16px;margin-top:4px}.footer :global(.spin){animation:turn 1s linear infinite}@keyframes turn{to{transform:rotate(360deg)}}
</style>
