import { render } from 'svelte/server'
import Site from './Site.svelte'
import { locales, source, guide, type Copy } from './data'

function schema(t: Copy, origin: string) {
  const url = origin + t.path
  const license = `${source}/blob/HEAD/LICENSE`
  const app = `${origin}/#app`
  return JSON.stringify({
    '@context': 'https://schema.org',
    '@graph': [
      { '@type': 'WebSite', name: 'SayIt', url: origin + '/', inLanguage: locales.map(page => page.lang) },
      {
        '@type': 'SoftwareApplication', '@id': app, name: 'SayIt', url, license,
        applicationCategory: 'UtilitiesApplication', applicationSubCategory: t.jsonld.category,
        operatingSystem: 'Windows 10, Windows 11, macOS 14', inLanguage: t.lang,
        isAccessibleForFree: true, offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
        description: t.meta.description, featureList: t.jsonld.features, sameAs: [source],
        image: origin + t.meta.ogImage, screenshot: `${origin}/img/app/voice-engine-${t.lang === 'en' ? 'en' : 'zh'}.jpg`,
      },
      {
        '@type': 'SoftwareSourceCode', name: 'SayIt', codeRepository: source, license,
        targetProduct: { '@id': app }, programmingLanguage: ['Rust', 'TypeScript', 'Python'],
      },
      {
        '@type': 'FAQPage', '@id': url + '#faq', inLanguage: t.lang,
        mainEntity: t.faq.items.map(({q, a}) => ({
          '@type': 'Question', name: q, acceptedAnswer: { '@type': 'Answer', text: a },
        })),
      },
    ],
  }).replaceAll('<', '\\u003c')
}

function escape(s: string) {
  return s.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;')
}

export function documents(origin: string, script: string, style: string) {
  const out = new Map<string, string>()
  const alternates = [...locales, { lang: 'x-default', path: '/' }]
  const links = (xml: boolean) => alternates.map(({lang, path}) =>
    `<${xml ? 'xhtml:' : ''}link rel="alternate" hreflang="${lang}" href="${origin + path}"/>`).join('\n')
  for (const t of locales) {
    const { body } = render(Site, { props: { t } })
    const title = escape(t.meta.title)
    const description = escape(t.meta.description)
    const image = origin + t.meta.ogImage
    const alt = escape(t.meta.ogImageAlt)
    out.set(t.path.slice(1) + 'index.html', `<!doctype html>
<html lang="${t.lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<meta name="robots" content="index, follow, max-image-preview:large">
<meta name="theme-color" content="#ffffff">
<link rel="canonical" href="${origin + t.path}">
${links(false)}
<meta property="og:type" content="website">
<meta property="og:site_name" content="SayIt">
<meta property="og:locale" content="${t.ogLocale}">
<meta property="og:locale:alternate" content="${locales.find(other => other !== t)!.ogLocale}">
<meta property="og:url" content="${origin + t.path}">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:image" content="${image}">
<meta property="og:image:alt" content="${alt}">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${title}">
<meta name="twitter:description" content="${description}">
<meta name="twitter:image" content="${image}">
<meta name="twitter:image:alt" content="${alt}">
<link rel="icon" href="/favicon.ico">
<link rel="icon" sizes="32x32" href="/favicon-32.png">
<link rel="icon" sizes="192x192" href="/favicon-192.png">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="stylesheet" href="/${style}">
<script type="application/ld+json">${schema(t, origin)}</script>
<script type="module" src="/${script}"></script>
</head>
<body><div id="site">${body}</div></body>
</html>\n`)
  }
  out.set('robots.txt', `User-agent: *
Allow: /
Disallow: /api/
Disallow: /ws/
Sitemap: ${origin}/sitemap.xml
`)
  out.set('sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">
${locales.map(page => `<url><loc>${origin + page.path}</loc>${links(true)}</url>`).join('\n')}
</urlset>\n`)
  const [en, zh] = locales
  out.set('llms.txt', `# SayIt

> ${en.meta.description}

${zh.meta.description} [简体中文](${origin}/zh/)

## Key facts

- ${en.closer.lead} ${en.hero.macNote}.
${en.jsonld.features.map(line => `- ${line}`).join('\n')}
${en.modes.items.map(mode => `- ${mode.name}: ${mode.privacy}. ${mode.line}`).join('\n')}
- ${en.modes.strip.title}: ${en.modes.strip.items.map(([,name]) => name).join(', ')}.
- ${en.footer.license} ${en.footer.credits}

## Links

- [Desktop downloads](${origin}/#download)
- [Web demo](${origin}/#demo)
- [Source code](${source})
- [Server guide](${guide})

## FAQ

${en.faq.items.map(({q, a}) => `### ${q}\n\n${a}`).join('\n\n')}
`)
  return out
}
