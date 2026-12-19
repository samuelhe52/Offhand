import type { WordGroup } from '../desktop.svelte'

export const limit = 1000
export type Category = WordGroup & {active:boolean; defaults?:string[]}
export type WordMap = Record<string,string[]>

export function unique(words:string[]) {
  return [...new Set(words.map(word=>String(word).trim()).filter(Boolean))]
}
export function parse(text:string) {
  return unique(text.split(/[，,\r\n]/))
}
export function builtInWords(defaults:string[], saved?:string[], extra?:string[]) {
  if(!saved && !extra) return defaults
  // Old snapshots include defaults removed since then. Only the separate extras
  // list identifies words that were added by the user, rather than retired defaults.
  const known = new Set(defaults)
  const base = saved ? unique(saved).filter(word=>known.has(word)) : defaults
  return extra?.length ? base.concat(unique(extra).filter(word=>!known.has(word))) : base
}
export function activeWords(builtin:Category[], custom:Category[]) {
  const result = new Set<string>()
  for(const list of [builtin,custom]) {
    for(const group of list) {
      if(!group.active) continue
      for(const word of group.words) {
        result.add(word)
        if(result.size===limit) return result
      }
    }
  }
  return result
}
