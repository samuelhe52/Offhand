<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {app} from '../desktop.svelte'
  import {bytes, describe, destination, list, type Login, type Entry} from './model'

  let {login,localFirst,onclose,onpreview}:{login:Login;localFirst:boolean;onclose:()=>void;onpreview:(preview:unknown)=>void} = $props()
  const l = $derived(app.l)
  const t = $derived(app.t)
  let dialog:HTMLDialogElement
  let local = $state(false)
  let files = $state.raw<Entry[]>([])
  let loading = $state(false)
  let selected = $state('')
  let failure = $state('')
  const busy = $derived(loading || !!selected)

  onMount(()=>{
    dialog.showModal()
    void load(localFirst)
  })

  async function load(child:boolean) {
    local = child
    failure = ''
    loading = true
    files = []
    try { files = await list(login, child) }
    catch (e) { failure = describe(e,login.url) }
    finally { loading = false }
  }

  async function preview({name,size}:Entry) {
    selected = name
    failure = ''
    try {
      const data = await invoke('webdav_restore',{login, local, name, size})
      dialog.close()
      onpreview(data)
    } catch (e) { failure = describe(e,login.url) }
    finally { selected = '' }
  }
</script>

<dialog bind:this={dialog} aria-labelledby="dav-browse" {onclose} oncancel={e=>{if (selected) e.preventDefault()}}>
  <h2 id="dav-browse">{l('webdav.restoreTitle')}</h2>
  <div class="actions tabs">
    <button aria-pressed={local} disabled={busy} onclick={()=>load(true)}>SayIt Local</button>
    <button aria-pressed={!local} disabled={busy} onclick={()=>load(false)}>{t('Original (read-only)','原版（只读）')}</button>
  </div>
  <small dir="ltr">{local ? destination(login.url) : login.url}</small>
  <div class="files" aria-live="polite">
    {#if loading}<p class="help">{l('common.loading')}</p>
    {:else if files.length}
      {#each files as file (file.name)}
        <button class="quiet" title={file.name} disabled={busy} onclick={()=>preview(file)}>
          <span class="truncate">{file.name}</span>
          <small>{selected===file.name ? t('Downloading…','正在下载…') : file.size===null ? '' : bytes(file.size)}</small>
        </button>
      {/each}
    {:else if !failure}<p class="help">{l('webdav.restoreEmpty')}</p>{/if}
  </div>
  {#if failure}<small class="danger" role="alert">{failure}</small>{/if}
  <div class="actions end">
    {#if failure}<button disabled={busy} onclick={()=>load(local)}>{l('common.retry')}</button>{/if}
    <button disabled={!!selected} onclick={()=>dialog.close()}>{l('common.cancel')}</button>
  </div>
</dialog>

<style>
  dialog{width:460px}small{overflow-wrap:anywhere}.tabs{margin:16px 0 8px}.tabs button[aria-pressed=true]{background:var(--subtle);border-color:var(--primary)}
  .files{max-height:256px;overflow:auto;margin-top:12px}.files button{width:100%;font-size:14px;justify-content:space-between;padding:8px 12px;gap:12px}
  .files small{white-space:nowrap}.end{margin-top:20px}
</style>
