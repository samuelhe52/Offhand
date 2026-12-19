<script lang="ts">
  import { onMount } from 'svelte'
  import type { Copy } from './data'
  import Icon from './Icon.svelte'
  import Overlay from './Overlay.svelte'

  let { t }: { t: Copy } = $props()
  let stage = $derived(t.hero.stage)
  let index = $state(0)
  let tab = $derived(stage.tabs[index])
  let figure: HTMLElement
  let elapsed = $state(-1)
  let restart: () => void
  let listening = $derived(elapsed - 1.08)
  let thinking = $derived(listening >= tab.secs)
  let pasted = $derived(elapsed < 0 || listening >= tab.secs + 1.3)
  let units = $derived(t.lang === 'en' ? tab.said.split(/(?<=\s)/) : tab.said.match(/.{1,3}/gu)!)
  let partial = $derived(units.slice(0, Math.floor(units.length * Math.max(0, listening - .35) / (tab.secs - .8))).join(''))

  onMount(() => {
    const motion = matchMedia('(prefers-reduced-motion: reduce)')
    let interval: number | undefined
    let visible = false
    function sync() {
      clearInterval(interval)
      if (!visible || document.hidden || motion.matches) {
        elapsed = -1
        return
      }
      elapsed = 0
      let started = performance.now()
      interval = window.setInterval(() => {
        const now = performance.now()
        elapsed = (now - started) / 1000
        if (elapsed > tab.secs + 5) {
          index = (index + 1) % stage.tabs.length
          started = now
          elapsed = 0
        }
      }, 90)
    }
    restart = sync
    const observer = new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; sync() })
    observer.observe(figure)
    motion.addEventListener('change', sync)
    document.addEventListener('visibilitychange', sync)
    return () => {
      clearInterval(interval)
      observer.disconnect()
      motion.removeEventListener('change', sync)
      document.removeEventListener('visibilitychange', sync)
    }
  })

  function select(next: number) {
    index = next
    restart()
  }
  function move(e: KeyboardEvent) {
    const count = stage.tabs.length
    const next = { ArrowLeft: (index + count - 1) % count, ArrowRight: (index + 1) % count, Home: 0, End: count - 1 }[e.key]
    if (next === undefined) return
    e.preventDefault()
    select(next)
    document.getElementById('hero-tab-' + next)?.focus()
  }
</script>

