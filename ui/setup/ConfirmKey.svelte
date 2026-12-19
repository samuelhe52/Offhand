<script lang="ts">
  import {onMount} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {Keyboard, Check} from '@lucide/svelte'
  import {app,keyName} from '../desktop.svelte'
  import {shortcutCaptureError} from '../shortcutCapture'
  let {confirmed=$bindable(false),saving=$bindable(false)}:{confirmed:boolean;saving:boolean}=$props()
  const l=$derived(app.l)
  const mac=$derived(app.health?.os==='macos')
  const binding=$derived(app.prefs!.shortcutHandsFree)
  let down=$state<string[]>([])
  let listening=$state(false)
  let error=$state('')
  const keys=$derived(down.length?down:binding.split('+'))
  const rows=$derived([
    ['ShiftLeft',...'ZXCVBNM'.split('').map(c=>'Key'+c),'Comma','Period','Slash','ShiftRight'],
    mac?['Fn','ControlLeft','AltLeft','MetaLeft','Space','MetaRight','AltRight']:['ControlLeft','MetaLeft','AltLeft','Space','AltRight','ControlRight']
  ])
  const legends=$derived<Record<string,string>>({Control:mac?'⌃':'Ctrl',Meta:mac?'⌘':'Win',Alt:mac?'⌥':'Alt',Space:l('keyName.Space'),Comma:'<',Period:'>',Slash:'?',Fn:'fn'})
  onMount(()=>{
    let active=true
    let sequence=0
    function pause(){
      const token=++sequence
      void invoke('shortcut_edit',{paused:true}).then(()=>{if(token===sequence)listening=active}).catch(app.error)
    }
    function blur(){sequence++;listening=false}
    pause()
    window.addEventListener('focus',pause)
    window.addEventListener('blur',blur)
    return ()=>{
      active=false
      window.removeEventListener('focus',pause)
      window.removeEventListener('blur',blur)
      void invoke('shortcut_edit',{paused:false}).catch(app.error)
    }
  })
  function press(e:KeyboardEvent){
    if(!listening||saving||!e.code)return
    if(!down.length&&(e.code==='Tab'||e.code==='Enter'))return
    e.preventDefault()
    e.stopPropagation()
    if(e.code==='Escape'){down=[];return}
    if(!e.repeat&&!down.includes(e.code)){down.push(e.code);error=''}
  }
  async function release(e:KeyboardEvent){
    if(!down.includes(e.code))return
    const candidate=down.join('+')
    const invalid=shortcutCaptureError(down,false,mac)
    down=[]
    saving=true
    if(invalid)error=l(invalid)
    else if(/^(Key[A-Z]|Digit\d|Arrow\w+)$/.test(candidate))error=l('shortcut.error.plainKeyAlone'+(mac?'Mac':''))
    else if(candidate===binding||await app.save({shortcutHandsFree:candidate}))confirmed=true
    else error=app.problem
    saving=false
  }
</script>
<svelte:window onkeydown={press} onkeyup={release} onblur={()=>down=[]}/>
<div class="center">
  <span class="badgeIcon"><Keyboard size={28}/></span>
  <h2>{l('welcome.hotkeyTitle')}</h2>
  <p class="help">{confirmed?l('welcome.hotkeyConfirmed'):l('welcome.hotkeyPrompt',{key:keyName(binding,app.t)})}</p>
  <span class={{key:true,confirmed,pressed:down.length>0}} aria-live="polite">{#if confirmed&&!down.length}<Check size={20}/>{/if}{keyName(keys.join('+'),app.t)}</span>
  {#if keys.some(key=>rows.some(row=>row.includes(key)))}
    <div class="keyboard">
      <small>{l('welcome.keyPosition')}</small>
      {#each rows as row}
        <div class="strip">
          {#each row as code}
            {const name=$derived(code.replace(/(Left|Right)$/,'').replace(/^Key/,''))}
            <kbd class={{active:keys.includes(code)}} style:flex-grow={code==='Space'?4:code.startsWith('Shift')?1.9:1}>{legends[name]??name}</kbd>
          {/each}
        </div>
      {/each}
    </div>
  {/if}
  {#if error}<small role="alert" class="danger">{error}</small>{/if}
  <small>{l(confirmed?'welcome.changeHint':mac?'welcome.supportedKeysMac':'welcome.supportedKeys')}</small>
</div>
<style>
  .center{text-align:center}
  .badgeIcon,.key{display:inline-flex;align-items:center;justify-content:center;color:var(--primary);background:color-mix(in srgb,var(--primary) 8%,transparent)}
  .badgeIcon{width:56px;height:56px;border-radius:50%;margin-bottom:16px}
  h2{font-size:20px;margin-bottom:8px}
  .key{margin:24px 0;border-radius:12px;border:2px solid color-mix(in srgb,var(--primary) 40%,transparent);font-size:18px;font-weight:bold;padding:16px 32px;gap:8px;transition:.15s}
  .confirmed{color:var(--good);border-color:currentColor;background:color-mix(in srgb,currentColor 10%,transparent)}
  .key.pressed,kbd.active{background:var(--primary);color:var(--on-primary);transform:scale(1.05)}
  .keyboard{padding:12px;background:var(--card);border:1px solid var(--border);border-radius:12px}
  .strip{display:flex;gap:4px;margin:5px auto 0;max-width:380px}
  kbd{flex-basis:0;font-family:inherit;font-weight:500;font-size:11px;line-height:28px;border-radius:5px;background:var(--side);border:1px solid var(--border);box-shadow:0 1px 0 var(--border)}
  .center>small{margin-top:14px}
</style>
