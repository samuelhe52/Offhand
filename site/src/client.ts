import { hydrate } from 'svelte'
import Site from './Site.svelte'
import { locales } from './data'
import './site.css'
import './tour/tour.css'

const t = locales.find(page => page.lang === document.documentElement.lang)!
hydrate(Site, { target: document.getElementById('site')!, props: { t } })
