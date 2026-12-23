<script lang="ts">
  import {invoke} from '@tauri-apps/api/core'
  import {ChevronDown, CircleAlert, CircleCheck, Download, FileArchive, Image as ImageIcon, RefreshCw} from '@lucide/svelte'
  import {app} from '../desktop.svelte'
  import {accept,addPictures,countLimit,frame,type Picture} from './screenshots'

  type Summary={
    generatedAt:string; systemInfo:{platform:string;appVersion:string}; filesScanned:number
    totalTimelineEntries:number; summary:{errors:number;warnings:number}; rangeStart:string|null;rangeEnd:string|null
    settings:{workMode:string;aiEnabled:boolean;aiMinDurationSec:number;micNoiseSuppression:boolean;pasteMethod:string;protectClipboard:boolean;showTranscriptOnFailure:boolean}
  }
  const issues=[['insert_failed','insertFailed'],['no_text','noText'],['wrong_text','wrongText'],['shortcut_dead','shortcutDead'],['overlay','overlay'],['ai_result','aiResult'],['crash','crash'],['other','other']]
  const ranges={within_1h:'withinHour',today:'today',older:'older'}
  const t=$derived(app.t), l=$derived(app.l)
  const tr=(key:string,params?:Record<string,string|number>)=>l(`diagnosticsReport.${key}`,params)
  let issue=$state(''), description=$state(''), occurrence=$state<keyof typeof ranges>('today')
  let pictures=$state.raw<Picture[]>([]), pictureError=$state(''), validating=$state(false)
  let picker=$state<HTMLInputElement>()!
  let expanded=$state(false), contents=$state(false)
  let summary=$state.raw<Summary>(), pending=$state(false), refresh=$state(0)
  let packing=$state(false), saved=$state(false), error=$state('')
  const busy=$derived(packing||validating)
  const more=$derived(expanded||issue==='other')
  const when=$derived(tr(ranges[occurrence]))
  const blocker=$derived(!issue?tr('issueTypeRequired'):issue==='other'&&!description.trim()?tr('descriptionRequired'):'')
  const summaryText=$derived(summary?tr('summaryValue',{events:summary.totalTimelineEntries,errors:summary.summary.errors,warnings:summary.summary.warnings}):tr(pending?'loading':'unavailable'))
  const details=$derived.by(()=>{
    if(!summary)return []
    const s=summary.settings, flag=(enabled:boolean)=>enabled?t('On','开启'):t('Off','关闭')
    return [
      [tr('appVersion'),summary.systemInfo.appVersion], [tr('platform'),summary.systemInfo.platform], [tr('time'),summary.generatedAt],
      [tr('range'),when], [tr('filesScanned'),tr('fileCount',{count:summary.filesScanned})],
      [tr('rangeStart'),summary.rangeStart||tr('none')], [tr('rangeEnd'),summary.rangeEnd||tr('none')],
      [tr('imageCount'),tr('images',{count:pictures.length})], [tr('summary'),summaryText],
      [l('diagnostics.health.workMode'),l(`diagnostics.mode.${s.workMode==='cloud_api'?'cloud':s.workMode}`)],
      [l('diagnostics.health.ai'),flag(s.aiEnabled)], [t('Minimum speech','最短说话时长'),`${s.aiMinDurationSec} s`],
      [t('Noise suppression','降噪'),flag(s.micNoiseSuppression)],
      [l('settings.prefs.pasteMethod'),l(`settings.prefs.pasteMethod.${s.pasteMethod}`)],
      [l('settings.prefs.protectClipboard'),flag(s.protectClipboard)],
      [l('settings.prefs.showTranscriptOnFailure'),flag(s.showTranscriptOnFailure)]
    ]
  })
  $effect(()=>{
    const range=occurrence
    void refresh
    let active=true
    pending=true;summary=undefined
    void invoke<Summary>('diagnostic_preview',{occurrence:range}).then(result=>{if(active)summary=result})
      .catch(()=>{if(active)summary=undefined}).finally(()=>{if(active)pending=false})
    return ()=>{active=false}
  })
  function clearStatus(){error='';saved=false}
  function reset(){clearStatus();issue='';description='';pictures=[];pictureError=''}
  async function select(input:HTMLInputElement){
    const files=Array.from(input.files??[])
    input.value=''
    if(!files.length)return
    clearStatus();validating=true;pictureError=''
    try{pictures=await addPictures(pictures,files)}
    catch(e){pictureError=String(e)}finally{validating=false}
  }
  function remove(index:number){
    pictures=pictures.filter((_,i)=>index!==i)
    pictureError='';clearStatus()
  }
  function failure(e:unknown){
    const code=String(e)
    if(code==='Invalid screenshot')return tr('imageValidationFailed')
    if(code==='ZIP extension required')return t('Choose a file ending in .zip.','请使用 .zip 文件扩展名。')
    return t('Could not save diagnostics. Check the destination and try again.','保存诊断包失败，请检查目标位置后重试。')
  }
  async function submit(){
    if(busy||blocker||pictureError)return
    clearStatus();packing=true
    try{
      const body=await frame({issueType:issue,description:description.trim(),occurrence},pictures)
      if(!await invoke<boolean>('diagnostic_report',body))return
      reset();saved=true
    }catch(e){error=failure(e)}finally{packing=false}
  }
