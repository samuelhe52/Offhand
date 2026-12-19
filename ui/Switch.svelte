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
  button {position:relative;min-width:37px;width:37px;height:22px;border-radius:15px;background:var(--dim);padding:0;border:1px solid transparent;box-shadow:none}
  button[aria-checked=true] {background:var(--primary)}
  button:hover {filter:brightness(.94)}
  span {position:absolute;left:2px;top:2px;width:16px;height:16px;background:white;border-radius:50%;box-shadow:0 1px 2px #0002;transition:transform .15s}
  button[aria-checked=true] span {transform:translateX(15px)}
</style>
