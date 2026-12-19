import { app, type PromptPreset, type AppPromptRule } from '../desktop.svelte'

export type PromptLanguage = 'en'|'zh-CN'
export type Preset = PromptPreset
export type Choice = Preset & {modified?:boolean; updateAvailable?:boolean}

// Preserve the legacy UTF-16 FNV fingerprint used for the built-in update badge.
export function baseHash(text:string) {
  let value = 2166136261
  for(let i=0; i<text.length; i++) value = Math.imul(value ^ text.charCodeAt(i),16777619)
  return (value >>> 0).toString(36)
}

export function languageOf(preset:Preset):PromptLanguage {
  // Pre-localization overrides always contained a Chinese prompt.
  return preset.builtinPromptLanguage === 'en' ? 'en' : 'zh-CN'
}

export function choices(definitions:Preset[], saved:Preset[], language:PromptLanguage):Choice[] {
  const ids = new Set(definitions.map(p=>p.id))
  const result:Choice[] = definitions.map(definition=>{
    const override = saved.find(p=>p.id===definition.id && languageOf(p)===language && p.systemPrompt!==definition.systemPrompt)
    return {
      ...definition, builtin:true, builtinPromptLanguage:language,
      systemPrompt:override?.systemPrompt ?? definition.systemPrompt,
      modified:!!override,
      updateAvailable:!!override?.builtinPromptBaseHash && override.builtinPromptBaseHash!==baseHash(definition.systemPrompt)
    }
  })
  for(const preset of saved) if(!ids.has(preset.id)) result.push(preset)
  return result
}

export function presetName(preset:Preset) {
  return preset.builtin ? app.l(`builtinPreset.${preset.id}`) : preset.name
}

export function ruleName(rule:AppPromptRule) {
  if(!rule.builtin) return rule.name
  const key = rule.appId==='notepad' && app.health?.os==='macos' ? 'notepadMac' : rule.appId
  return app.l(`builtinApp.${key}`)
}

export function orderedRules(saved:AppPromptRule[]|undefined, defaults:AppPromptRule[]) {
  if(!saved) return defaults
  const missing = new Map(defaults.map(r=>[r.id,r]))
  const seen = new Set<string>()
  const result:AppPromptRule[] = []
  for(const rule of saved) {
    if(!rule.id || seen.has(rule.id)) continue
    const original = missing.get(rule.id)
    seen.add(rule.id)
    missing.delete(rule.id)
    result.push({
      ...original, ...rule, builtin:!!original,
      matcher:rule.matcher ?? original?.matcher ?? {processNames:[]},
      enabled:rule.enabled ?? original?.enabled ?? false,
      promptAppend:rule.promptAppend ?? original?.promptAppend ?? ''
    })
  }
  // The array order, not the obsolete priority property, determines the first match.
  return result.concat([...missing.values()])
}
