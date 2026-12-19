<script lang="ts">
  import {ExternalLink} from '@lucide/svelte'
  import {onMount} from 'svelte'
  import {listen} from '@tauri-apps/api/event'
  import {invoke} from '@tauri-apps/api/core'
  type Release={phase:string;version:string;percent:number;notes:string;checking:boolean;detail:string}
  let release=$state.raw<Release>()
  let installProblem=$state('')
  function send(action:string){
    installProblem=''
    return invoke<Release>('update_action',{action}).then(value=>release=value).catch(reason=>{
      if(action==='install')installProblem=String(reason)
      else app.error(reason)
    })
  }
  onMount(()=>{
    const off=listen<Release>('update-status',e=>release=e.payload)
    void off.then(()=>send('status'))
    return ()=>{void off.then(stop=>stop())}
  })
  const status:Record<string,string>={idle:'neverChecked',checking:'checking',error:'checkFailed',downloading:'downloading',ready:'downloaded',installing:'installing',latest:'upToDate'}
  import {app} from './desktop.svelte'
  import {openLink} from './engines/services'
  import logo from './brand/app-icon-28@2x.png'
  const l=$derived(app.l), t=$derived(app.t)
  const repo='https://github.com/samuelhe52/SayIt'
  const source=$derived(repo+'/tree/'+(app.health?.sourceRevision || 'rewrite'))
</script>
<div class="stack">
  <div class="brand"><img src={logo} width="56" height="56" alt=""/><div><h1>SayIt Local <small>v{app.health?.version}</small></h1><p>{l('about.tagline')}</p></div></div>
  <section class="group">
    <h2>{l('about.updateSection')}</h2>
    {#if release && release.phase!=='manual'}
      <div class="row">
        {#if release.phase==='install_error'}
          <span>{t(`Couldn't install v${release.version}.`, `未能安装 v${release.version}。`)}</span>
        {:else}
          <span>{l(`about.${status[release.phase]}`,{version:release.version,percent:release.percent})}</span>
        {/if}
        <button disabled={release.checking || release.phase==='installing'} onclick={()=>send('check')}>
          {l(release.checking && release.phase==='ready' ? 'about.checkingShort' : 'about.checkUpdate')}
        </button>
        {#if release.phase==='ready'}<button class="primary" disabled={app.busy} onclick={()=>send('install')}>{l('about.installNow')}</button>{/if}
      </div>
      {#if release.phase==='ready'}
        {#if installProblem}<p role="alert" class="detail">{installProblem}</p>{/if}
        <p>{t('Install now or quit to update. SayIt will restart after installation.', '立即安装，或退出时更新。安装成功后 SayIt 会自动重启。')}</p>
      {:else if release.phase==='install_error'}
        <div role="alert">
          <p>{t('Check for updates to retry, or download the installer from GitHub.', '重新检查更新以重试，或从 GitHub 下载安装包。')}</p>
          <p class="detail">{release.detail}</p>
        </div>
      {/if}
      {#if release.notes}<details><summary>{l('about.releaseNotes',{version:release.version})}</summary><p style="white-space:pre-wrap">{release.notes}</p></details>{/if}
    {:else if app.health?.translocated}
      <p>{l('permissions.translocated')}</p>
    {:else if release}
      <small>{t('Updates for this build are available on GitHub.','此版本请通过 GitHub 手动更新。')}</small>
    {/if}
    <button class="link" onclick={()=>openLink(repo+'/releases')}>{l('about.viewReleases')} <ExternalLink size={13}/></button>
  </section>
  <div class="row"><small>SayIt · crosswk &amp; {t('contributors','贡献者')} · AGPL-3.0</small><button class="link" onclick={()=>openLink(source)}>{t('Source code','源代码')} <ExternalLink size={13}/></button></div>
</div>
<style>.brand{display:flex;align-items:center;gap:14px}.brand p{margin:3px 0;color:var(--muted)}h1{font-size:20px;margin:0}h1 small{font-size:13px;font-weight:400}button.link{margin-top:6px;padding-inline:0}.detail{white-space:pre-wrap;overflow-wrap:anywhere;user-select:text}</style>
