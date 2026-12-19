import { Meter, Microphone, rate, wav } from './audio'
import type { Config, Copy } from '../data'

type Message = keyof Copy['messages']
type Phase = 'offline' | 'waiting' | 'ready' | 'asking' | 'recording' | 'draining' | 'processing' | 'retry'
type Reply = {
  type: string
  asr?: boolean
  llm?: boolean
  code?: string
  message?: string
  text?: string
  asr_text?: string
  llm_text?: string
  duration_sec?: number
  asr_ms?: number
  llm_ms?: number
  llm_debug?: { provider?: string; error?: string }
}

export class Session {
  phase = $state<Phase>('waiting')
  status = $state<Message>('status.connecting')
  info = $state('')
  text = $state('')
  raw = $state('')
  ai = $state(false)
  failedCleanup = $state(false)
  timings = $state<string[]>([])
  playback = $state('')
  timer = $state('0s')
  urgent = $state(false)
  bars = $state.raw<number[]>([])
  limit = $state(300)
  private frames: ArrayBuffer[] = []
  private bytes = 0
  private socket?: WebSocket
  private mic?: Microphone
  private withAI = false
  private meter = new Meter()
  private alarm?: number
  private clock?: number
  private retries = 0
  private resume = () => this.connect()

  private readonly t: Copy

  constructor(t: Copy) {
    this.t = t
  }

