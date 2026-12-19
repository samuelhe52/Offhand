<script lang="ts">
  import {app, duration} from '../desktop.svelte'
  import type {Playback} from './playback.svelte'

  let {player}: {player: Playback} = $props()
  const percent = $derived(player.duration > 0 ? Math.min(100, 100 * player.position / player.duration) : 0)
</script>

<div class="progress">
  <span>{duration(player.position)} / {duration(player.duration)}</span>
  <div class="track" style:--progress="{percent}%">
    <input type="range" aria-label={app.t('Recording position', '播放进度')} min="0" max={Math.max(0.1, player.duration)} step="0.1"
      value={player.position} oninput={event => player.seek(event.currentTarget.valueAsNumber)} />
  </div>
  <div class="rates" role="group" aria-label={app.t('Playback speed', '播放速度')}>
    {#each [0.75, 1, 1.5, 2, 2.5] as speed}
      <button class="quiet" aria-pressed={speed === player.rate} onclick={() => player.speed(speed)}>{speed}x</button>
    {/each}
  </div>
</div>

<style>
  .progress {display:flex; flex:1; min-width:0; align-items:center; gap:8px; font-size:11px; line-height:16px; color:var(--muted); font-variant-numeric:tabular-nums}
  .track {position:relative; flex:1; height:16px; min-width:40px; background:linear-gradient(to right,var(--text) var(--progress), var(--border) var(--progress)) center/100% 1px no-repeat}
  .track:after {content:''; position:absolute; top:50%; left:var(--progress); width:6px; height:6px; border-radius:50%; border:1px solid var(--text); background:var(--card); transform:translate(-50%,-50%); pointer-events:none}
  .track:focus-within {outline:2px solid var(--accent); border-radius:4px}
  .track input {position:absolute; inset:0; margin:0; padding:0; width:100%; height:100%; opacity:0; cursor:pointer}
  .rates {display:flex; gap:2px}
  .rates button {border:0; padding:2px 6px; border-radius:4px; min-height:20px; font-size:11px; line-height:16px}
  .rates button[aria-pressed=true] {background:var(--text); color:var(--bg)}
</style>
