export const rate = 16_000

export class Microphone {
  private stream?: MediaStream
  private context?: AudioContext
  private processor?: AudioWorkletNode
  private closed = false

  async start(packet: (pcm: ArrayBuffer | null) => void, lost: () => void) {
    const stream = await navigator.mediaDevices.getUserMedia({
      audio: { channelCount: 1, echoCancellation: false, noiseSuppression: true },
    })
    if (this.closed) {
      for (const track of stream.getTracks()) track.stop()
      return
    }
    this.stream = stream
    stream.getAudioTracks()[0].onended = lost
    const context = this.context = new AudioContext({ latencyHint: 'interactive' })
    await Promise.all([context.audioWorklet.addModule('/pcm-worklet.js'), context.resume()])
    if (this.closed) return
    const node = this.processor = new AudioWorkletNode(context, 'dictation-input', {
      channelCount: 1, channelCountMode: 'explicit', numberOfOutputs: 0,
    })
    node.onprocessorerror = lost
    node.port.onmessage = event => packet(event.data)
    context.createMediaStreamSource(stream).connect(node)
  }

  flush() {
    this.processor?.port.postMessage('finish')
  }

  close() {
    this.closed = true
    if (this.processor) {
      this.processor.port.close()
      this.processor.disconnect()
    }
    this.stream?.getTracks().forEach(track => track.stop())
    void this.context?.close()
  }
}

export function wav(chunks: ArrayBuffer[], size: number) {
  const view = new DataView(new ArrayBuffer(44))
  const tag = (offset: number, text: string) => {
    for (let i = 0; i < text.length; i++) view.setUint8(offset + i, text.charCodeAt(i))
  }
  tag(0, 'RIFF')
  view.setUint32(4, size + 36, true)
  tag(8, 'WAVEfmt ')
  view.setUint32(16, 16, true)
  view.setUint16(20, 1, true)
  view.setUint16(22, 1, true)
  view.setUint32(24, rate, true)
  view.setUint32(28, rate * 2, true)
  view.setUint16(32, 2, true)
  view.setUint16(34, 16, true)
  tag(36, 'data')
  view.setUint32(40, size, true)
  return URL.createObjectURL(new Blob([view, ...chunks], { type: 'audio/wav' }))
}

export class Meter {
  private peak = .05
  private heights = Array<number>(12).fill(3)

  measure(buffer: ArrayBuffer) {
    const samples = new Int16Array(buffer)
    const rms = new Array<number>(12)
    let total = 0
    for (let i = 0, j = 0; i < 12; i++) {
      const end = Math.floor((i + 1) * samples.length / 12)
      const count = end - j
      let energy = 0
      for (; j < end; j++) energy += samples[j] ** 2
      total += energy
      rms[i] = Math.sqrt(energy / Math.max(1, count)) / 32768
    }
    this.peak = Math.max(.01, this.peak * .98, Math.sqrt(total / samples.length) / 32768)
    this.heights = rms.map((level, i) => {
      const target = 3 + 15 * Math.tanh(1.05 * level / this.peak) * (1 - .15 * Math.abs(i / 5.5 - 1))
      const delta = target - this.heights[i]
      return this.heights[i] + delta * (delta > 0 ? .45 : .12)
    })
    return this.heights
  }
}
