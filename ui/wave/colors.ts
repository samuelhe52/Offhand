export type CustomWave = { mode: string; from: string; to: string }
type Tone = { light: number; chroma: number; hue: number }
const floor = 0.62

function parse(hex: string, fallback: string) {
  if (typeof hex !== 'string') return fallback
  const value = hex.trim().replace(/^#/, '')
  if (/^[\da-f]{6}$/i.test(value)) return '#' + value.toLowerCase()
  if (/^[\da-f]{3}$/i.test(value)) return '#' + value.replace(/./g, '$&$&').toLowerCase()
  return fallback
}

// Standard sRGB ↔ OKLab matrices. Raising only lightness keeps the chosen hue.
function tone(hex: string): Tone {
  function channel(start: number) {
    const x = parseInt(hex.slice(start, start + 2), 16) / 255
    return x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4
  }
  const r = channel(1), g = channel(3), b = channel(5)
  const l = Math.cbrt(0.4122214708*r + 0.5363325363*g + 0.0514459929*b)
  const m = Math.cbrt(0.2119034982*r + 0.6806995451*g + 0.1073969566*b)
  const s = Math.cbrt(0.0883024619*r + 0.2817188376*g + 0.6299787005*b)
  const a = 1.9779984951*l - 2.428592205*m + 0.4505937099*s
  const y = 0.0259040371*l + 0.7827717662*m - 0.808675766*s
  return {
    light: 0.2104542553*l + 0.793617785*m - 0.0040720468*s,
    chroma: Math.hypot(a, y), hue: Math.atan2(y, a)
  }
}

function byte(x: number) {
  const value = x < 0.0031308 ? 12.92*x : 1.055*x**(1/2.4) - 0.055
  return Math.round(Math.max(0, Math.min(value, 1)) * 255).toString(16).padStart(2, '0')
}

function paint({ light, chroma, hue }: Tone, minimum = floor) {
  const brightness = Math.max(minimum, light)
  const x = Math.cos(hue), y = Math.sin(hue)
  // If a brighter color no longer fits in sRGB, find the highest usable chroma.
  let low = 0, high = chroma, c = chroma, result = ''
  for (let i = 0; i < 13; ++i) {
    const a = x*c, b = y*c
    const l = (brightness + 0.3963377774*a + 0.2158037573*b)**3
    const m = (brightness - 0.1055613458*a - 0.0638541728*b)**3
    const s = (brightness - 0.0894841775*a - 1.291485548*b)**3
    const red = 4.0767416621*l - 3.3077115913*m + 0.2309699292*s
    const green = -1.2684380046*l + 2.6097574011*m - 0.3413193965*s
    const blue = -0.0041960863*l - 0.7034186147*m + 1.707614701*s
    if (Math.min(red, green, blue) >= -0.0005 && Math.max(red, green, blue) <= 1.0005) {
      result = '#' + byte(red) + byte(green) + byte(blue)
      if (i === 0) break
      low = c
    } else high = c
    c = (low + high) / 2
  }
  return result
}

export function needsBrightening(hex: string) {
  const color = parse(hex, '')
  return color !== '' && tone(color).light < floor
}

export function visibleOnBlack(hex: string) {
  return paint(tone(parse(hex, '#a78bfa')))
}

function customScale(mode: string, from: string, to: string) {
  const start = tone(parse(from, '#a78bfa'))
  if (mode === 'solid') return () => start
  const end = tone(parse(to, '#f472b6'))
  // Gray has no meaningful hue. Borrow its neighbor's and take the short arc.
  const first = start.chroma < 0.02 ? end.hue : start.hue
  const delta = end.chroma < 0.02 ? 0 : end.hue - first
  const arc = Math.atan2(Math.sin(delta), Math.cos(delta))
  return (at: number): Tone => ({
    hue: first + arc * at,
    chroma: start.chroma + at * (end.chroma - start.chroma),
    light: start.light + at * (end.light - start.light)
  })
}

export function palette(theme: string, count: number, mode: string, from: string, to: string) {
  const bars = new Array<string>(count)
  if (theme === 'black-white') return { bars: bars.fill('#f1f5f9'), timer: '#e5e7eb', progress: '#e2e8f0' }
  if (theme === 'custom') {
    const scale = customScale(mode, from, to)
    if (mode === 'solid') bars.fill(paint(scale(0)))
    else for (let i = 0; i < count; ++i) bars[i] = paint(scale(i / (count - 1)))
    const middle = tone(paint(scale(0.5)))
    return { bars, timer: paint({ ...middle, chroma: middle.chroma * 0.45 }, 0.9), progress: paint(middle, 0.72) }
  }
  const rainbow = theme === 'black-rainbow'
  for (let i = 0; i < count; ++i) {
    const t = i / (count - 1), distance = Math.abs(t - 0.5)
    bars[i] = rainbow
      ? `hsl(${140 - Math.round(110 * t)} 95% ${64 - Math.round(12 * distance)}%)`
      : `hsl(${190 + Math.round(30 * t)} 90% ${62 - Math.round(14 * distance)}%)`
  }
  return { bars, timer: rainbow ? '#fef08a' : '#bae6fd', progress: rainbow ? '#facc15' : '#38bdf8' }
}
