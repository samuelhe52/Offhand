import en from './strings/en.json'
import zh from './strings/zh-CN.json'

export function chinese(locale?:string) {
  return locale === 'zh-CN' || ((!locale || locale === 'system') && navigator.language.startsWith('zh'))
}
export function localize(locale?:string) {
  const table:Record<string,string> = chinese(locale) ? zh : en
  return (key:string, values?:Record<string,string|number>) => {
    const text = table[key] ?? (en as Record<string,string>)[key] ?? key
    return values ? text.replace(/\{([^{}]+)\}/g,(match,token:string)=>String(values[token]??match)) : text
  }
}
