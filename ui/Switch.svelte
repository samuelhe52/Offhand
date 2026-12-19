<script lang="ts">
  import {app} from './desktop.svelte'
  let {name,label,hint='',disabled=false,checked,onchange}: {
    name:string; label:string; hint?:string; disabled?:boolean; checked?:boolean; onchange?:(value:boolean)=>unknown
  }=$props()
  let active=$derived(checked ?? Boolean(app.prefs?.[name]))
</script>
<div class="line">
  <div><strong>{label}</strong>{#if hint}<small>{hint}</small>{/if}</div>
  <button type="button" role="switch" aria-label={label} aria-checked={active} {disabled}
    onclick={()=>onchange ? onchange(!active) : app.save({[name]:!active})}><span></span></button>
</div>
<style>
  button, button:enabled:hover {min-height:0;padding:0;border:0;background:transparent}
  span {width:36px;height:20px;padding:2px;border-radius:10px;background:var(--dim);transition:background-color .15s}
  span::before {content:'';display:block;width:16px;height:16px;border-radius:50%;background:white;box-shadow:0 1px 2px #0002;transition:transform .15s}
  button:enabled:hover span {filter:brightness(.94)}
  button[aria-checked=true] span {background:var(--primary)}
  button[aria-checked=true] span::before {transform:translateX(16px)}
</style>
