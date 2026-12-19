<script lang="ts">
  import Switch from '../Switch.svelte'
  let {label, name='', checked, disabled=false, onchange}: {
    label:string; name?:string; checked:boolean; disabled?:boolean; onchange?:(value:boolean)=>unknown
  } = $props()
</script>

<div class="toggle"><Switch {name} {label} {checked} {disabled} {onchange}/></div>

<style>
  .toggle {flex:none}
  .toggle :global(.line > div:first-child) {display:none}
</style>
