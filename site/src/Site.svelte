<script lang="ts">
  import { onMount } from 'svelte'
  import { code, fetchPublic, guide, source, type Config, type Copy } from './data'
  import Demo from './demo/Demo.svelte'
  import Tour from './tour/Tour.svelte'
  import Icon from './Icon.svelte'
  import Stage from './Stage.svelte'
  import Features from './Features.svelte'

  let { t }: { t: Copy } = $props()
  let n = $derived(t.nav)
  let f = $derived(t.footer)
  let config = $state<Config | null>()
  let mac = $state(false)
  let current = $state('')
  let version = $derived(config?.download_version ? `v${config.download_version}` : '')
  let windows = $derived(config?.download_url === '/api/public/downloads/windows/latest' ? config.download_url : '')
  let nav = $derived([['rules', n.rules], ['self-host', n.selfhost], ['models', n.models], ['app', n.app], ['faq', n.faq]])
  let notice = $state<{ title: string; body: string; href?: string; label?: string; dismissible: boolean }>()
  const releases = source + '/releases'

  async function announce(signal: AbortSignal) {
    const item = await fetchPublic('/api/notice', signal)
    // Version-targeted notices refer to installed clients, not web visitors.
    if (!item?.id || item.minVersion || item.maxVersion || Date.parse(item.startAt) > Date.now() || Date.parse(item.endAt) < Date.now()) return
    const copy = item.translations?.[t.lang] ?? item
    const href = item.linkUrl && new URL(item.linkUrl, location.origin)
    const valid = href && (href.origin === location.origin || href.href === source || href.href.startsWith(source + '/'))
    notice = { title: copy.title || item.title, body: copy.body || item.body,
      href: valid ? href.href : undefined, label: copy.linkLabel || item.linkLabel, dismissible: item.dismissible !== false }
  }

  onMount(() => {
    mac = /Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints < 2
    const controller = new AbortController()
    const timeout = window.setTimeout(() => controller.abort(), 10000)
    fetchPublic('/api/public/config', controller.signal).then(value => config = value).catch(() => config = null)
    void announce(controller.signal).catch(() => { notice = undefined })
    const sections = nav.map(([id]) => document.getElementById(id)!)
    const track = () => {
      current = sections.find(section => {
        const box = section.getBoundingClientRect()
        return box.top <= 96 && box.bottom > 96
      })?.id ?? ''
    }
    window.addEventListener('scroll', track, {passive:true})
    track()
    return () => {
      window.removeEventListener('scroll', track)
      window.clearTimeout(timeout)
      controller.abort()
    }
  })
</script>

{#snippet brand()}
  <a class="brand" href={t.path} aria-label={n.home}><img src="/logo-72.png" width="28" height="28" alt=""/>SayIt</a>
{/snippet}
{#snippet installers()}
  <a href={windows || releases} class={['button large',{primary: !mac}]}><Icon name="windows" size={18}/>{t.hero.cta}</a>
  <a href={releases} class={['button large',{primary: mac}]}><Icon name="apple" size={18}/>{t.hero.ctaMac}</a>
{/snippet}

<a class="skip" href="#main">{t.skip}</a>
<header class="top">
  <div class="wrap navline">
    {@render brand()}
    <nav aria-label={n.label}>
      {#each nav as [id, label]}
        <a href="#{id}" aria-current={current === id ? 'location' : undefined}>{label}</a>
      {/each}
    </nav>
    <div class="actions">
      <a class="language" href={n.switchTo.href} lang={n.switchTo.hreflang} hreflang={n.switchTo.hreflang} title={n.switchTo.title}>{n.switchTo.label}</a>
      <a class="github" href={code} aria-label={n.github}><Icon name="github" size={19}/></a>
      <a class="button primary" href={windows && !mac ? windows : '#download'} aria-label={n.downloadLabel}>
        <span class="platforms"><Icon name="windows" size={14}/><Icon name="apple" size={14}/></span>{n.download}
      </a>
    </div>
  </div>
</header>
{#if notice}
  <aside class="notice wrap">
    <div><strong>{notice.title}</strong> {notice.body} {#if notice.href && notice.label}<a href={notice.href}>{notice.label}</a>{/if}</div>
    {#if notice.dismissible}<button aria-label={t.app.settings.close} onclick={() => notice = undefined}><Icon name="x" /></button>{/if}
  </aside>
{/if}
<main id="main">
  <section class="hero" aria-labelledby="hero-title">
    <div class="wrap pitch">
      <div class="copy">
        <h1 id="hero-title">{#each t.hero.title.split('<br>') as line, i}{#if i}<br/>{/if}{line}{/each}</h1>
        <p class="lead">{t.hero.lead}</p>
        <div class="actions">{@render installers()}</div>
        <p class="alternative">{t.hero.macNote} <span>·</span> <a href="#demo"><Icon name="mic" size={15}/>{t.hero.cta2}</a></p>
        <ul class="checks">{#each t.hero.facts as fact}<li><Icon name="check"/>{fact}</li>{/each}</ul>
      </div>
      <Stage {t}/>
    </div>
  </section>
  <Features {t}/>
  <Tour {t} {version}/>
  <Demo {t} {config}/>
  <section id="faq" class="band" aria-labelledby="faq-title">
    <div class="wrap split">
      <h2 id="faq-title">{t.faq.title}</h2>
      <div>
        {#each t.faq.items as item}
          <details><summary>{item.q}<Icon name="plus" size={18}/></summary><p>{item.a}</p></details>
        {/each}
      </div>
    </div>
  </section>
  <section id="download" class="band tinted center">
    <div class="wrap">
      <h2>{t.closer.title}</h2><p>{t.closer.lead}</p>
      <div class="actions">{@render installers()}<a href={source} class="button large"><Icon name="github" size={18}/>GitHub</a></div>
    </div>
  </section>
</main>
<footer class="wrap">
  <div class="columns">
    <div>{@render brand()}<p>{f.tagline}</p></div>
    <nav aria-label={f.product}>
      <b>{f.product}</b><a href={windows && !mac ? windows : '#download'}>{f.download}</a>
      <a href="{source}/releases">{f.releases}</a><a href="{source}/commits/HEAD/">{f.changelog}</a><a href="#demo">{f.demo}</a>
    </nav>
    <nav aria-label={f.docs}>
      <b>{f.docs}</b><a href="{code}#speech-recognition-setup">{f.asrGuide}</a><a href="{code}#ai-cleanup-setup">{f.aiGuide}</a><a href={guide}>{f.serverGuide}</a>
      <a href="/api/public/config">{t.lang === 'en' ? 'Public configuration' : '公开配置'}</a>
    </nav>
    <nav aria-label={f.community}>
      <b>{f.community}</b><a href="{source}/issues">{f.issues}</a><a href="{source}#contributors">{f.contributing}</a><a href={source}>{t.app.about.github}</a>
    </nav>
  </div>
  <div class="credits">
    <p><a href="{source}/blob/HEAD/LICENSE">{f.license}</a> {f.credits} {version ? f.version.replace('{v}', version) : ''}</p>
    <div><a href="/" lang="en" hreflang="en" aria-current={t.lang === 'en' ? 'page' : undefined}>English</a>
      <a href="/zh/" lang="zh-CN" hreflang="zh-CN" aria-current={t.lang !== 'en' ? 'page' : undefined}>简体中文</a></div>
  </div>
</footer>
