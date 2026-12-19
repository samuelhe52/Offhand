import { invoke } from '@tauri-apps/api/core'
import { app } from '../desktop.svelte'
import type { AiProfile, Model as RemoteModel, Profile } from '../routes'

export type Kind = 'ai' | 'asr'
export type Service = AiProfile | Profile
export type Check = { ok: boolean; at: number; latencyMs?: number; reason?: string; audioSec?: number; tested?: string }
export type Result = { elapsedMs: number; text: string; route: string; model: string }

export function test(kind: Kind | 'server' | 'local' | 'trial', language: string, profile?: Service, url?: string) {
  return invoke<Result>('test_service', {kind, profile, url, language})
}

export function origin(value: string) {
  try {
    const url = new URL(value)
    return ['https:', 'http:'].includes(url.protocol) && !url.username && !url.password ? url.origin : ''
  } catch { return '' }
}

export function openLink(url: string) {
  void invoke('open_link', {url}).catch(app.error)
}

const consoles: Record<string, string> = {
  deepseek: 'https://platform.deepseek.com/api_keys', qwen: 'https://bailian.console.aliyun.com',
  doubao: 'https://console.volcengine.com/speech/app', mimo: 'https://xiaoai.mi.com',
  zhipu: 'https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys', groq: 'https://console.groq.com/keys',
  openrouter: 'https://openrouter.ai/keys', openai: 'https://platform.openai.com/api-keys',
  google: 'https://aistudio.google.com/apikey', xai: 'https://console.x.ai/team/default/api-keys',
  openai_compat: 'https://platform.openai.com/docs/api-reference/audio/createTranscription',
}
export function consoleUrl(kind: Kind, provider: string) {
  if (kind === 'ai') {
    if (provider === 'doubao') return 'https://console.volcengine.com/ark'
    if (provider === 'openrouter') return 'https://openrouter.ai/settings/keys'
    if (provider === 'openai_compat' || provider === 'mimo') return ''
  }
  return consoles[provider]
}

const providerKeys: Record<string, string> = {qwen: 'qwenPlatform', google: 'gemini', openai_compat: 'openaiCompat'}
export function providerName(kind: Kind, id: string) {
  if (kind === 'asr') return app.l(`asrProvider.${providerKeys[id] ?? id}`)
  if (id === 'groq') return 'Groq'
  return app.l(`aiProvider.${id === 'openai_compat' ? 'openaiCompat' : id}`)
}
export function platformName(provider: string) {
  if (['doubao','qwen','mimo','openai_compat'].includes(provider)) return app.l(`asrPlatform.${provider === 'openai_compat' ? 'openaiCompat' : provider}`)
  const names: Record<string,string> = {openai:'OpenAI', google:'Google Gemini', xai:'xAI', deepseek:'DeepSeek'}
  return names[provider] ?? providerName('asr',provider)
}
export function providerHint(id:string) {
  const text=app.l(`asrProvider.${providerKeys[id] ?? id}Blurb`)
  return ['groq','openai','google','xai','openrouter'].includes(id) ? `${text} ${app.l('asrProvider.regionGlobal')}` : text
}
const blurbs: Record<string, string> = {
  'qwen-audio-3.1-asr-flash-streaming':'qwenAudio31Stream', 'qwen-audio-3.0-asr-flash-streaming':'qwenAudioStream',
  'qwen3-asr-flash-realtime':'qwenRealtime', 'qwen3.8-omni-flash':'omni38', 'qwen3.8-omni-flash-realtime':'omni38Realtime',
  'qwen3.5-omni-plus':'omniPlus', 'qwen3.5-omni-flash':'omniFlash', 'qwen3-asr-flash':'qwen',
}
export function blurb(model: RemoteModel) {
  let key = blurbs[model.id] ?? providerKeys[model.provider] ?? model.provider
  if (model.provider === 'google' || model.provider === 'openai') key += model.live ? 'Live' : 'File'
  return app.l(`asrProvider.${key}Blurb`)
}

export function recognitionModel(profile: Profile) {
  const models = app.catalog.asr
  const first = models.find(m=>m.provider === profile.provider || m.route === profile.provider)
  if (!first) return undefined
  return models.find(m=>m.provider === first.provider && (m.id === profile.model || m.apiModel === profile.model)) ?? first
}
export function missing(profile: Service): string {
  const l = app.l
  if ('console' in profile) {
    const model = recognitionModel(profile)
    if (!model) return l('asr.err.unknownProvider')
    if (model.provider === 'openai_compat') return profile.apiUrl.trim() ? '' : l('asrProvider.missingUrl')
    if (model.provider === 'doubao' && profile.console === 'legacy') {
      if (!profile.appId.trim()) return l('asrProvider.missingAppId')
      if (!profile.apiKey.trim()) return l('asrProvider.missingAccessToken')
    }
    if (!profile.apiKey.trim()) return l('asrProvider.missingKey')
    if (model.workspace && !profile.workspaceId.trim()) return l('asr.status.missingWorkspace')
    return ''
  }
  const provider = app.catalog.ai.find(s=>s.id === profile.provider)
  return provider && profile.apiUrl.trim() && profile.model.trim() && (provider.keyless || profile.apiKey.trim()) ? '' : l('ai.status.incompleteHint')
}
export function title(profile: Service) {
  if ('console' in profile) return profile.name || providerName('asr',recognitionModel(profile)?.provider ?? profile.provider)
  return profile.model || app.l('aiProvider.noModel')
}
export function subtitle(profile: Service) {
  if ('console' in profile) {
    const model = recognitionModel(profile)
    const label = profile.model || model?.id || profile.provider
    const url = model?.customUrl && origin(profile.apiUrl)
    return url ? `${label} · ${new URL(url).host}` : label
  }
  const label = providerName('ai',profile.provider)
  const base = app.catalog.ai.find(item=>item.id === profile.provider)?.url
  const url = origin(profile.apiUrl)
  return url && url !== origin(base ?? '') ? `${label} · ${new URL(url).host}` : label
}
export function latency(ms: number) {
  return ms < 1000 ? `${ms}ms` : `${(ms/1000).toFixed(1)}s`
}
export function grade(ms: number, audioSec?: number) {
  const limits = audioSec ? [150,300,500,800].map(n=>n*audioSec) : [200,500,1000,2000]
  const level = limits.findIndex(n=>ms<n)
  const key = ['instant','fast','normal','slow'][level] ?? 'tooSlow'
  return {label:app.l(`grade.${key}`), tone:level<0 ? 'bad' : level===3 ? 'slow' : 'fast'}
}
