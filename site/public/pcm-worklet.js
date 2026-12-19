// Accumulate the area of each output sample. Integer phase keeps fractional rates
// (notably 44.1 kHz) continuous across render quanta, including the last packet.
class DictationInput extends AudioWorkletProcessor {
  remaining = sampleRate
  sum = 0
  packet = new Int16Array(512)
  count = 0
  active = true

  constructor() {
    super()
    this.port.onmessage = () => {
      this.active = false
      if (this.count) this.send(this.packet.buffer.slice(0, this.count * 2))
      this.port.postMessage(null)
    }
  }

  send(buffer) {
    this.port.postMessage(buffer, [buffer])
  }

  process(inputs) {
    const mono = inputs[0]?.[0]
    if (!this.active || !mono) return this.active
    for (let i = 0; i < mono.length; i++) {
      let width = 16000
      while (width > 0) {
        const overlap = Math.min(this.remaining, width)
        this.sum += overlap * mono[i]
        width -= overlap
        this.remaining -= overlap
        if (this.remaining) continue
        const sample = Math.max(-1, Math.min(1, this.sum / sampleRate))
        this.packet[this.count++] = Math.round(sample * (sample < 0 ? 32768 : 32767))
        this.remaining = sampleRate
        this.sum = 0
        if (this.count === this.packet.length) {
          this.send(this.packet.buffer)
          this.packet = new Int16Array(512)
          this.count = 0
        }
      }
    }
    return true
  }
}
registerProcessor('dictation-input', DictationInput)
