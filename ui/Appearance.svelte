<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {ExternalLink,Info} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import {needsBrightening,visibleOnBlack} from './wave/colors'
  import Switch from './Switch.svelte'
  import Wave from './Wave.svelte'
  type Custom={mode:string;from:string;to:string}
  const themes=[
    {id:'light',label:'light',colors:['#fff','#fff','#18181b','#f4f4f5']},
    {id:'dark',label:'dark',colors:['#202020','#141414','#569bd5','#2a2a2a']},
    {id:'claude',label:'warm',colors:['#faf9f5','#eeede8','#bd4c0a','#eeede8']}
  ]
  const solids=['#f472b6','#a78bfa','#60a5fa','#2dd4bf','#34d399','#a3e635','#fbbf24','#f87171']
  const gradients=[['#a78bfa','#f472b6'],['#60a5fa','#c084fc'],['#22d3ee','#a3e635'],['#2dd4bf','#818cf8'],['#fbbf24','#f472b6'],['#fb923c','#f43f5e']]
  const l=$derived(app.l)
  const p=$derived(app.prefs!)
  const wave=$derived(String(p.overlayWaveTheme??'black-rainbow'))
  const width=$derived(String(p.overlayWidth??'short'))
  const stored=$derived((p.overlayWaveCustom??{mode:'gradient',from:gradients[0][0],to:gradients[0][1]}) as Custom)
  let custom=$derived(stored)
  const solid=$derived(custom.mode==='solid')
  const styles=$derived([
    {id:'black-white',label:'blackWhite',colors:['#e2e8f0','#cbd5e1','#94a3b8']},
    {id:'black-blue',label:'blackBlue',colors:['#22d3ee','#3b82f6','#6366f1']},
    {id:'black-rainbow',label:'blackRainbow',colors:['#4ade80','#facc15','#fb923c','#f87171']},
    {id:'custom',label:'custom',colors:[custom.from,custom.from,solid?custom.from:custom.to,solid?custom.from:custom.to].map(color=>visibleOnBlack(color))}
  ])
  let help=$state(false)
  async function update(patch:Partial<Custom>){
    const next={...custom,...patch}
    custom=next
    if(!await app.save({overlayWaveCustom:next}))custom=stored
  }
  function preview(side:'from'|'to',color:string){custom={...custom,[side]:color}}
