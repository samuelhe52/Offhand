<script lang="ts">
  import { GripVertical } from '@lucide/svelte'
  import { tick } from 'svelte'
  import { app } from '../desktop.svelte'

  let {label, index, count, move}: {
    label:string; index:number; count:number; move:(from:number,to:number)=>Promise<unknown>
  } = $props()

  let handle:HTMLButtonElement
  let rows:HTMLElement[] = []
  let target = $state(-1)
  let saving = $state(false)
  function start(e:PointerEvent) {
    if(e.button !== 0 || !e.isPrimary || saving) return
    const list = handle.closest('[data-order]')!.parentElement!
    rows = Array.from(list.querySelectorAll<HTMLElement>(':scope > [data-order]'))
    handle.setPointerCapture(e.pointerId)
    target = index
  }
  function drag(e:PointerEvent) {
    if(target<0 || !handle.hasPointerCapture(e.pointerId)) return
    let next = index
    for(let i=0;i<rows.length;i++) {
      const rect = rows[i].getBoundingClientRect()
      if(i < index && e.clientY < rect.top + rect.height / 2) { next = i; break }
      if(i > index && e.clientY > rect.top + rect.height / 2) next = i
    }
    if(target !== next) {
      rows[target]?.removeAttribute('data-insert')
      if(next !== index) rows[next].dataset.insert = next > index ? 'below' : 'above'
      target = next
    }
  }
  function cancel() {
    rows[target]?.removeAttribute('data-insert')
    rows = []
    target = -1
  }
  async function place(to:number) {
    cancel()
    if(saving || to < 0 || to >= count || to === index) return
    saving = true
    try {
      await move(index,to)
      await tick()
      handle?.focus({preventScroll:true})
      handle?.scrollIntoView({block:'nearest'})
    } finally { saving = false }
  }
  function key(e:KeyboardEvent) {
    if(e.key==='Escape') { cancel(); return }
    if(e.key!=='ArrowUp' && e.key!=='ArrowDown') return
    e.preventDefault()
    void place(index+(e.key==='ArrowDown'?1:-1))
  }
</script>

<button type="button" class="icon grip" aria-label={app.l('ui.sortableAria',{label})} title={app.l('ui.sortableAria',{label})}
  bind:this={handle} onkeydown={key} onpointerdown={start} onpointermove={drag}
  onpointerup={e=>{if(handle.hasPointerCapture(e.pointerId)) void place(target)}} onlostpointercapture={cancel} onpointercancel={cancel}>
  <GripVertical size={15}/>
</button>

<style>
  button.grip { flex:none; min-width:22px; width:22px; height:28px; min-height:28px; padding:2px; color:var(--muted); touch-action:none; cursor:grab }
  button.grip:active { cursor:grabbing }
  :global([data-insert='above']) { box-shadow:0 -3px var(--accent) !important }
  :global([data-insert='below']) { box-shadow:0 3px var(--accent) !important }
</style>
