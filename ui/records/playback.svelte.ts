import { invoke } from '@tauri-apps/api/core'
import { app } from '../desktop.svelte'

// One player for the page, including the correction dialog. A new request
// invalidates pending reads, even when the same entry is opened again.
export class Playback {
  id = $state('')
  loading = $state(false)
  ready = $state(false)
  playing = $state(false)
  position = $state(0)
  duration = $state(0)
  rate = $state(1)
  error = $state('')
  private request = 0
  private audio?: HTMLAudioElement

  constructor() {
    // A restore may replace the recording without changing the keyed row.
    // Invalidate pending reads too, without interrupting normal edits.
    $effect(() => {
      void app.historyReplacement
      this.stop()
    })
  }

  stop() {
    ++this.request
    if (this.audio) {
      this.audio.pause()
      URL.revokeObjectURL(this.audio.src)
      this.audio = undefined
    }
    this.id = this.error = ''
    this.playing = this.loading = this.ready = false
    this.position = this.duration = 0
    this.rate = 1
  }

  select(id: string, duration: number) {
    if (this.id === id) return
    this.stop()
    this.id = id
    this.duration = duration
  }

  seek(value: number) {
    this.position = value
    if (this.audio) this.audio.currentTime = value
  }

  speed(rate: number) {
    this.rate = rate
    if (this.audio) this.audio.playbackRate = rate
  }

  async toggle(id: string, duration: number) {
    this.select(id, duration)
    if (this.loading) return
    if (this.playing) {
      this.audio!.pause()
      this.playing = false
      return
    }
    this.loading = true
    this.error = ''
    const request = ++this.request
    try {
      if (!this.audio) {
        const bytes = await invoke<ArrayBuffer>('recording', {id})
        if (request !== this.request) return
        const audio = new Audio(URL.createObjectURL(new Blob([bytes], {type: 'audio/wav'})))
        this.audio = audio
        audio.ondurationchange = () => {
          if (audio === this.audio && Number.isFinite(audio.duration)) this.duration = audio.duration
        }
        audio.ontimeupdate = () => { if (audio === this.audio) this.position = audio.currentTime }
        audio.onended = () => {
          if (audio !== this.audio) return
          this.playing = false
          this.seek(0)
        }
        audio.onerror = () => {
          if (audio === this.audio) this.fail(id, audio.error?.message || app.l('record.audioMissing'))
        }
        audio.playbackRate = this.rate
        if (this.position) audio.currentTime = this.position
      }
      await this.audio.play()
      if (request === this.request) this.ready = this.playing = true
    } catch (error) {
      if (request === this.request) this.fail(id, String(error))
    } finally {
      if (request === this.request) this.loading = false
    }
  }

  private fail(id: string, message: string) {
    this.stop()
    this.id = id
    this.error = app.l('debug.playbackFailed', {message})
  }
}
