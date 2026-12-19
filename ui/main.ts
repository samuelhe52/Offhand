import { mount } from 'svelte'

const target = document.querySelector<HTMLElement>('#app')!
const panel = new URLSearchParams(location.search).has('overlay')
// Keep the imports in separate loaders so Vite preloads each window's own CSS.
const loadView = panel ? () => import('./Overlay.svelte') : () => import('./App.svelte')
loadView().then(({ default: Component }) => mount(Component, { target }))
