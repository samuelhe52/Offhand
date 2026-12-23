<script lang="ts">
  import {onMount} from 'svelte'
  import {Palette,Settings,Stethoscope,UserRound,X} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import General from './General.svelte'
  import Appearance from './Appearance.svelte'
  import Usage from './Usage.svelte'
  import Backup from './Backup.svelte'
  import WebDav from './WebDav.svelte'
  import Diagnostics from './Diagnostics.svelte'
  import About from './About.svelte'
  import Notices from './Notices.svelte'
  const menu=[['general','general',Settings],['appearance','appearance',Palette],['usage','personalization',UserRound],['diagnostics','diagnostics',Stethoscope]] as const
  const l=$derived(app.l),about=$derived(app.sheet==='about')
  let dialog:HTMLDialogElement
  let backdropPress=false
  onMount(()=>dialog.showModal())
</script>
<dialog bind:this={dialog} class={{about}} aria-label={l(about?'about.title':'settings.title')} onclose={()=>app.sheet=''}
  onpointerdown={e=>backdropPress=e.target===dialog} onpointercancel={()=>backdropPress=false}
  onclick={e=>{if(backdropPress && e.target===dialog)dialog.close();backdropPress=false}}>
  <div class="inner">
    {#if !about}
      <nav>
        {#each menu as [key,name,Icon]}
          <button aria-current={app.sheet===key?'page':undefined} onclick={()=>app.sheet=key}><Icon size={18}/>{l(`settingsNav.${name}`)}</button>
        {/each}
      </nav>
    {/if}
    {#key app.sheet}
      <section>
        {#if about}<About/>
        {:else if app.sheet==='general'}<div class="stack"><General/><Backup/><WebDav/></div>
        {:else if app.sheet==='appearance'}<Appearance/>
        {:else if app.sheet==='usage'}<Usage/>
        {:else}<Diagnostics/>{/if}
      </section>
    {/key}
    <button class="icon close" aria-label={l('common.close')} onclick={()=>dialog.close()}><X size={17}/></button>
    <Notices/>
  </div>
</dialog>
<style>
  dialog{padding:0;width:min(90vw,1024px);height:85vh;border:0;overflow:hidden;background:var(--bg)}dialog::backdrop{background:#0008}dialog.about{width:min(90vw,510px);height:fit-content}.inner{display:flex;height:100%;position:relative}.about .inner{height:auto;max-height:85vh}nav{width:192px;background:var(--side);padding:32px 12px;flex-shrink:0;border-right:1px solid var(--border);display:flex;flex-direction:column;gap:4px}nav button{background:transparent;justify-content:flex-start;border:0;gap:12px;font-size:14px;line-height:20px;color:var(--muted);padding:10px 12px}nav [aria-current]{background:var(--active);color:var(--text);font-weight:500}section{padding:32px 40px 32px 32px;flex:1;min-width:0;overflow:auto}.close{position:absolute;top:10px;right:10px;background:var(--bg)}.about section{padding:32px}
  @media(max-width:940px){nav{width:152px;padding-inline:8px}section{padding:24px 30px 24px 20px}}
</style>
