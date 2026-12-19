<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {open} from '@tauri-apps/plugin-dialog'
  import {FolderOpen, Info} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  let {devices,hardwareError,locked,moving=$bindable()}:{devices?:string[];hardwareError:boolean;locked:boolean;moving:boolean}=$props()
  const p=$derived(app.prefs!), t=$derived(app.t), l=$derived(app.l)
  const idle=$derived(p['localAsr.unloadIdleSeconds'])
  const durations=[{seconds:600,label:'local.unload.10m'},{seconds:1800,label:'local.unload.30m'},{seconds:3600,label:'local.unload.1h'}]
  let editing=$state(false), hours=$state(0), minutes=$state(0), seconds=$state(0)
  const delay=$derived(hours*3600+minutes*60+seconds)
  const custom=$derived(!!idle && !durations.some(item=>item.seconds===idle))
  const names=$derived(new Intl.DisplayNames([t('en','zh-CN')],{type:'language'}))
  function duration(value:number) {
    const preset=durations.find(item=>item.seconds===value)
    if(preset)return l(preset.label)
    const units=[t('h','时'),t('min','分'),t('s','秒')]
    return [Math.floor(value/3600),Math.floor(value/60)%60,value%60].map((n,i)=>n?`${n} ${units[i]}`:'').filter(Boolean).join(' ')
  }
  function choose(value:string) {
    if(value!=='edit'){void setTime(value==='never'?null:Number(value));return}
    const initial=idle || 600
    hours=Math.floor(initial/3600);minutes=Math.floor(initial/60)%60;seconds=initial%60;editing=true
  }
  async function setTime(value:number|null) {
    if(await app.save({'localAsr.unloadIdleSeconds':value})) {
      editing=false;await app.refreshHealth().catch(app.error)
    }
  }
  type Folder={current:string;default:string}
  let folder=$state<Folder>(), destination=$state(''), confirmation:HTMLDialogElement
  const disabled=$derived(locked || !!app.progress)
  async function folderAction(action:'get'|'open'|'move'|'reset') {
    try {
      folder=await invoke<Folder>('model_folder',{action,path:action==='move'?destination:undefined})
      if(action==='move'||action==='reset') await Promise.all([app.weights(),app.refreshHealth()])
    } catch(e) {app.error(e)}
  }
  onMount(()=>{void folderAction('get')})
  async function change(reset:boolean) {
    try {
      const path=reset?'':await open({directory:true,multiple:false,title:l('local.pickDirTitle')})
      if(path===null || path===folder?.current)return
      destination=path;confirmation.showModal()
    } catch(e) {app.error(e)}
  }
  async function move() {
    confirmation.close();moving=true
    try {await folderAction(destination?'move':'reset')} finally {moving=false}
  }
