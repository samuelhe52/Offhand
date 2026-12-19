<script lang="ts">
  import {onDestroy, untrack} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {Archive, Check, FileJson, FolderOpen, TriangleAlert} from '@lucide/svelte'
  import {app, keyName} from '../desktop.svelte'
  import Dialog from './Dialog.svelte'
  import {transferError} from './messages'

  type Section={kind:string; total:number; added:number; updated:number; skipped:number; cleared?:number}
  type Shortcut={action:string; attempted:string; kept:string; preset:string|null}
  type Preview={token:string; kind:'settings'|'archive'|'selected'; file:string|null; remote:boolean; exportedAt:string|null;
    sections:Section[]; mic:string|null; linked:number; unlinked:number; corrections:number; hotwords:number; providers:boolean;
    shortcuts:Shortcut[]; shorterRetention:number|null}
  type Result={folder:string|null; path:string|null}
  let {preview,onclose}:{preview:unknown;onclose:()=>void}=$props()
  const item=untrack(()=>preview as Preview)
  const l=$derived(app.l), t=$derived(app.t)
  const archive=item.kind==='archive', selected=item.kind==='selected'
  const has=(key:string)=>item.sections.some(s=>s.kind===key)
  const history=has('history')
  const keep=$derived(t('Keep current','保留本机数据'))
  const clear=$derived(t('Clear','清空'))
  const date=item.exportedAt?Date.parse(item.exportedAt):NaN
  const title=$derived(l(archive?'configTransfer.fullDataTitle':'configTransfer.importTitle'))
  const desc=$derived(selected?l('configTransfer.selectedImportDesc'):archive?t('Review what this backup will replace or keep. This cannot be undone.','请确认此备份将覆盖或保留的内容。此操作无法撤销。'):l('configTransfer.fullImportDesc'))
  const labels=$derived<Record<string,string>>({hotwordGroups:l('configTransfer.hotwordGroups'), textReplacements:l('configTransfer.textReplacements'),
    appSettings:l('configTransfer.appSettings'),promptPresets:l('configTransfer.promptPresets'),appPromptRules:l('configTransfer.appPromptRules'),
    history:t('History','历史记录'),manualCorrections:t('Manual corrections','手动纠错'),feedbackQueue:t('Feedback queue','反馈队列')})
  const omitted=archive?['appSettings','hotwordGroups','textReplacements','promptPresets','appPromptRules','history','manualCorrections','feedbackQueue'].filter(k=>!has(k)):[]
  const cleared=item.sections.find(s=>s.kind==='appSettings')?.cleared ?? 0
  const micName=$derived(item.mic?app.mics.find(m=>m.id===item.mic)?.name||l('mic.unavailable'):l('mic.systemDefault'))
  let acknowledged=$state(false)
  let acceptExpiry=$state(false)
  const needsConfirmation=$derived((item.mic!==null&&!acknowledged)||(item.shorterRetention!==null&&!acceptExpiry))
  let busy=$state(false)
  let done=$state<Result>()
  let failure=$state('')
  let used=false
  onDestroy(()=>{if(!used)void invoke('backup_cancel',{token:item.token}).catch(app.error)})

  function shortcutName({action,preset}:Shortcut) {
    switch(action) {
      case 'toggle':return l('settings.shortcuts.handsFree')
      case 'hold':return l('settings.shortcuts.ptt')
      case 'toggle-ai':return t('Toggle AI cleanup','切换 AI 整理')
      case 'ask':return l('voiceActions.ask.title')
      case 'translate':return l('voiceActions.translate.title')
      default:{
        const id=action.slice('preset:'.length)
        const key=`builtinPreset.${id}`
        return l(key)===key ? preset||id : l(key)
      }
    }
  }
  function summary(section:Section) {
    const {added,updated,skipped,total,kind}=section
    if(selected)return l('configTransfer.changeSummary',{added,updated,skipped})
    if(kind==='appSettings')return total?t(`Overwrite ${total} settings`,`覆盖 ${total} 项`):keep
    return total?t(`Replace · ${total}`,`覆盖 · ${total}`):clear
  }
  async function apply() {
    if(used||busy||app.busy||needsConfirmation)return
    busy=true;used=true
    try {
      done=await invoke<Result>('backup_apply',{token:item.token,mic:item.mic})
      await app.refreshHealth().catch(app.error)
    } catch(e) {failure=l('backup.importFailed',{message:transferError(e)})}
    finally {busy=false}
  }
  async function openFolder() {
    try {await invoke('backup_open_folder',{folder:done?.folder})}
    catch(e) {failure=transferError(e)}
  }
</script>

