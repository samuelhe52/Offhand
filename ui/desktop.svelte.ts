import { invoke } from '@tauri-apps/api/core'
import { listen, type UnlistenFn } from '@tauri-apps/api/event'
import { chinese, localize } from './strings'
import type { Model as RemoteModel, AiService, Profile, AiProfile } from './routes'
import type { Model, Preferences, Recording, Totals, View } from './contracts'

export type { Model, Preferences, Recording, Totals, View }

export type PromptPreset = {id:string;name:string;systemPrompt:string;builtin?:boolean;builtinPromptLanguage?:'en'|'zh-CN';builtinPromptBaseHash?:string;builtinPromptModified?:boolean;builtinPromptUpdateAvailable?:boolean}
export type AppPromptRule = {id:string;appId:string;name:string;enabled:boolean;builtin?:boolean;presetId?:string;promptAppend:string;matcher:{processNames:string[];windowTitleIncludes?:string[];windowClasses?:string[];automationIds?:string[]}}
export type WordGroup = {id:string;name:string;words:string[]}
type Localized<T> = Record<'en'|'zh-CN',T>
type Library = {presets:Localized<PromptPreset[]>;rules:AppPromptRule[];groups:WordGroup[];selection:Localized<string>;translate:Localized<string>;ask:Localized<string>}
type Catalog = {asr:RemoteModel[];ai:AiService[]}
export type Progress = {id:string;bytes:number;total:number}
export type Health = {permission:boolean;controlSettings:'accessibility'|'deviceControl'|'protectionOverride';keys:boolean;keyError:string;loaded:string|null;os:'macos'|'windows';version:string;microphone:'authorized'|'denied'|'restricted'|'not_determined';secureInput:boolean;translocated:boolean;previousApp:boolean}
export type Mic = {id:string;name:string;default:boolean}
export type Language = (english:string,chinese:string)=>string
export function translator(locale?:string):Language {
  const useChinese = chinese(locale)
  return (en,zh)=>useChinese ? zh : en
}
export function duration(seconds:number) {
  const s=Math.floor(seconds)
  return `${Math.floor(s / 60)}:${String(s%60).padStart(2,'0')}`
}
export function keyName(shortcut:string, t:Language) {
  const l=localize(t('en','zh-CN'))
  const mac=navigator.platform.includes('Mac')
  const names:Record<string,string>={Meta:mac?'⌘':'Win',Shift:mac?'⇧':'Shift',Control:mac?'⌃':'Ctrl',Alt:mac?'⌥':'Alt'}
  return shortcut.split('+').map(token=>{
    for(const key of mac?[`keyName.mac.${token}`,`keyName.${token}`]:[`keyName.${token}`]){
      if(l(key)!==key)return l(key)
    }
    return names[token]??token.replace(/^(Key|Digit)/,'')
  }).join(' + ') || l('shortcut.notSet')
}

class Desktop {
  prefs = $state<Preferences>()
  health = $state<Health>()
  models = $state<Model[]>([])
  mics = $state<Mic[]>([])
  session = $state<View>()
  recent = $state<Recording[]>([])
  historyVersion = $state(0)
  historyReplacement = $state(0)
  page = $state('home')
  sheet = $state('')
  library = $state.raw<Library>()!
  catalog = $state.raw<Catalog>()!
  totals = $state.raw<Totals>()!
  l = $derived(localize(this.prefs?.['ui.language']))
  ai = $derived((this.prefs?.['cloudAi.profiles'] as AiProfile[]|undefined)?.find(row=>row.id===this.prefs?.['cloudAi.activeProfileId']))
  asr = $derived((this.prefs?.['cloudAsr.profiles'] as Profile[]|undefined)?.find(row=>row.id===this.prefs?.['cloudAsr.activeProfileId']))
  preset = $derived.by(()=>{
    const key=this.prefs?.activePresetId||'clean'
    if(this.library?.presets.en.some(p=>p.id===key))return this.l(`builtinPreset.${key}`)
    return (this.prefs?.promptPresets as PromptPreset[]|undefined)?.find(p=>p.id===key)?.name ?? this.l('titleBar.defaultPreset')
  })
  progress = $state<Progress>()
  problem = $state('')
  note = $state('')
  loading = $state(true)
  t = $derived(translator(this.prefs?.['ui.language']))
  selected = $derived(this.models.find(m=>m.id===this.prefs?.['localAsr.modelId']))
  busy = $derived(['preparing','recording','processing','grace','inserting'].includes(this.session?.phase ?? ''))
  private off:UnlistenFn[]=[]
  private noticeTimer?:number
  error = (error:unknown) => {this.problem=String(error)}
  inform(text:string) {
    clearTimeout(this.noticeTimer); this.note=text
    this.noticeTimer=window.setTimeout(()=>this.note='',3500)
  }
  async load() {
    this.close()
    this.loading=true; this.problem=''
    try {
      this.off.push(...await Promise.all([
        listen<View>('session',e=>{this.session=e.payload}),
        listen<'general'|'about'>('open-sheet',e=>this.sheet=e.payload),
        listen('preferences-changed',()=>void this.readPrefs().catch(this.error)),
        listen<{replaced:boolean}|null>('history-changed',e=>{
          if(e.payload?.replaced)this.historyReplacement++
          void this.refreshHistory().catch(this.error)
        }),
        listen<Progress>('download',e=>{this.progress=e.payload}),
        listen<string>('storage-error',e=>this.error(e.payload)),
      ]))
      await Promise.all([this.readPrefs(),this.refreshHealth(),this.weights(),this.refreshHistory(),
        invoke<Library>('library').then(data=>this.library=data),
        invoke<Catalog>('catalog').then(data=>this.catalog=data),
        invoke<View>('session').then(view=>this.session??=view)])
      await this.devices().catch(this.error)
    } catch (e) { this.error(e) } finally {this.loading=false}
  }
  close() {this.off.splice(0).forEach(fn=>fn());clearTimeout(this.noticeTimer)}
  async readPrefs(){this.prefs=await invoke<Preferences>('preferences')}
  async save(patch:Partial<Preferences>) {
    try {this.prefs=await invoke<Preferences>('configure',{patch});this.problem='';return true}
    catch(error){this.error(error);return false}
  }
  /** Saves a changed select. If that fails, it shows the saved choice again. */
  async choose(input:HTMLSelectElement,key:string,fallback='') {
    if(!await this.save({[key]:input.value}))input.value=String(this.prefs?.[key]??fallback)
  }
  async refreshHealth(prompt=false,reconnect=false){this.health=await invoke<Health>('health',{prompt,reconnect})}
  async refreshHistory(){
    const [recent,totals]=await Promise.all([invoke<Recording[]>('query_history',{limit:5,offset:0}),invoke<Totals>('statistics')])
    this.recent=recent;this.totals=totals;this.historyVersion++
  }
  async devices(){this.mics=await invoke<Mic[]>('devices')}
  async weights(){this.models=await invoke<Model[]>('weights')}
  async model(action:string,id:string){
    if(action==='download')this.progress={id,bytes:0,total:this.models.find(m=>m.id===id)?.bytes??1}
    try {
      await invoke('model',{action,id});this.problem=''
    } catch(e) {if(String(e)!=='Download paused')this.error(e)}
    finally {
      if(action==='download')this.progress=undefined
      await Promise.all([this.weights(),this.refreshHealth()]).catch(this.error)
    }
  }
  async command(action:string){await invoke('command',{action}).catch(this.error)}
  async copy(text:string){
    try{await invoke('copy_text',{text});this.inform(this.t('Copied','已复制'))}
    catch(e){this.error(e)}
  }
}
export const app=new Desktop()