</script>
<section class="group row">
  <div><h2 id="local-lang">{l('local.languageTitle')}</h2><small>{l('local.languageNote')}</small></div>
  <select aria-labelledby="local-lang" value={p['localAsr.language']} onchange={e=>app.save({'localAsr.language':e.currentTarget.value})}>
    <option value="auto">{l('common.auto')}</option>
    {#each app.selected?.languages ?? [] as code}<option value={code}>{names.of(code)}</option>{/each}
  </select>
</section>
<section class="group fields">
  <div class="row">
    <div><div class="actions"><h2 id="backend">{l('local.backendTitle')}</h2><span class="badge">{l(hardwareError?'local.backendCheckFailed':!devices?'local.backendChecking':devices.length?'local.backendGpuReady':'local.backendCpuOnly')}</span></div>
      <small>{l(hardwareError?'local.backendHintError':!devices?'local.backendHintLoading':devices.length?'local.backendHintGpu':'local.backendHintCpu')}</small>
    </div>
    <select aria-labelledby="backend" disabled={locked} value={p['localAsr.accelerator']} onchange={e=>app.save({'localAsr.accelerator':e.currentTarget.value})}>
      <option value="auto">{l('common.auto')}</option><option value="cpu">CPU</option><option value="gpu">GPU</option>
    </select>
  </div>
  {#if devices?.length && p['localAsr.accelerator']!=='cpu'}
    <div class="row"><div><span id="gpu">{l('local.gpuDeviceTitle')}</span><small>{l('local.gpuDeviceHint')}</small></div>
      <select aria-labelledby="gpu" disabled={locked} value={p['localAsr.gpuDevice']} onchange={e=>app.save({'localAsr.gpuDevice':e.currentTarget.value})}><option value="">{l('local.gpuDeviceAuto')}</option>{#each devices as device}<option value={device}>{device}</option>{/each}</select>
    </div>
  {/if}
</section>
<section class="group fields">
  <div class="row">
    <div><h2 id="retention">{l('local.unloadTitle')}</h2><small>{l('local.unloadDesc')}</small>
      <small>{idle===null?l('local.unloadNever'):idle===0?t('Now: memory is released after each use.','当前：每次使用后释放内存。'):l('local.unloadAfter',{duration:duration(idle)})}</small>
    </div>
    <select aria-labelledby="retention" value={editing?'edit':idle===null?'never':String(idle)} onchange={e=>choose(e.currentTarget.value)}>
      <option value="never">{l('local.unload.never')}</option><option value="0">{t('After each use','每次使用后')}</option>
      {#each durations as item}<option value={String(item.seconds)}>{l(item.label)}</option>{/each}
      {#if custom && idle}<option value={String(idle)}>{duration(idle)}</option>{/if}
      <option value="edit">{t('Custom…','自定义…')}</option>
    </select>
  </div>
  {#if editing}
    <form onsubmit={e=>{e.preventDefault();void setTime(delay)}}>
      <div class="row timer"><div class="actions">
        <label><input required type="number" min="0" max="24" bind:value={hours}/> {t('h','时')}</label>
        <label><input required type="number" min="0" max="59" bind:value={minutes}/> {t('min','分')}</label>
        <label><input required type="number" min="0" max="59" bind:value={seconds}/> {t('s','秒')}</label>
      </div><div class="actions"><button type="button" onclick={()=>editing=false}>{l('common.cancel')}</button><button class="primary" disabled={!Number.isInteger(delay)||delay<1||delay>86400}>{l('common.save')}</button></div></div>
      <small>{t('Choose 1 second to 24 hours. Changes apply to time already idle.','范围为 1 秒到 24 小时，计入已经空闲的时间。')}</small>
    </form>
  {/if}
</section>
<section class="group fields">
  <div class="actions"><h2>{l('local.storageTitle')}</h2><span title={l('local.storageHelp')}><Info size={14}/></span>
    {#if folder && folder.current!==folder.default}<span class="badge">{l('local.storageCustom')}</span>{/if}
  </div>
  {#if folder}
    <div class="row"><code>{folder.current}</code><button class="icon" aria-label={l('local.openDirAria')} title={l('local.openDir')} onclick={()=>folderAction('open')}><FolderOpen size={16}/></button></div>
    <div class="actions"><button disabled={disabled} onclick={()=>change(false)}>{l(moving?'common.processing':'local.changeLocation')}</button>
      {#if folder.current!==folder.default}<button disabled={disabled} onclick={()=>change(true)}>{l('local.restoreDefault')}</button>{/if}
    </div>
  {:else}<button onclick={()=>folderAction('get')}>{l('local.reload')}</button>{/if}
</section>
<dialog bind:this={confirmation} aria-labelledby="move-heading">
  <div class="fields"><h2 id="move-heading">{l(destination?'local.changeLocationTitle':'local.restoreDefaultTitle')}</h2>
    <code>{l('local.newLocation',{dir:destination||folder?.default||l('local.defaultDir')})}</code><small>{l('local.migrateNote')}</small>
    <div class="actions end"><button onclick={()=>confirmation.close()}>{l('common.cancel')}</button><button class="primary" disabled={disabled} onclick={move}>{l('common.confirm')}</button></div>
  </div>
</dialog>
<style>
  small{margin-top:5px;line-height:1.5}.group{min-width:0}select{max-width:45%;min-width:118px}.timer{flex-wrap:wrap}input[type=number]{width:64px}code{font-size:12px;overflow-wrap:anywhere;user-select:text}dialog{max-width:420px}
</style>
