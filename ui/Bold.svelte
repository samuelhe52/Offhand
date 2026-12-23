<script lang="ts">
  // Shows **text** in bold.
  let {text}:{text:string}=$props()
</script>
{#each text.split('**') as part,i}{#if i%2}<b>{part}</b>{:else}{part}{/if}{/each}
