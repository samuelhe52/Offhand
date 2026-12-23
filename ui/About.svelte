<script lang="ts">
  import {ExternalLink} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import {openLink} from './engines/services'
  import logo from './brand/app-icon-28@2x.png'
  const l=$derived(app.l), t=$derived(app.t)
  const repo='https://github.com/samuelhe52/SayIt'
  const source=$derived(repo+(app.health?.sourceRevision?`/tree/${app.health.sourceRevision}`:''))
</script>
<div class="stack">
  <div class="brand"><img src={logo} width="56" height="56" alt=""/><div><h1>SayIt Local <small>v{app.health?.version}</small></h1><p>{l('about.tagline')}</p></div></div>
  {#if app.health?.translocated}<p class="warning">{l('permissions.translocated')}</p>{/if}
  <section class="group links">
    <button class="link" onclick={()=>openLink(repo+'/releases')}>{l('about.viewReleases')} <ExternalLink size={13}/></button>
    <button class="link" onclick={()=>openLink(source)}>{t('Source code','源代码')} <ExternalLink size={13}/></button>
  </section>
  <small>{t('Free software under the AGPL-3.0 license. Began as a rewrite of SayIt by crosswk.','基于 AGPL-3.0 许可的自由软件，最初是对 crosswk 的 SayIt 的重写。')}</small>
</div>
<style>.brand{display:flex;align-items:center;gap:14px}.brand p{margin:3px 0;color:var(--muted)}h1{font-size:20px;margin:0}h1 small{font-size:13px;font-weight:400}.links{display:flex;flex-direction:column;align-items:flex-start;gap:8px}button.link{padding-inline:0}</style>
