<script lang="ts">
  import ArrowDown from '@lucide/svelte/icons/arrow-down'
  import ArrowRight from '@lucide/svelte/icons/arrow-right'
  import ArrowUp from '@lucide/svelte/icons/arrow-up'
  import AudioLines from '@lucide/svelte/icons/audio-lines'
  import BookOpen from '@lucide/svelte/icons/book-open'
  import Check from '@lucide/svelte/icons/check'
  import ChevronDown from '@lucide/svelte/icons/chevron-down'
  import CircleCheck from '@lucide/svelte/icons/circle-check'
  import Clock from '@lucide/svelte/icons/clock'
  import Cloud from '@lucide/svelte/icons/cloud'
  import Container from '@lucide/svelte/icons/container'
  import Copy from '@lucide/svelte/icons/copy'
  import Cpu from '@lucide/svelte/icons/cpu'
  import Download from '@lucide/svelte/icons/download'
  import FileText from '@lucide/svelte/icons/file-text'
  import Folder from '@lucide/svelte/icons/folder'
  import Gauge from '@lucide/svelte/icons/gauge'
  import Globe from '@lucide/svelte/icons/globe'
  import House from '@lucide/svelte/icons/house'
  import Info from '@lucide/svelte/icons/info'
  import Laptop from '@lucide/svelte/icons/laptop'
  import Link from '@lucide/svelte/icons/link'
  import Mic from '@lucide/svelte/icons/mic'
  import Minus from '@lucide/svelte/icons/minus'
  import Palette from '@lucide/svelte/icons/palette'
  import Pause from '@lucide/svelte/icons/pause'
  import Play from '@lucide/svelte/icons/play'
  import Plug from '@lucide/svelte/icons/plug'
  import Plus from '@lucide/svelte/icons/plus'
  import RefreshCw from '@lucide/svelte/icons/refresh-cw'
  import RotateCcw from '@lucide/svelte/icons/rotate-ccw'
  import Search from '@lucide/svelte/icons/search'
  import Server from '@lucide/svelte/icons/server'
  import Settings from '@lucide/svelte/icons/settings'
  import ShieldCheck from '@lucide/svelte/icons/shield-check'
  import Sparkles from '@lucide/svelte/icons/sparkles'
  import Square from '@lucide/svelte/icons/square'
  import Star from '@lucide/svelte/icons/star'
  import Stethoscope from '@lucide/svelte/icons/stethoscope'
  import Type from '@lucide/svelte/icons/type'
  import User from '@lucide/svelte/icons/user'
  import WandSparkles from '@lucide/svelte/icons/wand-sparkles'
  import Wifi from '@lucide/svelte/icons/wifi'
  import X from '@lucide/svelte/icons/x'
  import Zap from '@lucide/svelte/icons/zap'

  let { name, size = 16, filled = false }: { name: string; size?: number; filled?: boolean } = $props()
  const marks: Record<string, string> = {
    windows: 'M3 5.2 10.4 4.2v7.1H3zM11.6 4 21 2.7v8.6h-9.4zM3 12.7h7.4v7.1L3 18.8zM11.6 12.7H21v8.6l-9.4-1.3z',
    apple: 'M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701',
    github: 'M12 1.8a10.2 10.2 0 0 0-3.2 19.9c.5.1.7-.2.7-.5v-1.8c-2.8.6-3.4-1.2-3.4-1.2-.5-1.2-1.1-1.5-1.1-1.5-.9-.6.1-.6.1-.6 1 .1 1.6 1.1 1.6 1.1.9 1.6 2.4 1.1 3 .8.1-.7.4-1.1.7-1.4-2.3-.3-4.6-1.1-4.6-5a3.9 3.9 0 0 1 1-2.7c-.1-.3-.5-1.3.1-2.7 0 0 .9-.3 2.8 1a9.6 9.6 0 0 1 5.1 0c1.9-1.3 2.8-1 2.8-1 .6 1.4.2 2.4.1 2.7a3.9 3.9 0 0 1 1 2.7c0 3.9-2.3 4.8-4.6 5 .4.3.7.9.7 1.9v2.8c0 .3.2.6.7.5A10.2 10.2 0 0 0 12 1.8z',
  }
  const icons: Record<string, typeof Mic> = {
    'arrow-down': ArrowDown,
    'arrow-right': ArrowRight,
    'arrow-up': ArrowUp,
    'audio-lines': AudioLines,
    'book-open': BookOpen,
    'check': Check,
    'chevron-down': ChevronDown,
    'circle-check': CircleCheck,
    'clock': Clock,
    'cloud': Cloud,
    'container': Container,
    'copy': Copy,
    'cpu': Cpu,
    'download': Download,
    'file-text': FileText,
    'folder': Folder,
    'gauge': Gauge,
    'globe': Globe,
    'house': House,
    'info': Info,
    'laptop': Laptop,
    'link': Link,
    'mic': Mic,
    'minus': Minus,
    'palette': Palette,
    'pause': Pause,
    'play': Play,
    'plug': Plug,
    'plus': Plus,
    'refresh-cw': RefreshCw,
    'rotate-ccw': RotateCcw,
    'search': Search,
    'server': Server,
    'settings': Settings,
    'shield-check': ShieldCheck,
    'sparkles': Sparkles,
    'square': Square,
    'star': Star,
    'stethoscope': Stethoscope,
    'type': Type,
    'user': User,
    'wand-sparkles': WandSparkles,
    'wifi': Wifi,
    'x': X,
    'zap': Zap,
    wand2: WandSparkles,
  }
  let Symbol = $derived(icons[name])
</script>

{#if marks[name]}
  <svg width={size} height={size} fill="currentColor" viewBox="0 0 24 24" aria-hidden="true"><path d={marks[name]} /></svg>
{:else}
  <Symbol {size} strokeWidth={1.75} fill={filled ? 'currentColor' : 'none'} aria-hidden="true" />
{/if}
