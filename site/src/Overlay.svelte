<script lang="ts">
  let { timer = '3s', bars, count = 12, wave = 'rainbow', urgent = false, animate = false,
    caption = '', label = '', preparing = false, processing = '' }:
    { timer?: string; bars?: number[]; count?: number; wave?: string; urgent?: boolean; animate?: boolean;
      caption?: string; label?: string; preparing?: boolean; processing?: string } = $props()
  const shape = [12, 16, 11, 17, 14, 16, 18, 13, 16, 11, 15, 12]
</script>

<div class="overlay" aria-hidden="true">
  {#if caption}
    <div class="speech"><small>{label}</small><div><span>{caption}</span></div></div>
  {/if}
  <div class={['pill',{urgent}]} data-wave={wave}>
    {#if preparing}
      <span class="dots">•••</span>
    {:else if processing}
      <span class="progress"></span>{processing}
    {:else}
      <span class={['bars',{animate}]}>
        {#each Array(count) as _, i}
          {const amount = $derived(i / (count - 1))}
          {const height = $derived(bars ? bars[i] ?? 3 : shape[i % 12])}
          <i style:height="{height}px" style:opacity={.7 + height / 60}
            style:animation-delay="{-i * .14}s" style:--color="hsl({140 - amount * 110} 95% {64 - Math.abs(amount - .5) * 12}%)"></i>
        {/each}
      </span>
      {#if timer}<strong>{timer}</strong>{/if}
    {/if}
  </div>
</div>

<style>
  .overlay { display:grid; justify-items:center; gap:10px; pointer-events:none; width:max-content; max-width:100% }
  .pill,.speech { background:#0b0b0c; color:white; border:1px solid #ffffff1a }
  .speech { padding:10px 16px; border-radius:16px; position:relative; max-width:min(440px,100%); font:14px/20px system-ui; text-align:left }
  .speech small { color:#aaa; font-size:10px; letter-spacing:.18em }
  .speech div { display:flex; align-items:end; max-height:60px; overflow:hidden }
  .speech span::after { content:''; border-right:2px solid #fafafa; margin-left:2px }
  .speech::after { content:''; position:absolute; top:100%; left:50%; margin-left:-7px; border:7px solid transparent; border-top-color:#0b0b0c }
  .pill,.bars { display:flex; align-items:center; gap:2px }
  .pill { border-radius:99px; height:36px; padding-inline:14px; gap:10px; font:500 13px system-ui; white-space:nowrap }
  strong { color:#fef08a; font-weight:500; font-variant-numeric:tabular-nums }
  i { display:block; width:2.5px; border-radius:4px; background:var(--color); transition:height 50ms }
  [data-wave=white] i { background:#f1f5f9 }
  [data-wave=blue] i { background:#7dd3fc }
  [data-wave=white] strong { color:white }
  [data-wave=blue] strong { color:#bae6fd }
  .urgent strong { color:#fb923c; animation:pulse .6s infinite alternate }
  .dots { color:#aaa; letter-spacing:2px; animation:pulse .45s infinite alternate }
  .animate i { animation:speak .53s ease-in-out infinite alternate }
  .progress { background:#333; height:4px; width:48px; border-radius:4px; overflow:hidden }
  .progress::before { content:''; display:block; background:#ddd; width:100%; height:100%; animation:advance 1.3s ease-out }
  @keyframes speak { 0%,65% { transform:scaleY(.38) } 25%,100% { transform:scaleY(1) } }
  @keyframes pulse { to { opacity:.5 } }
  @keyframes advance { from { transform:translateX(-100%) } }
</style>
