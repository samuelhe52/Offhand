import en from './copy/en.json'
import zh from './copy/zh-CN.json'

export type Copy = typeof en
export type Walkthrough = Copy['app']
export const locales: Copy[] = [en, zh]
export const source = 'https://github.com/samuelhe52/SayIt'
export const revision=import.meta.env.SAYIT_SOURCE_REVISION || 'rewrite'
export const code = `${source}/tree/${revision}`
export const guide = code + '#private-trial'

export interface Config {
  download_url?: string | null
  download_version?: string | null
  web_demo?: {
    enabled: boolean
    max_duration_sec: number
    llm_enabled: boolean
    ws_url: string
  }
}

export async function fetchPublic(path: string, signal: AbortSignal) {
  const response = await fetch(path, { cache: 'no-store', signal, headers: { Accept: 'application/json' } })
  if (!response.ok) throw new Error(String(response.status))
  return response.json()
}