<figure bind:this={figure} aria-label={stage.label}>
  <div role="tablist" aria-label={stage.switchLabel}>
    {#each stage.tabs as tool, i}
      <button role="tab" id="hero-tab-{i}" aria-selected={index === i} aria-controls="hero-pane-{i}" tabindex={index === i ? 0 : -1} onclick={() => select(i)} onkeydown={move}>{tool.name}</button>
    {/each}
  </div>
  {#each stage.tabs as tool, i}
    {const typed = $derived(i !== index || pasted ? tool.typed : '')}
    <div class="screen {tool.app}" role="tabpanel" id="hero-pane-{i}" aria-labelledby="hero-tab-{i}" hidden={index !== i}>
      {#if tool.app === 'claude'}
        <div class="bar"><span>{tool.title}</span><Icon name="plus"/><Icon name="chevron-down" size={13}/><small>−　 □　 ×</small></div>
        <div class="terminal">
          <div class="welcome"><strong>✳</strong> Welcome to Claude Code!<br/><span>/help for help, /status for your current setup<br/>cwd: {tool.cwd}</span></div>
          {#each tool.history as [kind, text, note]}
            <p class={kind}>{kind === 'user' ? '>' : '●'} {text}{#if note}<span>⎿　{note}</span>{/if}</p>
          {/each}
          <div class="command">❯ <b class={{paste: !!typed}}>{typed}</b><i></i></div>
          <div class="help">⏵⏵ accept edits on (shift+tab to cycle) <span>? for shortcuts</span></div>
        </div>
      {:else if tool.app === 'codex'}
        <div class="sidebar">
          <strong><img width="16" height="16" src="/img/logos/codex.svg" alt=""/>Codex</strong>
          <p>New thread</p><p>Automations</p><p>Skills</p>
          <small>Threads</small>
          {#each tool.threads ?? [] as project}
            <p><Icon name="folder" size={13}/>{project.name}</p>
            {#each project.items as [name, age]}
              <div class={{active: name === tool.thread}}><span>{name}</span>{age}</div>
            {/each}
          {/each}
          <p><Icon name="settings" size={14}/>Settings</p>
        </div>
        <div class="chat">
          <header>{tool.thread} <small>Open　 Commit</small></header>
          {#each tool.history as [kind, text, note]}
            <p class={kind}>{text}{#if note}<span>{note}</span>{/if}</p>
          {/each}
          <div class="composer">
            <b class={{paste: !!typed}}>{typed || 'Ask Codex anything, @ to add files, / for commands'}</b>
            <small><Icon name="plus"/>GPT-6.1 Sol　 Medium <Icon name="arrow-up"/></small>
          </div>
          <small>Local　 main</small>
        </div>
      {:else}
        <header><img width="17" height="17" src="/img/logos/kiro.svg" alt=""/>{tool.project} — Kiro <small>−　 □　 ×</small></header>
        <div class="editor">
          <div><Icon name="file-text" size={14}/>{tool.file}　×</div>
          {#each tool.doc ?? [] as line, j}<p class={{heading: line.startsWith('#')}}><span>{j + 1}</span>{line}</p>{/each}
        </div>
        <div class="chat">
          <header>{tool.session} <small>Vibe　 Spec</small></header>
          {#each tool.history as [kind, text]}<p class={kind}>{text}</p>{/each}
          <small>{tool.files?.join('　')}</small>
          <div class="composer">
            <b class={{paste: !!typed}}>{typed || 'Ask a question or describe a task...'}</b>
            <small>Autopilot　 Claude Sonnet 5.5 <Icon name="arrow-up"/></small>
          </div>
        </div>
      {/if}
    </div>
  {/each}
  {#if elapsed < 0 || (elapsed >= .7 && !pasted)}
    <div class="floating">
      <Overlay label={t.overlay.live} caption={elapsed < 0 ? tab.said : listening < 0 || thinking ? '' : partial || t.overlay.listening}
        timer="{elapsed < 0 ? tab.secs : Math.floor(listening)}s" preparing={elapsed >= 0 && listening < 0}
        processing={thinking ? t.overlay.processing : ''} animate={elapsed >= 0}/>
    </div>
  {/if}
</figure>

<style>
  figure { position:relative; padding-bottom:150px; min-width:0 }
  [role=tablist] { display:flex; background:var(--muted); padding:3px; gap:2px; border-radius:10px; width:max-content; max-width:100%; margin-bottom:12px }
  button { border-radius:7px; padding:0 14px; height:30px; font-size:13.5px; font-weight:500; color:var(--sub) }
  [aria-selected=true] { background:white; box-shadow:0 1px 3px #0002; color:black }
  .screen { height:392px; border-radius:10px; overflow:hidden; box-shadow:0 0 0 1px #09090b70,0 36px 72px -36px #09090b88,0 14px 28px -18px #09090b44; font:13px/1.45 system-ui,sans-serif }
  .claude { color:#eee; background:#0c0c0c }
  .bar,header,.sidebar p,.sidebar strong,.editor div,.composer small { display:flex; align-items:center; gap:8px }
  .bar { background:#202020; height:40px; padding:8px 16px 0 8px; gap:12px }
  .bar span { background:#0c0c0c; align-self:stretch; border-radius:8px 8px 0 0; padding:7px 12px; width:34%; white-space:nowrap }
  .bar small,header small { margin-left:auto; font-size:12px }
  .terminal { padding:14px 18px; display:flex; flex-direction:column; height:calc(100% - 40px); font:13px/1.42 var(--mono) }
  .welcome { align-self:flex-start; border:1px solid #d77757; border-radius:8px; padding:6px 14px; margin-bottom:14px }
  .welcome strong { color:#d77757 }
  .terminal :is(span,.user) { color:#999 }
  .terminal p { margin-bottom:5px }
  .terminal .user { margin-bottom:10px }
  .terminal p.tool::first-letter { color:#66cf79 }
  .terminal p span,.chat p span { display:block; padding-left:12px }
  .command { margin-top:auto; border-block:1px solid #737373; padding:9px 0 }
  b { font-weight:400; white-space:pre-wrap }
  .paste { animation:flash .65s ease-out }
  @keyframes flash { from { background:#16a34a66 } }
  .help { display:flex; justify-content:space-between; font-size:11px; color:#c7a6ff; margin-top:6px }
  .floating { position:absolute; left:8px; right:8px; bottom:0; display:grid; justify-items:center }
  .codex,.kiro { display:grid; grid-template-columns:28% minmax(0,1fr); box-shadow:0 0 0 1px #0002,var(--window-shadow) }
  .sidebar,.chat { display:flex; flex-direction:column; padding:16px; min-width:0; gap:10px }
  .sidebar { background:#f7f7f8; padding:14px 10px; font-size:12px; gap:7px }
  .sidebar strong,.sidebar p { padding:3px 6px }
  .sidebar small { margin:10px 6px 0; color:var(--faint) }
  .sidebar div { display:flex; gap:4px; padding:4px 8px; border-radius:6px; font-size:11px }
  .sidebar span { flex:1; white-space:nowrap; text-overflow:ellipsis; overflow:hidden }
  .active,.chat .user { background:#eaeaea }
  .sidebar p:last-child,.composer { margin-top:auto }
  header { font-weight:600; margin-bottom:12px }
  .chat .user { align-self:flex-end; padding:8px 14px; border-radius:14px }
  .chat .tool { color:var(--faint); font-size:12px }
  .composer { border:1px solid #ddd; box-shadow:0 3px 12px #0001; border-radius:18px; padding:14px }
  .composer small { margin-top:12px; justify-content:space-between }
  .kiro { background:#17151d; color:#eee; grid-template-columns:42% minmax(0,1fr); grid-template-rows:32px 1fr }
  .kiro > header { grid-column:1/-1; margin:0; padding:0 14px; font-size:12px; background:#292631 }
  .editor { background:#1d1b23; padding:12px; font:12px/1.8 var(--mono); overflow:hidden }
  .editor div { margin-bottom:16px }
  .editor p { display:flex; white-space:nowrap }
  .editor span { color:#888; margin-right:10px }
  .heading,.kiro small { color:#c4a2ff }
  .kiro .user,.kiro .composer { background:#2c2936; border-color:#8568bd }
  @media(max-width:760px) {
    .screen { height:420px }
    .terminal { font-size:12px; padding:12px }
    .sidebar,.editor,.help span { display:none }
    .codex,.kiro { grid-template-columns:minmax(0,1fr) }
    .bar span { width:auto }
    button { padding-inline:10px }
  }
  @media(max-width:480px) { .welcome span { display:none } .terminal { font-size:11px } }
</style>
