<script lang="ts">
  import {app} from './desktop.svelte'
  import Switch from './Switch.svelte'
  import Services from './engines/Services.svelte'
  const l=$derived(app.l), p=$derived(app.prefs!)
  const custom=$derived(p['server.aiSource']==='custom')
</script>
<div class="page-title"><div><h1>{l('nav.aiService')}</h1><p class="help">{l('aiService.subtitle')}</p></div></div>
<div class="stack">
  {#if p.workMode==='server'}
    <section class="group">
      <Switch name="server.aiSource" label={l('ai.serverSource.title')} checked={custom}
        hint={custom ? l('ai.serverSource.descCustom') : app.t("You're in Server mode. AI cleanup runs on your server.",'当前为服务器模式，AI 整理由你的服务器完成。')}
        onchange={value=>app.save({'server.aiSource':value?'custom':'managed'})}/>
    </section>
  {/if}
  <Services kind="ai"/>
</div>
