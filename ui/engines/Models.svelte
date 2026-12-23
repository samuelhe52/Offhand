<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {Check, ChevronDown, Copy, Download, FolderOpen, HardDrive, Pause, X} from '@lucide/svelte'
  import {app, type Model} from '../desktop.svelte'
  import {openLink} from './services'
  let {devices,locked,loading=$bindable()}:{devices?:string[];locked:boolean;loading:boolean}=$props()
  const l=$derived(app.l), t=$derived(app.t), p=$derived(app.prefs!)
  const sources=['HuggingFace Mirror','HuggingFace']
  const source=$derived(p['localAsr.downloadSource'])
  const alternative=$derived(source===sources[0]?sources[1]:sources[0])
  let failed=$state(''), error=$state('')
  async function download(id:string, from:string) {
    if(from!==source && !await app.save({'localAsr.downloadSource':from}))return
    failed='';error=''
    await app.model('download',id)
    if(app.problem){failed=id;error=app.problem}
  }
  const ratings:Record<string,[string,number,number,boolean]>={
    'parakeet-unified-en-0.6b-gguf':['parakeetEn',9,9,false],
    'sensevoice-small-gguf':['sensevoice',8.5,7,true],
    'nemotron-asr-streaming-0.6b-gguf':['nemotron',8,7.5,false],
    'funasr-nano-2512-gguf':['funasr',7.5,8.8,true],
    'qwen3-asr-0.6b-gguf':['qwen06',7,8.5,false],
    'qwen3-asr-1.7b-q4-gguf':['qwen17Fast',4.5,8.8,false],
    'qwen3-asr-1.7b-gguf':['qwen17Accurate',4,9,true],
  }
  const primary=$derived(app.models.filter(m=>ratings[m.id][3]))
  const secondary=$derived(app.models.filter(m=>!ratings[m.id][3]))
  let more=$state(false), deleting=$state<Model>(), working=$state('')
  let confirmation:HTMLDialogElement, guide:HTMLDialogElement
  const visible=$derived(more?[...primary,...secondary]:primary)
  function name(model:Model){return l(`localModel.${ratings[model.id][0]}.name`)}
  function sourceName(value:string){return value==='HuggingFace Mirror'?l('local.source.mirror'):value}
  function size(mb:number){return mb>=1024?`${(mb/1024).toFixed(1)} GB`:`${Math.round(mb)} MB`}
  function link(model:Model,from:string){return `https://${from==='HuggingFace Mirror'?'hf-mirror.com':'huggingface.co'}/${model.repo}/resolve/${model.revision}/${model.file}`}
  function openFolder(){void invoke('model_folder',{action:'open'}).catch(app.error)}
  async function load(model:Model,action:'load'|'unload'|'select') {
    working=model.id;loading=true
    try {
      if(action==='select' && !await app.save({'localAsr.modelId':model.id,'localAsr.language':'auto'}))return
      if(action==='unload' || p['localAsr.unloadIdleSeconds']!==0)await app.model(action==='unload'?'unload':'load',model.id)
      else await app.refreshHealth().catch(app.error)
    } finally {working='';loading=false}
  }
  function remove(){
    if(!deleting)return
    void app.model('delete',deleting.id);confirmation.close()
  }
  onMount(()=>{void app.weights().catch(app.error)})
