<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {app} from '../desktop.svelte'
  import {bytes} from '../transfer/messages'
  import {describe, destination, list, type Login, type Entry} from './model'

  let {login,onclose,onpreview}:{login:Login;onclose:()=>void;onpreview:(preview:unknown)=>void} = $props()
  const l = $derived(app.l)
  const t = $derived(app.t)
  let dialog:HTMLDialogElement
  let files = $state.raw<Entry[]>([])
  let loading = $state(false)
  let selected = $state('')
  let failure = $state('')
  const busy = $derived(loading || !!selected)

  onMount(()=>{
    dialog.showModal()
    void load()
  })

  async function load() {
    failure = ''
    loading = true
    files = []
    try { files = await list(login) }
    catch (e) { failure = describe(e,login.url) }
    finally { loading = false }
  }

  async function preview({name,size}:Entry) {
    selected = name
    failure = ''
    try {
      const data = await invoke('webdav_restore',{login, name, size})
      dialog.close()
      onpreview(data)
    } catch (e) { failure = describe(e,login.url) }
    finally { selected = '' }
  }
</script>

<dialog bind:this={dialog} aria-labelledby="dav-browse" {onclose} oncancel={e=>{if (selected) e.preventDefault()}}>
  <h2 id="dav-browse">{l('webdav.restoreTitle')}</h2>
  <small dir="ltr">{destination(login.url)}</small>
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
    {#if failure}<button disabled={busy} onclick={load}>{l('common.retry')}</button>{/if}
    <button disabled={!!selected} onclick={()=>dialog.close()}>{l('common.cancel')}</button>
  </div>
</dialog>

<style>
  dialog{width:460px}small{overflow-wrap:anywhere}
  .files{max-height:256px;overflow:auto;margin-top:12px}.files button{width:100%;font-size:14px;justify-content:space-between;padding:8px 12px;gap:12px}
  .files small{white-space:nowrap}.end{margin-top:20px}
</style>
