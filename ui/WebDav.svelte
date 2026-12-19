<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {listen} from '@tauri-apps/api/event'
  import {CloudUpload, LoaderCircle, RotateCcw, Settings2} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import Switch from './Switch.svelte'
  import Settings from './dav/Settings.svelte'
  import Browse from './dav/Browse.svelte'
  import Confirm from './transfer/Confirm.svelte'
  import {bytes, configure, describe, hasSavedPassword, intervals, settings, type LastResult, type Login, type Progress} from './dav/model'

  const l = $derived(app.l)
  const t = $derived(app.t)
  const config = $derived(settings())
  const last = $derived(app.prefs!['webdav.lastResult'] as LastResult|undefined)
  const target = $derived(config.confirmed || config.login.url)
  let progress = $state<Progress|null>(null)
  let action = $state('')
  let failure = $state('')
  let editing = $state(false)
  let browser = $state<{login:Login; localFirst:boolean}>()
  let preview = $state.raw<unknown>()
  const busy = $derived(!!action || !!progress)
  const running = $derived(!!progress || action==='backup')
  const backupLabel = $derived(l(running ? 'webdav.backingUp' : 'webdav.backupNow'))
  const status = $derived(last ? (last.ok ? 'ok' : 'failed') : 'never')
  const summary = $derived.by(()=>{
    if (progress) {
      const scope = ['uploading','verifying'].includes(progress.phase) ? 'webdav' : 'backup'
      return l(`${scope}.status.${progress.phase}`)
    }
    const kind = config.history ? (config.audio ? 'all' : 'configHistory') : (config.audio ? 'configAudio' : 'config')
    const parts = [config.confirmed ? l(`webdav.summary.${kind}`) : t('Original backups (read-only)','原版备份（只读）')]
    if (config.enabled) parts.push(l(`webdav.interval.${intervals[config.hours]}`))
    if (last) {
      parts.push(new Date(last.at).toLocaleString(undefined,{month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit'}))
      if (last.ok) parts.push(bytes(last.bytes))
    }
    return parts.join(' · ')
  })

  onMount(()=>{
    // Subscribe before reading the snapshot so opening settings mid-upload also works.
    let changed = false
    const off = listen<Progress|null>('webdav-backup-progress',event=>{
      changed = true
      progress = event.payload
      if (progress) failure = ''
    })
    void off.then(()=>invoke<Progress|null>('webdav_progress')).then(value=>{
      if (!changed) progress = value
    }).catch(app.error)
    return ()=>{ void off.then(unlisten=>unlisten()).catch(app.error) }
  })

  async function run(kind:'backup'|'toggle') {
    failure = ''
    action = kind
    try {
      if (kind === 'backup') await invoke('webdav_backup_now')
      else await configure({...config, enabled:!config.enabled})
    } catch (e) { failure = describe(e,config.login.url) }
    finally { action = '' }
  }

  function showSettings() {
    failure = ''
    editing = true
  }
</script>

<section class="group">
  <div class="row">
    <div>
      <h2>{l('webdav.title')}</h2>
      <p class="help">{l('webdav.desc')}</p>
    </div>
    {#if config.confirmed}
      <div class="auto"><Switch name="webdav.enabled" label={l('webdav.autoLabel')} checked={config.enabled} disabled={busy} onchange={()=>run('toggle')}/></div>
    {:else}
      <button disabled={busy} onclick={showSettings}><Settings2 size={16}/>{l('webdav.configure')}</button>
    {/if}
  </div>
  {#if config.login.url}
    <div class={['server',{active:config.enabled}]}>
      <div class="row">
        <strong class="truncate" title={target} dir="ltr">{target.replace(/^https:\/\//i,'').replace(/\/+$/,'')}</strong>
        <span class={['badge',progress ? 'working' : status]} aria-live="polite">
          {progress ? `${progress.percent}%` : l(`webdav.state.${status}`)}
        </span>
      </div>
      <div class="row summary">
        <small class="truncate" title={summary}>{summary}</small>
        <div class="actions">
          {#if config.confirmed}
            <button class="icon" disabled={busy} title={backupLabel} aria-label={backupLabel} onclick={()=>run('backup')}>
              {#if running}<LoaderCircle class="spinner" size={14}/>{:else}<CloudUpload size={14}/>{/if}
            </button>
          {/if}
          <button class="icon" disabled={busy || !hasSavedPassword(config.login)} title={l('webdav.restore')} aria-label={l('webdav.restore')}
            onclick={()=>{failure='';browser={login:config.login,localFirst:!!config.confirmed}}}><RotateCcw size={14}/></button>
          {#if config.confirmed}
            <button class="icon" disabled={busy} title={l('webdav.settings')} aria-label={l('webdav.settings')} onclick={showSettings}><Settings2 size={14}/></button>
          {/if}
        </div>
      </div>
      {#if progress}
        <progress aria-label={l('webdav.progressAria')} max="100" value={progress.percent}></progress>
      {:else if failure}
        <small class="danger" role="alert">{failure}</small>
      {:else if last?.error}
        <small class="danger">{describe(last.error,config.login.url)} <span class="detail" title={last.error}>{l('webdav.errorDetail')}</span></small>
      {:else if last?.cleanupFailed}
        <small class="warning">{t('Backup complete, but some old copies could not be removed.','备份已完成，但未能清理部分旧备份。')}</small>
      {/if}
    </div>
  {/if}
</section>

{#if editing}
  <Settings onclose={()=>editing=false} browse={login=>browser={login,localFirst:false}}/>
{/if}
{#if browser}
  <Browse {...browser} onclose={()=>browser=undefined} onpreview={data=>{browser=undefined;editing=false;preview=data}}/>
{/if}
{#if preview !== undefined}
  <Confirm {preview} onclose={()=>preview=undefined}/>
{/if}

<style>
  .help{margin-top:4px}.auto,.actions{flex-shrink:0}.auto :global(strong){color:var(--muted);font-weight:400;white-space:nowrap}
  .auto :global(.line){gap:8px}.server{margin-top:16px;border:1px solid var(--border);border-radius:8px;padding:12px}
  .server.active{border-color:var(--primary);background:color-mix(in srgb,var(--primary) 5%,var(--card))}
  .server strong{font-size:12px}.summary{margin-top:4px;gap:8px}.summary .actions{gap:2px}
  .summary button.icon{width:22px;min-height:22px;height:22px;border-radius:4px}
  .server small,.badge{font-size:11px;line-height:16px}.badge{font-weight:500;font-variant-numeric:tabular-nums;flex-shrink:0;padding:2px 6px}
  .ok,.failed,.working{background:color-mix(in srgb,currentColor 10%,transparent)}.ok{color:var(--good)}.failed{color:var(--danger)}.working{color:var(--warn)}
  .detail{cursor:help;text-decoration:underline;text-underline-offset:2px;color:var(--muted)}.danger,.warning{margin-top:6px;overflow-wrap:anywhere}
  progress{display:block;width:100%;height:4px;margin-top:6px;accent-color:var(--primary);border:none;border-radius:4px;overflow:hidden}
  .actions :global(.spinner){animation:spin 1s linear infinite}@keyframes spin{to{transform:rotate(360deg)}}
</style>