</script>
<div class="page-title"><h1>{l('appearance.title')}</h1></div>
<div class="stack">
  <div class="group fields">
    <h2>{l('appearance.appTheme')}</h2>
    <div class="themes">
      {#each themes as theme}
        <button aria-pressed={p.theme===theme.id} onclick={()=>app.save({theme:theme.id})}>
          <span class="swatches">{#each theme.colors as color}<i style:background={color}></i>{/each}</span>{l(`theme.${theme.label}`)}
        </button>
      {/each}
    </div>
  </div>
  <div class="group fields">
    <h2>{l('appearance.overlayStyle')}</h2>
    <div>
      <p class="help">{l('appearance.waveTheme')}</p>
      <div class="waves">
        {#each styles as style}
          <button aria-pressed={wave===style.id} onclick={()=>app.save({overlayWaveTheme:style.id})}>
            {l(`appearance.wave.${style.label}`)}
            <span class="bars">{#each style.colors as color}<i style:background={color}></i>{/each}</span>
          </button>
        {/each}
      </div>
    </div>
    {#if wave==='custom'}
      <div class="custom fields">
        <div class="row">
          <span>{l('appearance.wave.customStyle')}</span>
          <div class="segments" role="group" aria-label={l('appearance.wave.customStyle')}>
            {#each ['solid','gradient'] as mode}<button aria-pressed={mode===custom.mode} onclick={()=>update({mode})}>{l(`appearance.wave.${mode}`)}</button>{/each}
          </div>
        </div>
        <div class="colors">
          {#each (['from','to'] as const) as side}
            {#if !solid||side==='from'}
              {const label=$derived(l(`appearance.wave.${solid?'color':side}`))}
              <div>
                <label class="actions">{label}
                  <input type="color" value={custom[side]} oninput={e=>preview(side,e.currentTarget.value)} onchange={e=>update({[side]:e.currentTarget.value})}/>
                  <input class="hex" aria-label={label+' HEX'} value={custom[side]} maxlength="7" pattern={'#?[a-fA-F0-9]{6}'} onchange={e=>{
                    const hex=e.currentTarget.value.trim().replace(/^#/,'')
                    if(/^[a-f0-9]{6}$/i.test(hex))void update({[side]:'#'+hex})
                    else e.currentTarget.value=custom[side]
                  }}/>
                </label>
                {#if needsBrightening(custom[side])}<small>{l('appearance.wave.brightened')} {visibleOnBlack(custom[side])}</small>{/if}
              </div>
            {/if}
          {/each}
        </div>
        <div class="row presets">
          <span>{l('appearance.wave.presets')}</span>
          <div class="actions">
            {#each solid?solids.map(color=>[color]):gradients as pair}
              <button aria-label={pair.join(' → ')} title={pair.join(' → ')} aria-pressed={custom.from===pair[0]&&(solid||custom.to===pair[1])} style:background={solid?pair[0]:`linear-gradient(120deg,${pair[0]},${pair[1]})`} onclick={()=>update({from:pair[0],to:pair[1]??custom.to})}></button>
            {/each}
          </div>
        </div>
      </div>
    {/if}
    <div class="row">
      <strong>{l('appearance.overlayWidth')}</strong>
      <div class="segments" role="group" aria-label={l('appearance.overlayWidth')}>
        {#each ['long','medium','short'] as size}<button aria-pressed={width===size} onclick={()=>app.save({overlayWidth:size})}>{l(`appearance.width.${size}`)}</button>{/each}
      </div>
    </div>
    <Switch name="overlayShowDuration" label={l('appearance.showDuration')} hint={l('appearance.showDurationDesc')}/>
    <div class="stream">
      <Switch name="streamingDisplayEnabled" label={l('appearance.streaming')}/>
      <small>{l('appearance.streamingDesc')}{l('appearance.streamingShortNote')}<button class="link" onclick={()=>invoke('open_link',{url:'https://console.volcengine.com/speech/new/setting/activate?projectName=default'}).catch(app.error)}>{l('appearance.streamingActivate')}<ExternalLink size={11}/></button>
        <button class="link" aria-expanded={help} title={l('appearance.streamingHelp')+'\n'+l('appearance.streamingSetupNote')} aria-label={l('appearance.streaming')} onclick={()=>help=!help}><Info size={14}/></button>
      </small>
      {#if help}<small class="explanation">{l('appearance.streamingHelp')}<br/>{l('appearance.streamingSetupNote')}</small>{/if}
    </div>
    <div class="preview">
      {#if p.streamingDisplayEnabled}
        <div class="caption"><span>{l('appearance.streamingPreviewLabel')}</span>{l('appearance.streamingPreviewText')}</div>
      {/if}
      <Wave {wave} {custom} {width} locale={p['ui.language']} showTime={p.overlayShowDuration!==false} elapsedMs={3200} level={0.85}/>
      <small>{l('appearance.overlayPreview')}</small>
    </div>
  </div>
</div>
<style>
  .themes,.waves,.colors{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}.themes button,.waves button{background:transparent;justify-content:flex-start;gap:12px;font-size:14px;padding:12px;font-weight:400;text-align:left;white-space:normal}.swatches,.bars{display:flex;gap:4px}.swatches i{width:18px;height:18px;border-radius:50%;border:1px solid #8881}.themes button:hover,.waves button:hover{background:var(--hover)}.themes button[aria-pressed=true],.waves button[aria-pressed=true]{background:color-mix(in srgb,var(--primary) 5%,transparent);border-color:var(--primary);font-weight:500}.waves{grid-template-columns:repeat(4,minmax(0,1fr));gap:8px;margin-top:8px}.waves button{justify-content:space-between;gap:8px;padding:8px 12px;border-radius:6px}.bars{gap:2px}.bars i{width:4px;height:12px;border-radius:2px}.segments{display:flex;padding:3px;gap:2px;background:var(--subtle);border-radius:8px}.segments button{font-size:12px;background:transparent;border:none;min-height:26px;padding:4px 12px;box-shadow:none;color:var(--muted)}.segments button[aria-pressed=true]{background:var(--card);color:var(--text);box-shadow:0 1px 3px #0002}.preview{display:flex;flex-direction:column;align-items:center;gap:12px}.caption{background:#10131c;color:#f8fafc;max-width:min(100%,420px);padding:12px 16px;border-radius:14px;box-shadow:0 5px 16px #0003}.caption span{display:block;font-size:10px;letter-spacing:.18em;color:#94a3b8}.stream small{padding-right:48px}.stream .link{vertical-align:middle;padding:0 2px;min-height:auto;font-size:12px;text-decoration:underline}.explanation{white-space:pre-line;margin-top:8px}.custom{padding:16px;border-radius:8px;background:var(--side)}.colors{grid-template-columns:repeat(auto-fit,minmax(176px,1fr))}.colors input[type=color]{height:32px;width:36px;padding:2px;cursor:pointer}.hex{width:90px;font:12px monospace}.presets,.presets .actions{flex-wrap:wrap}.presets button{width:24px;height:24px;min-height:0;border-radius:50%;padding:0}.presets button[aria-pressed=true]{outline:2px solid var(--primary);outline-offset:2px}@media(max-width:1050px){.waves{grid-template-columns:repeat(2,minmax(0,1fr))}.themes button{flex-wrap:wrap;gap:6px;padding:10px}.swatches i{width:14px;height:14px}}
</style>
