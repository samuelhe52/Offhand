<script lang="ts">
  import {app} from './desktop.svelte'
  import Services from './engines/Services.svelte'
  const l=$derived(app.l)
</script>
<div class="page-title"><div><h1>{l('nav.aiService')}</h1><p class="help">{l('aiService.subtitle')}</p></div></div>
<div class="stack">
  <Services kind="ai"/>
</div>