</script>
<section class="group">
  <div class="row"><h2>{l('local.modelTitle')}</h2><button class="icon" title={l('local.openModelDir')} aria-label={l('local.openModelDir')} onclick={openFolder}><FolderOpen size={15}/></button></div>
  {#if app.selected?.installed}<p class="help">{l('local.currentModel',{name:name(app.selected)})}</p>
  {:else if app.selected}<p class="warning">{l('local.notDownloadedWarning')}</p>{/if}
  {#if devices}<small>{devices.length?l(app.health?.os==='macos'?'local.gpuDetectedMac':'local.gpuDetected',{gpu:devices.join(l('common.listSeparator'))}):l('local.noGpu')}</small>{/if}
  <div class="row source"><span>{l('local.downloadSource')}</span>
    <div class="actions" role="group" aria-label={l('local.downloadSourceAria')}>
      {#each sources as from}<button class="quiet" aria-pressed={from===source} disabled={!!app.progress} onclick={()=>app.save({'localAsr.downloadSource':from})}>{sourceName(from)}</button>{/each}
    </div>
  </div>
  {#if !app.models.length}<small class="warning">{l('local.catalogEmpty')}</small>{/if}
  {#each visible as model (model.id)}
    {const rating=$derived(ratings[model.id])}
    {const selected=$derived(p['localAsr.modelId']===model.id)}
    {const loaded=$derived(app.health?.loaded===model.id)}
    {const progress=$derived(app.progress?.id===model.id ? app.progress : undefined)}
    <div class={['row','model',{selected}]}>
      <div class="summary">
        <div class="actions name"><span>{name(model)}</span>
          {#if rating[0]==='sensevoice'}<span class="badge">{l('local.recommended')}</span>{/if}
          {#if model.installed}<small><Check size={12}/>{l('local.downloaded')}</small>{/if}
          {#if loaded}<small class="good">{t('In memory','已加载')}</small>{/if}
        </div>
        <small>{l(`localModel.${rating[0]}.description`)}</small>
        <div class="facts">
          <span>{l('local.speed')}<i><b style:width={`${rating[1]*10}%`}></b></i></span>
          <span>{l('local.accuracy')}<i><b style:width={`${rating[2]*10}%`}></b></i></span>
          <span><HardDrive size={12}/>{size(model.bytes/1048576)}</span> ·
          <span>{l('local.memoryUsage',{size:`~${size(model.memoryMb)}`})}</span> ·
          <span>{l(`localModel.${rating[0]}.languages`)}</span>
        </div>
        {#if progress}<progress value={progress.bytes} max={progress.total} aria-label={l('local.downloadingAria',{name:name(model)})}></progress>
          <small>{l('local.downloading')}{l('local.downloadProgressBytes',{downloaded:size(progress.bytes/1048576),total:size(progress.total/1048576)})}</small>
        {:else if model.partial && !model.installed}<small>{t('Paused','已暂停')}{l('local.downloadedBytes',{downloaded:size(model.partial/1048576)})}</small>{/if}
      </div>
      <div class="actions controls">
        {#if progress}
          <button onclick={()=>app.model('pause',model.id)} aria-label={l('asrTest.pause')}><Pause size={14}/>{Math.floor(progress.bytes*100/progress.total)}%</button>
        {:else if working===model.id}<small>{l('local.loadingModel')}</small>
        {:else if !model.installed}
          <button class="primary" disabled={locked || !!app.progress} onclick={()=>download(model.id,source)}><Download size={14}/>{model.partial?t('Resume','继续'):l('local.download')}</button>
        {:else if !selected}<button disabled={locked} onclick={()=>load(model,'select')}>{l('local.select')}</button>
        {:else if loaded}<button disabled={locked} onclick={()=>load(model,'unload')}>{t('Unload','卸载内存')}</button>
        {:else if p['localAsr.unloadIdleSeconds']!==0}<button disabled={locked} onclick={()=>load(model,'load')}>{t('Preload','预加载')}</button>{/if}
        {#if !progress && (model.installed || model.partial>0)}
          <button class="quiet" disabled={locked || !!app.progress} onclick={()=>{deleting=model;confirmation.showModal()}}>{l('common.delete')}</button>
        {/if}
      </div>
    </div>
    {#if failed===model.id && !model.installed}
      <small role="alert" class="danger">{error}</small>
      <div class="actions">
        <button disabled={locked || !!app.progress} onclick={()=>download(model.id,alternative)}>{l('local.switchSourceRetry',{source:sourceName(alternative)})}</button>
        <button class="link" onclick={()=>guide.showModal()}>{l('local.manualGuide')}</button>
      </div>
    {/if}
  {/each}
  {#if loading && app.selected}<small role="status">{l('local.preloading',{name:name(app.selected)})} {l('local.preloadingNote')}</small>{/if}
  {#if secondary.length}<button class="quiet more" aria-expanded={more} onclick={()=>more=!more}><ChevronDown size={14}/>{more?l('common.collapse'):l('local.moreModels',{count:secondary.length})}</button>{/if}
  <button class="link manual" onclick={()=>guide.showModal()}>{l('local.slowDownloadHint')}</button>
</section>
<dialog bind:this={confirmation} aria-labelledby="delete-model" onclose={()=>deleting=undefined}>
  <h2 id="delete-model">{l('local.deleteModelTitle')}</h2>
  {#if deleting}<p class="help">{l('local.deleteModelBody',{name:name(deleting)})}</p>{/if}
  <div class="actions end"><button onclick={()=>confirmation.close()}>{l('common.cancel')}</button><button class="danger" disabled={locked || !!app.progress} onclick={remove}>{l('common.delete')}</button></div>
</dialog>
<dialog class="guide" bind:this={guide} aria-labelledby="guide" onclose={()=>app.weights().catch(app.error)}>
  <div class="row"><h2 id="guide">{l('local.offlineGuideTitle')}</h2><button class="icon" aria-label={l('common.close')} onclick={()=>guide.close()}><X size={16}/></button></div>
  {#each ['local.offlineStep1','local.offlineStep2','local.offlineStep3'] as step}<small>{l(step)}</small>{/each}
  {#each app.models as model (model.id)}
    <div class="row file"><div><div class="actions">{name(model)}<button class="icon" title={l('local.openModelFolder')} aria-label={l('local.openModelFolderAria',{name:name(model)})} onclick={openFolder}><FolderOpen size={14}/></button></div><small>{model.file}</small></div>
      <div>{#each sources as from}<div class="actions end"><button class="link" onclick={()=>openLink(link(model,from))}>{sourceName(from)}</button><button class="icon" title={l('common.copyLink')} aria-label={l('common.copyLinkAria',{label:from})} onclick={()=>app.copy(link(model,from))}><Copy size={13}/></button></div>{/each}</div>
    </div>
  {/each}
  <div class="actions end"><button onclick={()=>guide.close()}>{l('local.reload')}</button></div>
</dialog>
<style>
  .group{min-width:0}.group p{margin:13px 0 7px}.group p.warning{font-size:13px;border-radius:8px;background:color-mix(in srgb,var(--warn) 9%,transparent);padding:9px 12px}.source{color:var(--muted);margin:14px 0 12px;flex-wrap:wrap}.source .actions{gap:3px}.source button{font-size:12px;min-height:28px;padding:4px 9px}.source button[aria-pressed=true]{background:var(--active);color:var(--text)}.model{border:1px solid var(--border);border-radius:8px;padding:12px;margin-top:8px;flex-wrap:wrap}.selected{border-color:var(--primary);background:var(--active)}.summary{flex:1;min-width:235px}.name{flex-wrap:wrap;gap:5px 9px}.name small,.facts span{display:inline-flex;align-items:center;gap:4px}.name .badge{border-radius:20px;font-size:12px;padding:1px 8px}.facts{display:flex;gap:3px 10px;flex-wrap:wrap;color:var(--muted);font-size:12px;line-height:16px;margin-top:6px}.facts i,.facts b{display:block;height:5px;border-radius:5px}.facts i{width:54px;background:var(--subtle)}.facts b{background:var(--muted)}.controls{margin-left:auto}.more,.manual{display:flex;margin:8px auto 0;color:var(--muted);font-size:12px}.manual{margin-top:0;text-decoration:underline}.more[aria-expanded=true] :global(svg){transform:rotate(180deg)}progress{width:100%;height:5px;accent-color:var(--accent)}dialog{width:360px}dialog p{margin:12px 0 20px}.guide{width:600px;max-height:90vh;overflow:auto}.file{flex-wrap:wrap;border-top:1px solid var(--border);margin:10px 0;padding-top:8px}.file button{min-height:26px;height:26px;font-size:12px}
</style>
