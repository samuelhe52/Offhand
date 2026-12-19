import { invoke } from '@tauri-apps/api/core'
import { save } from '@tauri-apps/plugin-dialog'
import { app, type Recording } from '../desktop.svelte'

export type Entry = Recording & {
  audioDurationSec?: number
  asrDurationSec?: number
  asrProvider?: string
  aiProvider?: string
  aiModel?: string
  aiStatus?: string
  aiReason?: string
  isEmpty?: boolean
  failReasonCode?: string
  failReason?: string
  manualEditedAt?: number
  asrCorrectionId?: string | null
  asrCorrectedText?: string | null
  correctionImported?: boolean
  correctionServer?: string
}

const failures: Record<string, string> = {
  no_transcript: 'recorder.noTranscript', no_text: 'recorder.noTranscript',
  empty_after_processing: 'recorder.emptyAfterProcessing',
  provider_timeout: 'err.provider.timeout', provider_unreachable: 'err.provider.unreachable',
  provider_bad_key: 'err.provider.badKey', provider_forbidden: 'err.provider.forbidden',
  provider_rate_limit: 'err.provider.rateLimit', provider_no_model: 'err.provider.noModel',
  provider_failed: 'record.providerFailed',
}

const legacyModels: Record<string, string> = {
  doubao_v2: 'Doubao-Seed-ASR-2.0', doubao: 'Doubao-Seed-ASR', qwen: 'qwen3-asr-flash',
  qwen_omni_35_plus: 'qwen3.5-omni-plus-realtime', qwen_omni_plus: 'qwen3.5-omni-plus-realtime',
  qwen_omni_35_flash: 'qwen3.5-omni-flash-realtime', qwen_omni_flash: 'qwen3-omni-flash-realtime',
  qwen_omni_turbo: 'qwen-omni-turbo-realtime',
}

export function modelName(entry: Entry) {
  const provider = entry.asrProvider
  if (entry.asrModel || !provider) return entry.asrModel
  return Object.hasOwn(legacyModels, provider) ? legacyModels[provider] : provider
}

export function reason(entry: Entry) {
  const code = entry.failReasonCode || entry.status
  if (code === 'processing_timeout') return app.l(entry.hasAudio ? 'recorder.processingTimeout' : 'recorder.processingTimeoutDetail')
  if (code === 'connection_lost') return app.l(entry.hasAudio ? 'recorder.connectionLost' : 'recorder.connectionLostDetail')
  if (code === 'interrupted') return app.t('Transcription was interrupted.', '识别被中断。')
  if (Object.hasOwn(failures, code)) return app.l(failures[code])
  return entry.error || entry.failReason || (code === 'failed' ? app.l('record.providerFailed') : '')
}

export function groupDays(entries: Entry[]) {
  const days: { start: number; entries: Entry[] }[] = []
  for (const entry of entries) {
    const start = new Date(entry.timestamp).setHours(0, 0, 0, 0)
    const last = days.at(-1)
    if (last?.start === start) last.entries.push(entry)
    else days.push({start, entries: [entry]})
  }
  return days
}

export function dayTitle(start: number, locale: string) {
  const today = new Date()
  const current = today.setHours(0, 0, 0, 0)
  const previous = today.setDate(today.getDate() - 1)
  const date = new Date(start)
  if (start !== current && start !== previous) {
    return date.toLocaleDateString(locale, {year: 'numeric', month: 'long', day: 'numeric'})
  }
  return app.l('record.dayPrefix', {
    day: app.l(start === current ? 'record.today' : 'record.yesterday'),
    date: date.toLocaleDateString(locale, {month: 'long', day: 'numeric'}),
  })
}

type ExportOptions = {format: 'txt' | 'json' | 'csv'; keyword: string; favoriteOnly: boolean} | {format: 'wav'; id: string; timestamp: number}

export async function exportRecords(options: ExportOptions) {
  const {format} = options
  let name: string
  if (options.format === 'wav') {
    const d = new Date(options.timestamp)
    const two = (n: number) => String(n).padStart(2, '0')
    name = `sayit_${d.getFullYear()}${two(d.getMonth()+1)}${two(d.getDate())}_${two(d.getHours())}${two(d.getMinutes())}${two(d.getSeconds())}`
  } else {
    name = `sayit-history-${new Date().toISOString().replace(/[:.]/g, '-')}`
  }
  const path = await save({
    title: app.l(format === 'wav' ? 'record.downloadAudio' : 'history.export'),
    defaultPath: `${name}.${format}`,
    filters: [{name: format.toUpperCase(), extensions: [format]}],
  })
  if (path) {
    const target = options.format === 'wav' ? {id: options.id} : {keyword: options.keyword, favoriteOnly: options.favoriteOnly}
    await invoke('export_records', {path, format, ...target})
  }
  return path
}