<Dialog title={done?l('configTransfer.importDone'):title} description={done?t('Your changes are now in effect.','更改已生效。'):desc} {onclose} {busy} warning={!done&&!selected}>
  {#snippet icon()}
    {#if done}<Check class="good" size={18}/>{:else if archive}<Archive size={18}/>{:else}<FileJson size={18}/>{/if}
  {/snippet}
  {#if done}
    {#if done.folder}
      <div class="fields">
        <div>{t(`${item.unlinked} recordings saved separately. They are not linked to History.`,`${item.unlinked} 个录音已单独保存，不会关联到历史记录。`)}</div>
        <small class="path">{done.path}</small>
        <button onclick={openFolder}><FolderOpen size={16}/>{t('Open recordings folder','打开录音文件夹')}</button>
      </div>
    {/if}
  {:else}
    <div class="file row">
      <span class="truncate" title={item.file??'WebDAV'}>{item.remote?'WebDAV':item.file}</span>
      {#if Number.isFinite(date)}<small>{new Date(date).toLocaleString(t('en','zh-CN'))}</small>{/if}
    </div>
    <div class="transfer-panel">
      {#each item.sections as section}
        <div class="row"><span>{labels[section.kind]}</span><small class={{warning:!selected&&summary(section)!==keep}}>{summary(section)}</small></div>
      {/each}
      {#each omitted as key}<div class="row"><span>{labels[key]}</span><small>{keep}</small></div>{/each}
      {#if archive}
        <div class="row"><span>{t('History recordings','历史录音')}</span><small class={{warning:history||item.shorterRetention!==null}}>{history?item.linked?t(`Replace · ${item.linked}`,`覆盖 · ${item.linked}`):clear:item.shorterRetention!==null?t('Shorter retention','缩短保留时间'):keep}</small></div>
        <div class="row"><span>{t('Unlinked recordings','未关联的录音')}</span><small>{item.unlinked?t(`Save separately · ${item.unlinked}`,`单独保存 · ${item.unlinked}`):l('configTransfer.none')}</small></div>
      {/if}
    </div>
    {#if item.unlinked}
      <small>{t('Unlinked clips go into a new folder. Use a local All data ZIP for playback from History.','未关联的录音将保存到新文件夹。若要在历史记录中播放，请使用本地「全部数据」ZIP 备份。')}</small>
    {/if}
    {#if archive && (has('feedbackQueue')||has('manualCorrections')||item.corrections)}
      <small>{t('Corrections and feedback are archived only. To withdraw an imported submission, use the original installation and server.','纠错和反馈仅存档，不会自动提交。请在原设备上使用原服务器撤回已导入的提交。')}</small>
    {/if}
    {#if !selected}
      <small>{t('This device, server address, update state, local paths and WebDAV settings stay unchanged. Correction consent is not transferred.','保留本机设备标识、服务器地址、更新状态、本地路径与 WebDAV 设置。纠错授权不会迁移。')}</small>
      {#if item.providers}<div class="transfer-note"><TriangleAlert size={15}/>{t('Provider addresses and keys are included. Import only a file you trust.','包含供应商接口地址和密钥，请仅导入可信文件。')}</div>{/if}
      {#if cleared}<div class="transfer-note"><TriangleAlert size={15}/>{t(`${cleared} provider addresses are unsafe or unsupported. Their addresses and keys will be cleared. Re-enter them before use.`,`${cleared} 个供应商地址不安全或不受支持，将同时清除地址与密钥。使用前请重新填写。`)}</div>{/if}
      {#if archive}<div class="transfer-note"><TriangleAlert size={15}/>{l('configTransfer.rollbackHint')}</div>{/if}
    {/if}
    {#if item.hotwords>1000}<div class="transfer-note"><TriangleAlert size={15}/>{l('configTransfer.hotwordLimitWarning',{current:item.hotwords,limit:1000})}</div>{/if}
    {#if item.shortcuts.length}
      <div class="transfer-note"><TriangleAlert size={15}/>
        <div class="path">
          {t('These shortcuts are unavailable or conflict on this device. The current bindings will stay in place. You can reassign them after import.','以下快捷键在本机不可用或有冲突，将保留当前绑定。导入后可重新设置。')}
          {#each item.shortcuts as shortcut}
            <div><strong>{shortcutName(shortcut)}</strong>: {keyName(shortcut.attempted,t)} · {t('Keep','保留')} {keyName(shortcut.kept,t)}</div>
          {/each}
        </div>
      </div>
    {/if}
    {#if item.shorterRetention!==null}
      <div class="microphone">
        <small class="warning">{t(`This backup shortens recording retention to ${item.shorterRetention} days. The next time SayIt opens, older recordings will be deleted. History text will remain.`,`此备份会将录音保留时间缩短到 ${item.shorterRetention} 天。下次打开 SayIt 时将删除超过此期限的录音，保留历史文字。`)}</small>
        <label class="actions"><input type="checkbox" bind:checked={acceptExpiry} disabled={busy}/>{t('Apply the shorter period and delete older recordings','应用较短的保留期限并删除过期录音')}</label>
      </div>
    {/if}
    {#if item.mic!==null}
      <div class="microphone">
        <small>{t('The old microphone ID cannot be used. Confirm this input, or cancel to choose another in Settings.','旧麦克风标识无法使用。请确认本机输入设备，或取消后在设置中另选设备。')}</small>
        <label class="actions"><input type="checkbox" bind:checked={acknowledged} disabled={busy}/>{t('Keep this input: ','保留此输入设备：')}{micName}</label>
      </div>
    {/if}
  {/if}
  {#if failure}<small role="alert" class="danger path">{failure}</small>{/if}
  {#snippet footer()}
    {#if app.busy&&!done}<small>{t('Finish recording first.','请先结束录音。')}</small>{/if}
    <div class="actions">
      {#if done||failure}<button class="primary" onclick={onclose}>{l('configTransfer.close')}</button>
      {:else}
        <button class="quiet" disabled={busy} onclick={onclose}>{l('configTransfer.cancel')}</button>
        <button class="primary" disabled={busy||app.busy||needsConfirmation} onclick={apply}>
          {l(busy?'backup.importing':selected?'configTransfer.confirmImport':'configTransfer.overwriteImport')}
        </button>
      {/if}
    </div>
  {/snippet}
</Dialog>

<style>
  .file{font-size:12px}.file small{flex-shrink:0}.path{overflow-wrap:anywhere}
  .transfer-panel{font-size:13px}.transfer-panel small{font-variant-numeric:tabular-nums}
  .microphone{background:var(--subtle);padding:12px;border-radius:10px}.microphone label{margin-top:8px;cursor:pointer;font-size:13px}
  input[type=checkbox]{width:17px;height:17px;min-height:0;accent-color:var(--primary);margin:0;flex:none}
</style>
