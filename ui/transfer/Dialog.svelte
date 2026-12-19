<script lang="ts">
  import {onMount, type Snippet} from 'svelte'
  import {X} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  let {title, description, icon, children, footer, onclose, busy=false, warning=false}: {
    title:string; description:string; icon:Snippet; children:Snippet; footer:Snippet; onclose:()=>void; busy?:boolean; warning?:boolean
  } = $props()
  let dialog:HTMLDialogElement
  onMount(()=>dialog.showModal())
</script>

<dialog bind:this={dialog} aria-label={title} oncancel={event=>{event.preventDefault();if(!busy)onclose()}}
  onpointerdown={event=>{if(event.target===dialog && !busy)onclose()}}>
  <header class="row">
    <div class={{tile:true,warning}}>{@render icon()}</div>
    <div class="heading"><h3>{title}</h3><small>{description}</small></div>
    <button class="icon" aria-label={app.l('configTransfer.close')} disabled={busy} onclick={onclose}><X size={16}/></button>
  </header>
  <div class="body fields">{@render children()}</div>
  <footer class="row">{@render footer()}</footer>
</dialog>

<style>
  dialog{padding:0;max-height:82vh;width:min(520px,90vw);overflow:hidden;border-radius:16px}
  dialog[open]{display:flex;flex-direction:column}
  header{align-items:flex-start;padding:20px 24px 16px}
  h3{font-size:15px;font-weight:600;line-height:21px;margin:0 0 4px}
  .tile{flex:none;width:36px;height:36px;background:var(--subtle);border:1px solid var(--border);border-radius:12px;display:grid;place-items:center}
  .tile.warning{background:color-mix(in srgb,var(--warn) 10%,transparent);border-color:color-mix(in srgb,var(--warn) 25%,transparent)}
  .heading{flex:1;min-width:0}
  .icon{margin:-4px -6px 0 0;color:var(--muted)}
  .body{padding:0 24px 20px;overflow-y:auto;display:flex;flex-direction:column;gap:14px}
  .body>:global(*){flex:none}
  footer{padding:14px 24px;background:color-mix(in srgb,var(--subtle) 40%,transparent);border-top:1px solid var(--border)}
  footer :global(.actions){flex-shrink:0;margin-left:auto}
  .body :global(.transfer-panel){overflow:hidden;border:1px solid var(--border);border-radius:12px}
  .body :global(.transfer-panel > *){padding:10px 14px}
  .body :global(.transfer-panel > * + *){border-top:1px solid var(--border)}
  .body :global(.transfer-panel small){flex-shrink:0}
  .body :global(.transfer-note){font-size:12px;line-height:19px;border-radius:12px;padding:10px 14px;background:color-mix(in srgb,var(--warn) 7%,transparent);border:1px solid color-mix(in srgb,var(--warn) 25%,transparent);display:flex;align-items:flex-start;gap:8px}
  .body :global(.transfer-note svg){margin-top:2px;flex:none;color:var(--warn)}
</style>