</script>

<div>
  <section class="group report">
    <div class="row heading">
      <div><h2>{tr('title')}</h2><p class="help">{tr('desc')}</p></div>
      <button onclick={()=>refresh++} disabled={pending||busy}><RefreshCw size={14} class={pending?'turn':''}/>{tr('refresh')}</button>
    </div>
    <fieldset disabled={busy}>
      <legend>{tr('issueType')}<span class="danger"> *</span></legend>
      <div class="actions chips">
        {#each issues as [value,label]}
          <button aria-pressed={issue===value} onclick={()=>{clearStatus();issue=issue===value?'':value}}>{tr(`issue.${label}`)}</button>
        {/each}
      </div>
    </fieldset>
    <button class="quiet fold" aria-expanded={more} disabled={busy||issue==='other'} onclick={()=>expanded=!expanded}>
      <span>{tr('moreOptions')}</span><small class="truncate">{when}{pictures.length?tr('moreImagesSuffix',{count:pictures.length}):''}</small><ChevronDown size={16}/>
    </button>
    {#if more}
      <fieldset disabled={busy}>
        <legend>{tr('when')}</legend>
        <div class="inline choices">
          {#each Object.entries(ranges) as [value,key]}
            <label><input type="radio" name="report-range" {value} bind:group={occurrence} onchange={clearStatus}/>{tr(key)}</label>
          {/each}
        </div>
      </fieldset>
      <label>{tr('description')} <span class="muted">{tr(issue==='other'?'required':'optional')}</span>
        <textarea disabled={busy} required={issue==='other'} bind:value={description} rows="2" maxlength="8000" placeholder={tr('descriptionPlaceholder')} oninput={clearStatus}></textarea>
      </label>
      <div>
        <div class="row"><strong>{tr('screenshots')}</strong><small>{tr('imageLimits',{count:countLimit})}</small></div>
        {#if pictures.length}
          <div class="pictures">
            {#each pictures as pic,i (pic)}
              <div><img src={pic.preview} alt={pic.file.name}/><button disabled={busy} onclick={()=>remove(i)} aria-label={`${tr('delete')} ${pic.file.name}`}>{tr('delete')}</button><small class="truncate">{pic.file.name}</small></div>
            {/each}
          </div>
        {/if}
        {#if pictures.length<countLimit}
          <input type="file" hidden {accept} multiple bind:this={picker} onchange={e=>select(e.currentTarget)}/>
          <button class="choose" disabled={busy} onclick={()=>picker.click()}><ImageIcon size={16}/>{validating?l('common.checking'):tr('upload')}</button>
        {/if}
      </div>
    {/if}
    <div class="contents">
      <button class="quiet fold" aria-expanded={contents} onclick={()=>contents=!contents}><FileArchive size={16}/><span>{tr('contents')}</span><small class="truncate" title={summaryText}>{summaryText}</small><ChevronDown size={16}/></button>
      {#if contents}
        {#if summary}
          <dl>{#each details as [title,value]}<div><dt>{title}</dt><dd>{value}</dd></div>{/each}</dl>
        {:else}<p class="help">{summaryText}</p>{/if}
      {/if}
    </div>
    {#if error||pictureError}
      <div role="alert" class="actions alert danger"><CircleAlert size={16}/><span>{pictureError||error}</span>
        {#if pictureError}<button class="quiet" onclick={()=>pictureError=''}>{l('common.close')}</button>{/if}
      </div>
    {/if}
    {#if saved}
      <div role="status" class="actions alert good"><CircleCheck size={16}/><div><strong>{tr('saved')}</strong><small>{tr('sendToSupport')}</small></div></div>
    {/if}
    <div class="actions end buttons">
      <button disabled={busy} onclick={reset}>{tr('clear')}</button>
      <span title={blocker}><button class="primary" disabled={busy||!!blocker||!!pictureError} onclick={submit}><Download size={16}/>{tr(packing?'packing':'download')}</button></span>
    </div>
  </section>
  <small class="validation">{tr('validationStatus',{status:pictureError||tr('validationPassed'),limit:5})}</small>
</div>

<style>
  .report{display:grid;grid-template-columns:minmax(0,1fr);gap:20px}.heading{align-items:flex-start;gap:16px}.heading p{margin-top:4px}
  fieldset{margin:0;padding:0;min-width:0;border:0}legend{padding:0;margin-bottom:8px;font-weight:500}.chips,.choices,.buttons{flex-wrap:wrap}.chips button{min-height:26px;border-radius:99px;font-size:12px;padding:4px 10px;color:var(--muted)}.chips button[aria-pressed=true]{color:var(--bg);background:var(--text);border-color:var(--text)}
  button.fold{width:100%;padding:0;min-height:20px;justify-content:flex-start;gap:8px;text-align:left;font-size:14px;font-weight:500}button.fold:disabled{cursor:default;opacity:1}.fold span{flex-shrink:0;max-width:70%}.fold small{margin:0 0 0 auto}.fold[aria-expanded=false] :global(svg:last-child){transform:rotate(-90deg)}
  .choices{gap:16px}.choices label{display:flex;align-items:center;gap:8px;font-weight:400;cursor:pointer}input[type=radio]{margin:0;width:16px;height:16px;accent-color:var(--text)}label span{font-size:12px;font-weight:400}textarea{margin-top:8px;min-height:56px;max-height:240px;width:100%}
  .pictures{margin:8px 0 12px;display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:12px}.pictures>div{position:relative;overflow:hidden;border-radius:6px;border:1px solid var(--border);background:var(--subtle)}img{width:100%;aspect-ratio:1;display:block}.pictures small{padding:8px}.pictures button{position:absolute;right:6px;top:6px;opacity:0;min-height:24px;padding:2px 8px;font-size:12px;border:0;border-radius:14px;background:#000a;color:white}.pictures>div:hover button,.pictures button:focus-visible{opacity:1}
  .choose{width:100%;padding:12px 16px;background:var(--subtle);border-style:dashed;justify-content:flex-start;margin-top:8px;color:var(--muted);font-size:14px}.contents{border-radius:6px;background:var(--subtle);padding:16px;border:1px solid var(--border)}dl{margin:12px 0 0;border-radius:6px;border:1px solid var(--border);background:var(--card);padding:16px}dl div{display:flex;justify-content:space-between;gap:16px}dl div+div{border-top:1px solid var(--border);padding-top:8px;margin-top:8px}dt{color:var(--muted)}dd{margin:0;max-width:65%;text-align:right;overflow-wrap:anywhere}
  .alert{align-items:flex-start;padding:12px;border-radius:6px;overflow-wrap:anywhere}.alert{background:color-mix(in srgb,currentColor 9%,transparent);user-select:text;-webkit-user-select:text}.alert small{color:inherit}.alert button{margin-left:auto;padding:0 6px;min-height:20px}.alert :global(svg){margin-top:2px}.validation{margin-top:16px;overflow-wrap:anywhere}
  .heading :global(.turn){animation:turn 1s linear infinite}@keyframes turn{to{transform:rotate(360deg)}}
</style>
