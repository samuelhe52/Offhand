<script lang="ts">
  import { Info } from '@lucide/svelte'
  import { onMount, tick } from 'svelte'

  let {label, text}: {label:string; text:string} = $props()
  const id = $props.id()
  let tip:HTMLSpanElement
  let visible = $state(false)
  let left = $state(0)
  let top = $state(0)

  async function show(event:Event) {
    const anchor = (event.currentTarget as HTMLElement).getBoundingClientRect()
    visible = true
    await tick()
    if (!visible) return
    left = Math.max(12, Math.min(anchor.left - 12, innerWidth - tip.offsetWidth - 12))
    top = anchor.bottom + 6 + tip.offsetHeight <= innerHeight
      ? anchor.bottom + 6 : Math.max(8, anchor.top - 6 - tip.offsetHeight)
  }
  function hide() { visible = false }
  onMount(()=>{
    window.addEventListener('scroll',hide,true)
    return ()=>window.removeEventListener('scroll',hide,true)
  })
</script>

<svelte:window onresize={hide} />
<button type="button" class="icon help-trigger" aria-label={label} aria-describedby={id}
  onmouseenter={show} onfocus={show} onclick={show} onmouseleave={hide} onblur={hide}
  onkeydown={e => {if(e.key==='Escape' && visible){ e.stopPropagation(); hide() }}}>
  <Info size={14}/>
</button>
<span role="tooltip" {id} hidden={!visible} bind:this={tip} style:left="{left}px" style:top="{top}px">{text.replaceAll('**','')}</span>

<style>
  button.help-trigger { min-width:18px; width:18px; min-height:18px; height:18px; padding:1px; color:var(--muted); cursor:help }
  span { position:fixed; pointer-events:none; z-index:20; width:max-content; max-width:min(480px,calc(100vw - 24px)); background:var(--card); color:var(--text); border-radius:8px; border:1px solid var(--border); box-shadow:0 4px 18px #0002; padding:12px; font-size:12px; line-height:1.55; font-weight:400; white-space:pre-line; text-align:left }
</style>
