<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {Check, FolderOpen} from '@lucide/svelte'
  import {app} from '../desktop.svelte'

  let {path, audio = false}: {path: string; audio?: boolean} = $props()
  let visible = $state(true)
  $effect(() => {
    if (!path) return
    visible = true
    const timer = window.setTimeout(() => visible = false, audio ? 5000 : 8000)
    return () => clearTimeout(timer)
  })
</script>

{#if visible}
  <div class="actions good" role="status">
    <Check size={14}/>
    <span class="truncate" title={path}>{app.l(audio ? 'record.savedTo' : 'history.savedTo', {path})}</span>
    <button class="icon" title={app.l('record.openFolder')} aria-label={app.l('record.openFolder')}
      onclick={() => invoke('reveal_file_in_folder', {filePath: path}).catch(app.error)}><FolderOpen size={14}/></button>
  </div>
{/if}

<style>
  .actions {font-size:12px; min-width:0; flex-wrap:nowrap}
  button.icon {height:22px; width:22px; min-height:22px; padding:3px; flex:none}
</style>
