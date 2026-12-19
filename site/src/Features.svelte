<script lang="ts">
  import { guide, source, type Copy } from './data'
  import Icon from './Icon.svelte'
  import Overlay from './Overlay.svelte'

  let { t }: { t: Copy } = $props()
  let host = $derived(t.selfhost)
  let diagram = $derived(host.diagram)
  let modes = $derived(t.modes)
</script>

<section id="cleanup" class="band" aria-labelledby="cleanup-title">
  <div class="wrap">
    <div class="intro center"><h2 id="cleanup-title">{t.cleanup.title}</h2><p>{t.cleanup.lead}</p></div>
    <ol class="examples">
      {#each t.cleanup.examples as example}
        <li>
          <div class="spoken"><small><Icon name="mic" size={13}/>{t.cleanup.said}</small>
            <p>{#each example.said.split(/(~~.*?~~|\{\{.*?\}\})/g) as part}{#if part.startsWith('~~') || part.startsWith('{{')}<del class={{wrong: part.startsWith('{{')}}>{part.slice(2,-2)}</del>{:else}{part}{/if}{/each}</p>
          </div>
          <span class="down"><Icon name="arrow-down"/></span>
          <div class="paper"><small><Icon name="sparkles" size={13}/>{t.cleanup.typed}</small><p>{example.typed}</p></div>
        </li>
      {/each}
    </ol>
    <p class="note center">{t.cleanup.note}</p>
  </div>
</section>
<section id="rules" class="band tinted" aria-labelledby="rules-title">
  <div class="wrap">
    <div class="intro center">
      <h2 id="rules-title">{t.rules.title}</h2><p>{t.rules.lead}</p>
      <ul class="checks">{#each t.rules.facts as fact}<li><Icon name="check"/>{fact}</li>{/each}</ul>
    </div>
    <div class="fan">
      <div class="spoken"><small><Icon name="mic" size={14}/>{t.rules.inputLabel}</small><p>{t.rules.input}</p></div>
      <ol>
        {#each t.rules.cards as card}
          <li class="paper">
            <div><strong>{card.name}</strong> <span class={['tag',{custom: card.kind === 'custom'}]}>{card.kind === 'custom' ? t.rules.custom : t.rules.builtin}</span><small>{card.desc}</small></div>
            <p class={{mono: card.mono}}>{card.output}</p>
          </li>
        {/each}
      </ol>
    </div>
  </div>
</section>
<section id="self-host" class="band" aria-labelledby="host-title">
  <div class="wrap split">
    <div class="intro">
      <h2 id="host-title">{host.title}</h2><p>{host.lead}</p>
      <ul class="points">{#each host.facts as [icon, text]}<li><span><Icon name={icon}/></span>{text}</li>{/each}</ul>
      <div class="actions"><a href={source} class="button"><Icon name="github"/>{host.github}</a><a href={guide}>{host.guide}<Icon name="arrow-right"/></a></div>
    </div>
    <figure>
      <div class="internet"><Icon name="globe"/> {diagram.outside}<span><Icon name="x" size={12}/></span>{diagram.blocked}</div>
      <div class="network">
        <small><Icon name="shield-check"/>{diagram.boundary}</small>
        {#each diagram.people as role, i}
          <div class="paper user" style:grid-row={i + 1}><Icon name="laptop" size={18}/><b>{role}</b><Overlay/></div>
        {/each}
        <svg class="wires" viewBox="0 0 100 300" preserveAspectRatio="none" aria-hidden="true">
          {#each [50,150,250] as y}
            {const path = $derived(`M0,${y} C55,${y} 45,150 100,150`)}
            <path d={path}/><path class="flow" d={path}/>
          {/each}
        </svg>
        <div class="paper server"><Icon name="server" size={20}/><div><b>{diagram.server}</b><small>{diagram.serverSub}</small></div></div>
        <div class="paper model"><Icon name="sparkles"/><div><b>{diagram.llm}</b><small>{diagram.llmSub}</small></div></div>
      </div>
    </figure>
  </div>
</section>
<section id="models" class="band tinted" aria-labelledby="models-title">
  <div class="wrap">
    <div class="intro"><h2 id="models-title">{modes.title}</h2><p>{modes.lead}</p></div>
    <ol class="modes">
      {#each modes.items as mode}
        {const icon = $derived(mode.id === 'local' ? 'cpu' : mode.id)}
        {#snippet route()}
          <span class="wire"></span><div class="node dest"><Icon name={icon} size={18}/>{mode.dest}</div>
        {/snippet}
        <li class="paper">
          <small><Icon name={icon}/>{mode.name}</small>
          <h3>{mode.head}</h3>
          <div class="route">
            <div class={['device',{local: mode.id === 'local'}]}>
              <small><Icon name="laptop" size={13}/>{modes.pc}</small>
              <div class="node"><Icon name="mic" size={18}/>{modes.speak}</div>
              {#if mode.id === 'local'}{@render route()}{/if}
            </div>
            {#if mode.id !== 'local'}{@render route()}{/if}
          </div>
          <p class="privacy"><Icon name="shield-check" size={15}/>{mode.privacy}</p><p>{mode.line}</p>
        </li>
      {/each}
    </ol>
    <div class="providers">
      <p><b>{modes.strip.title}</b> {modes.strip.sub}</p>
      <ul>{#each modes.strip.items as [id, label]}
        <li><span>{#if id === 'plug'}<Icon name="plug" size={24}/>{:else}<img src="/img/logos/{id}.svg" width="24" height="24" alt="" loading="lazy"/>{/if}</span>{label}</li>
      {/each}</ul>
    </div>
  </div>
</section>

<style>
  .examples,.modes { display:grid; grid-template-columns:repeat(3,minmax(0,1fr)); gap:16px }
  .examples { grid-template-rows:auto auto auto; row-gap:0 }
  .examples li { display:grid; grid-template-rows:subgrid; grid-row:span 3 }
  .spoken,.paper { border-radius:16px; padding:16px 20px 18px; font-size:17px; line-height:1.68 }
  .spoken { background:#0b0b0c; color:#f4f4f5; box-shadow:0 18px 36px -24px #09090b88 }
  .paper { background:white; border:1px solid var(--line); box-shadow:var(--panel) }
  small { display:flex; align-items:center; gap:6px; color:var(--faint); font-size:12.5px; font-weight:500 }
  .examples small,.spoken small { margin-bottom:6px }
  .spoken small { color:#aaa }
  del { color:#ff7b72 }
  del.wrong { color:#f5b942 }
  .down { background:white; border:1px solid var(--line); border-radius:50%; width:32px; height:32px; display:grid; place-items:center; justify-self:center; z-index:1; margin:-8px 0; box-shadow:var(--panel) }
  .fan { display:grid; grid-template-columns:1fr 2fr; align-items:center }
  .fan ol { display:grid; gap:12px; padding-left:64px; position:relative }
  .fan li { position:relative; display:grid; grid-template-columns:190px 1fr; gap:14px; align-items:center; font-size:15px }
  .fan :is(ol,li)::before,.fan li::after { content:''; position:absolute; background:#d4d4d8 }
  .fan :is(ol,li)::before { width:33px; height:1px; top:50%; left:-33px }
  .fan ol::before { left:0 }
  .fan li::after { width:1px; left:-33px; top:-8px; bottom:-8px }
  .fan li:first-child::after { top:50% }
  .fan li:last-child::after { bottom:50% }
  .tag { font-size:11px; background:var(--muted); padding:2px 7px; border-radius:99px; white-space:nowrap }
  .custom { background:#dcfce7; color:#166534 }
  .mono { font:14px/1.6 var(--mono) }
  #self-host .intro { margin-bottom:0 }
  .actions { margin-top:28px; gap:20px }
  .actions a,.internet,.network .paper,.privacy { display:flex; align-items:center; gap:10px; font-size:14px; font-weight:500 }
  .internet { justify-content:center; color:var(--sub); gap:8px; margin-bottom:26px }
  .internet span { display:grid; place-items:center; color:#dc2626; width:46px; background:linear-gradient(var(--line),var(--line)) center/100% 1px no-repeat }
  .network { display:grid; position:relative; grid-template-columns:auto minmax(24px,1fr) auto; grid-template-rows:repeat(3,1fr); padding:36px 24px 24px; background:#fafafa; border:1px dashed #a1a1aa; border-radius:20px; align-items:center; row-gap:20px }
  .network > small { position:absolute; top:0; left:50%; transform:translate(-50%,-50%); background:white; padding-inline:10px; color:#166534; white-space:nowrap }
  .network .paper { border-radius:12px; padding:14px }
  .user { grid-column:1 }
  .user b { margin-right:auto }
  .wires { grid-area:1/2/4/3; width:100%; height:100%; fill:none; stroke:#d4d4d8; stroke-width:2 }
  .flow { stroke:#22c55e; stroke-dasharray:5 135; stroke-width:4; animation:travel 2s linear infinite }
  .flow:nth-child(4) { stroke:#eab308; animation-delay:-.8s }
  .flow:last-child { stroke:#fb923c; animation-delay:-1.5s }
  @keyframes travel { to { stroke-dashoffset:-140 } }
  .server { grid-area:2/3; background:var(--ink); color:white }
  .server small { color:#d4d4d8 }
  .model { grid-area:3/3; position:relative }
  .model::before { content:''; position:absolute; bottom:100%; left:50%; height:21px; border-left:1px dashed #bbb }
  .modes li { padding:24px }
  h3 { margin-top:12px; font-size:22px }
  .route,.device { display:flex; align-items:center }
  .route { margin-block:20px; padding-right:8px }
  .device { padding:30px 16px 14px; position:relative; background:#fafafa; border:1px dashed #d4d4d8; border-radius:12px }
  .device small { position:absolute; top:8px; left:12px; font-size:11px }
  .local,.wire { flex:1 }
  .wire { height:2px; background:linear-gradient(to right,#d4d4d8 40%,#16a34a 40% 45%,#d4d4d8 45%) 0/200% 100%; animation:send 2s linear infinite }
  @keyframes send { from { background-position:100% } }
  .node,.providers li { display:grid; gap:6px; justify-items:center; font-size:12px; color:var(--sub) }
  .node :global(svg),.providers span { padding:10px; background:white; box-sizing:content-box; border-radius:10px; border:1px solid var(--line); box-shadow:var(--panel) }
  .dest :global(svg) { color:white; background:var(--ink) }
  .modes p { font-size:14px }
  .modes p:last-child { margin-top:8px; color:var(--sub) }
  .privacy :global(svg) { color:#16a34a }
  .providers { text-align:center; margin-top:40px; color:var(--sub); font-size:15px }
  .providers b { color:var(--ink); margin-right:8px }
  .providers ul { display:flex; flex-wrap:wrap; gap:20px; justify-content:center; margin-top:20px }
  @media(max-width:1080px) {
    .modes,.fan { grid-template-columns:1fr; gap:20px }
    .fan ol { padding-left:33px }
    .fan ol::before { display:none }
    .fan li:first-child::after { top:-22px }
  }
  @media(max-width:760px) {
    .examples { grid-template-columns:1fr; row-gap:28px }
    .examples li { grid-template-rows:auto auto auto; row-gap:0 }
    .fan li { grid-template-columns:1fr; gap:8px }
    .network { padding:24px 10px 12px; row-gap:12px }
    .network .paper { padding:8px; flex-direction:column; font-size:12px; gap:4px; text-align:center }
    .user b { margin:0 }
    .network small { font-size:11px }
    .model::before { height:12px }
  }
</style>
