import { mount } from 'svelte'

const target = document.querySelector<HTMLElement>('#app')!
const panel = new URLSearchParams(location.search).has('overlay')
const view = panel ? import('./Overlay.svelte') : import('./App.svelte')
view.then(({default:Component})=>mount(Component,{target}))
