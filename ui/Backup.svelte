<script lang="ts">
  import {onDestroy} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {listen, type UnlistenFn} from '@tauri-apps/api/event'
  import {open, save} from '@tauri-apps/plugin-dialog'
  import {Check, Download, FolderOpen, LoaderCircle, Upload} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import Confirm from './transfer/Confirm.svelte'
  import Export from './transfer/Export.svelte'
  import {bytes, transferError, type Selection, type Progress} from './transfer/messages'

  const l = $derived(app.l)
  const kinds = ['config','full'] as const
  type Kind = typeof kinds[number]
  let paths = $state({config:'', full:''})
  let progress = $state<Progress>()
  let preview = $state.raw<{token:string}>()
  let selecting = $state(false)
  let busy = $state('')
  let error = $state('')
  let mounted = true
  onDestroy(()=>{mounted=false})

  function filters(kind:Kind) {
    return [{name:l(kind==='config'?'configTransfer.fileConfig':'configTransfer.fileBackup'),extensions:[kind==='config'?'json':'zip']}]
  }
  async function write(selection:Selection) {
    selecting=false
    const kind = selection.mode==='full'?'full':'config'
    busy=`export-${kind}`; error=''
    let off:UnlistenFn|undefined
    try {
      const stamp = new Date().toISOString().slice(0,19).replace(/[T:]/g,'-')
      const name = kind==='full'?`backup-${stamp}.zip`:`config-${stamp}.json`
      const path = await save({title:l(`backup.${kind}Title`),defaultPath:`sayit-local-${name}`,filters:filters(kind)})
      if(!path || !mounted)return
      paths[kind]=''
      if(kind==='full') {
        progress={phase:'preparing',percent:0,processedBytes:0,processedFiles:0,totalBytes:0,totalFiles:0}
        off=await listen<Progress>('backup-export-progress',event=>{progress=event.payload})
      }
      await invoke('backup_export',{path,selection})
      paths[kind]=path
    } catch(e) {error=l('backup.exportFailed',{message:transferError(e)})}
    finally {off?.();busy='';progress=undefined}
  }
  async function read(kind:Kind) {
    busy=`import-${kind}`;error=''
    try {
      const path=await open({title:l(`backup.${kind}Title`),filters:filters(kind),multiple:false,directory:false})
      if(!path || !mounted)return
      const result=await invoke<{token:string}>('backup_inspect',{path})
      if(mounted)preview=result
      else await invoke('backup_cancel',{token:result.token})
    } catch(e) {error=l('backup.importFailed',{message:transferError(e)})}
    finally {busy=''}
  }
</script>

<section class="group">
  <h2>{l('backup.title')}</h2>
  <p class="help">{l('backup.desc')}</p>
  {#each kinds as kind}
    {const exporting=$derived(busy===`export-${kind}`)}
    {const importing=$derived(busy===`import-${kind}`)}
    <div class="choice">
      <div class="row">
        <div><strong>{l(`backup.${kind}Title`)}</strong><small>{l(`backup.${kind}Desc`)}</small></div>
        <div class="actions">
          <button disabled={!!busy} onclick={()=>kind==='config'?selecting=true:write({mode:'full'})}>
            {#if exporting}<LoaderCircle size={16} class="spin"/>{:else}<Download size={16}/>{/if}
            {l(exporting?kind==='full'?'backup.packing':'backup.exporting':'backup.export')}
          </button>
          <button disabled={!!busy} onclick={()=>read(kind)}>
            {#if importing}<LoaderCircle size={16} class="spin"/>{:else}<Upload size={16}/>{/if}
            {l(importing?'backup.importing':'backup.import')}
          </button>
        </div>
      </div>
      {#if kind==='full' && progress}
        <div class="progress" role="status">
          <div class="row">{l(`backup.status.${progress.phase}`)}<small>{progress.percent}%</small></div>
          <progress aria-label={l('backup.fullProgressAria')} value={progress.percent} max="100"></progress>
          <small>{progress.phase==='packingAudio' ? l('backup.fileProgress',{done:progress.processedFiles,total:progress.totalFiles,doneBytes:bytes(progress.processedBytes),totalBytes:bytes(progress.totalBytes)}) : l('backup.pleaseWait')}</small>
        </div>
      {:else if paths[kind]}
        <div class="saved actions good" role="status">
          <Check size={14}/>{l('backup.savedToLabel')}<span class="truncate" title={paths[kind]}>{paths[kind]}</span>
          <button class="icon" title={l('backup.openFolder')} aria-label={l('backup.openFolder')} onclick={()=>invoke('reveal_file_in_folder',{filePath:paths[kind]}).catch(app.error)}><FolderOpen size={14}/></button>
        </div>
      {/if}
    </div>
  {/each}
  {#if error}<small class="danger" role="alert">{error}</small>{/if}
</section>
{#if selecting}<Export onclose={()=>selecting=false} onexport={write}/>{/if}
{#if preview}<Confirm {preview} onclose={()=>preview=undefined}/>{/if}

<style>
  p{margin:4px 0 20px}.choice + .choice{margin-top:16px;padding-top:16px;border-top:1px solid var(--border)}
  strong{font-weight:500}.actions{flex-shrink:0}.choice small{margin-top:2px}
  .saved,.progress,.danger{border-radius:6px;padding:8px 12px;margin-top:10px;font-size:12px}
  .saved{background:color-mix(in srgb,var(--good) 10%,transparent);white-space:nowrap}.saved span{min-width:0;flex:1;color:var(--text)}.saved .icon{min-height:22px;height:22px;width:22px}
  .danger{background:color-mix(in srgb,var(--danger) 10%,transparent);overflow-wrap:anywhere}
  .progress{border:1px solid var(--border);font-variant-numeric:tabular-nums}progress{width:100%;height:6px;accent-color:var(--primary)}
  :global(.choice .spin){animation:spin 1s linear infinite}@keyframes spin{to{transform:rotate(360deg)}}
</style>