  initialize(config: Config | null, section: HTMLElement) {
    const demo = config?.web_demo
    if (!demo?.enabled) {
      this.offline(config ? 'status.unavailable' : 'status.initFailed', 'demo.offline')
      return
    }
    this.limit = demo.max_duration_sec > 0 ? demo.max_duration_sec : 300
    if (!window.isSecureContext || typeof navigator.mediaDevices?.getUserMedia !== 'function') {
      this.offline('status.insecure', 'demo.insecure')
      return
    }
    if (typeof AudioContext === 'undefined' || typeof AudioWorkletNode === 'undefined') {
      this.offline('status.unavailable', 'error.audioContext')
      return
    }
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) {
        observer.disconnect()
        this.connect()
      }
    }, { rootMargin: '400px' })
    observer.observe(section)
    return () => observer.disconnect()
  }

  private offline(status: Message, message: Message) {
    this.disposeSocket()
    this.phase = 'offline'
    this.status = status
    this.info = this.t.messages[message]
  }

  private disposeSocket() {
    window.clearTimeout(this.alarm)
    document.removeEventListener('visibilitychange', this.resume)
    const socket = this.socket
    this.socket = undefined
    socket?.close()
    this.finishCapture()
  }

  destroy() {
    this.disposeSocket()
    this.clear()
  }

  private disconnected(code: number) {
    const interrupted = this.mic || this.phase === 'processing'
    this.disposeSocket()
    if (code === 4003) {
      this.offline('status.rejected', 'demo.rejected')
      return
    }
    if (interrupted) this.info = this.t.messages['status.dropped']
    this.phase = 'retry'
    if (code === 4000 && !interrupted) {
      this.status = 'status.ready'
      return
    }
    if (this.retries >= 5) {
      this.status = 'status.retry'
      return
    }
    const busy = code === 1013 || code === 4029
    this.status = interrupted ? 'status.dropped' : busy ? 'status.busy' : 'status.disconnected'
    const delay = Math.min(20000, (busy ? 5000 : 1500) * 2 ** this.retries++)
    this.alarm = window.setTimeout(() => {
      if (document.hidden) document.addEventListener('visibilitychange', this.resume, { once: true })
      else this.connect()
    }, delay)
  }

  private connect(record = false) {
    window.clearTimeout(this.alarm)
    document.removeEventListener('visibilitychange', this.resume)
    this.phase = 'waiting'
    this.status = 'status.connecting'
    // A browser can only use the demo lane on its own host, never the desktop protocol.
    const url = new URL('/ws/transcribe?client=web_demo', location.href)
    url.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:'
    const ws = this.socket = new WebSocket(url)
    this.alarm = window.setTimeout(() => this.disconnected(1006), 10000)
    ws.onclose = e => { if (ws === this.socket) this.disconnected(e.code) }
    ws.onmessage = e => {
      if (ws !== this.socket || typeof e.data !== 'string') return
      let reply: Reply
      try { reply = JSON.parse(e.data) } catch { return }
      if (reply?.type === 'ready' && this.phase === 'waiting') {
        window.clearTimeout(this.alarm)
        if (reply.asr === false) return this.offline('status.unavailable', 'demo.offline')
        this.withAI = !!reply.llm
        this.retries = 0
        this.phase = 'ready'
        this.status = 'status.ready'
        if (record) void this.start()
      } else if (reply?.type === 'error') {
        if (reply.code === 'rejected') return this.offline('status.rejected', 'demo.rejected')
        this.disposeSocket()
        this.phase = 'retry'
        this.status = reply.code === 'quota' ? 'status.quota' : 'status.requestFailed'
        this.info = reply.code === 'quota' && this.t.lang !== 'en' && reply.message
          ? reply.message : this.t.messages[this.status]
      } else if (reply?.type === 'processing' && this.phase === 'processing') {
        this.expectProgress()
      } else if (reply?.type === 'asr' || reply?.type === 'final') {
        this.result(reply)
      } else if (reply?.type === 'done' && this.phase !== 'waiting') {
        window.clearTimeout(this.alarm)
        this.finishCapture()
        this.retries = 0
        this.phase = 'ready'
        this.status = 'status.ready'
        if (!this.text) this.info = this.t.messages['result.empty']
      }
    }
  }

  private result(reply: Reply) {
    const raw = reply.asr_text ?? reply.text ?? ''
    const polished = this.withAI ? reply.llm_text : ''
    this.text = polished || raw
    this.raw = raw !== this.text ? raw : ''
    this.ai = !!(polished && reply.llm_debug?.provider)
    this.failedCleanup = this.withAI && !!reply.llm_debug?.error
    this.info = ''
    const times: [Message, number][] = [
      ['result.audio', reply.duration_sec ?? 0],
      ['result.asr', (reply.asr_ms ?? 0) / 1000],
      ['result.ai', (reply.llm_ms ?? 0) / 1000],
    ]
    this.timings = times.filter(([,n]) => n > 0).map(([label,n]) => this.t.messages[label].replace('{s}', n.toFixed(1)))
  }

  clear() {
    if (this.playback) URL.revokeObjectURL(this.playback)
    this.playback = this.text = this.raw = this.info = ''
    this.ai = this.failedCleanup = false
    this.timings = []
    this.timer = '0s'
    if (this.phase === 'ready') this.status = 'status.ready'
  }

  async start() {
    if (this.phase === 'retry') {
      this.retries = 0
      this.connect(true)
      return
    }
    if (this.phase !== 'ready') return
    this.phase = 'asking'
    this.status = 'status.connecting'
    const mic = this.mic = new Microphone()
    const lost = () => {
      if (this.mic !== mic) return
      this.disposeSocket()
      this.phase = 'retry'
      this.status = 'status.recordingFailed'
    }
    try {
      await mic.start(data => {
        if (this.mic !== mic) return
        if (data === null) this.recognize()
        else this.packet(data)
      }, lost)
    } catch (error) {
      if (this.mic !== mic) return
      this.finishCapture()
      this.phase = 'ready'
      this.status = error instanceof DOMException && error.name === 'NotAllowedError'
        ? 'status.micDenied' : 'status.recordingFailed'
      return
    }
    if (this.mic !== mic) return
    this.clear()
    this.meter = new Meter()
    this.phase = 'recording'
    this.status = 'status.recording'
    this.info = this.t.messages['result.receiving']
    this.socket!.send(JSON.stringify({ cmd: 'start', disable_ai: !this.withAI }))
    const started = performance.now()
    this.clock = window.setInterval(() => {
      const seconds = (performance.now() - started) / 1000
      const left = Math.ceil(this.limit - seconds)
      this.urgent = left <= 10
      this.timer = left <= 60 ? this.t.messages['timer.remaining'].replace('{s}', String(left)) : Math.floor(seconds) + 's'
      if (seconds >= this.limit - Math.min(.5, this.limit / 10)) this.stop()
    }, 100)
  }

  private packet(data: ArrayBuffer) {
    const remaining = Math.floor(this.limit * rate) * 2 - this.bytes
    if (remaining <= 0) return
    if (data.byteLength > remaining) data = data.slice(0, remaining)
    this.frames.push(data)
    this.bytes += data.byteLength
    this.bars = this.meter.measure(data)
    this.socket!.send(data)
    if (data.byteLength === remaining) this.stop()
  }

  stop() {
    if (this.phase !== 'recording') return
    this.phase = 'draining'
    this.status = 'status.processing'
    window.clearInterval(this.clock)
    this.mic!.flush()
    // A suspended worklet might never acknowledge the final packet.
    this.alarm = window.setTimeout(() => this.recognize(), 300)
  }

  private recognize() {
    if (this.phase !== 'draining') return
    window.clearTimeout(this.alarm)
    this.phase = 'processing'
    this.finishCapture()
    this.socket!.send(JSON.stringify({cmd: 'stop'}))
    this.expectProgress()
  }

  private expectProgress() {
    window.clearTimeout(this.alarm)
    this.alarm = window.setTimeout(() => this.disconnected(1006), 120000)
  }

  private finishCapture() {
    if (!this.mic) return
    window.clearInterval(this.clock)
    this.mic.close()
    this.mic = undefined
    this.urgent = false
    this.bars = []
    if (this.bytes) {
      this.timer = Math.round(this.bytes / (rate * 2)) + 's'
      this.playback = wav(this.frames, this.bytes)
      this.frames = []
      this.bytes = 0
    }
  }
}
