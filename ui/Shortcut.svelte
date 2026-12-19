<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {onDestroy,tick} from 'svelte'
  import {X} from '@lucide/svelte'
  import {app,keyName} from './desktop.svelte'
  import {shortcutCaptureError} from './shortcutCapture'
  let {label,name,hint='',allowClear=true,value,onchange}:{label:string;name:string;hint?:string;allowClear?:boolean;value?:string;onchange?:(value:string)=>unknown}=$props()
  const t=$derived(app.t)
  const binding=$derived(value??String(app.prefs?.[name]??''))
  let listening=$state(false)
  let codes=$state<string[]>([])
  let target:HTMLButtonElement
  function end(){
    if(!listening)return
    listening=false;codes=[]
    void invoke('shortcut_edit',{paused:false}).catch(app.error)
  }
  async function begin(){
    if(listening){end();return}
    try{await invoke('shortcut_edit',{paused:true});listening=true;await tick();target.focus()}
    catch(error){app.error(error)}
  }
  function store(next:string){
    end()
    const error=shortcutCaptureError(next.split('+'),name==='shortcutPTT',app.health?.os==='macos')
    if(error){app.error(app.l(error));return}
    if(onchange)onchange(next);else void app.save({[name]:next})
  }
  function down(event:KeyboardEvent){
    if(!listening)return
    event.preventDefault();event.stopPropagation()
    if(event.code==='Escape'){end();return}
    if(!event.repeat && event.code && !codes.includes(event.code))codes.push(event.code)
  }
  function up(event:KeyboardEvent){
    if(listening && codes.includes(event.code)) {event.preventDefault();store(codes.join('+'))}
  }
  function mouse(e:MouseEvent){
    const name=({1:'MButton',3:'XButton1',4:'XButton2'} as Record<number,string>)[e.button]
    if(listening&&name){e.preventDefault();store(name)}
  }
  onDestroy(end)
</script>
<svelte:window onblur={end} onmousedown={mouse} onkeydown={down} onkeyup={up}/>
<div class="line">
  <div><strong>{label}</strong>{#if hint}<small>{hint}</small>{/if}</div>
  <div class="actions">
    <button class={{recording:listening}} aria-label={label} bind:this={target} disabled={app.busy} onclick={begin} onblur={end}>
      {listening?(codes.length?keyName(codes.join('+'),t):t('Press keys · Esc cancels','按下按键 · Esc 取消')):keyName(binding,t)}
    </button>
    {#if allowClear&&binding}<button class="icon" aria-label={t('Clear ','清除')+label} disabled={app.busy} onclick={()=>store('')}><X size={14}/></button>{/if}
  </div>
</div>
<style>.recording{color:var(--accent);border-color:currentColor}</style>
