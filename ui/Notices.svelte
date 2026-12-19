<script lang="ts">
  import {X} from '@lucide/svelte'
  import {app} from './desktop.svelte'
</script>
{#if app.problem||app.note}
  <div role="status" class={{error:!!app.problem}}>{app.problem||app.note}<button class="icon" aria-label={app.l('common.close')} onclick={()=>{app.note='';app.problem=''}}><X size={14}/></button></div>
{/if}
<style>
  div{position:absolute;z-index:500;bottom:24px;left:50%;transform:translateX(-50%);display:flex;align-items:center;gap:12px;background:var(--text);color:var(--bg);border-radius:9px;box-shadow:0 6px 20px #0002;padding:6px 8px 6px 16px;font-size:13px;max-width:85%;overflow-wrap:anywhere;user-select:text}button.icon{color:inherit}button.icon:hover{background:#ffffff20}.error{background:var(--danger);color:var(--card)}
</style>
