import {invoke} from '@tauri-apps/api/core'
import {app} from '../desktop.svelte'
import {transferError} from '../transfer/messages'

export type Login = {url:string; username:string; password:string}
export type Settings = {login:Login; confirmed:string|null; enabled:boolean; history:boolean; audio:boolean; hours:number; keep:number}
export type Entry = {name:string; size:number|null}
export type Progress = {phase:'preparing'|'packingData'|'packingAudio'|'uploading'|'verifying'; percent:number}
export type LastResult = {ok:boolean; at:number; bytes:number; error:string|null; cleanupFailed?:boolean}
export const intervals:Record<number,string> = {24:'daily',72:'every3Days',168:'weekly'}
export const counts = [1,3,5,10]
export const defaultUrl = 'https://dav.jianguoyun.com/dav'

export function destination(url:string) {
  return `${url.trim().replace(/\/+$/, '')}/SayIt-Local/`
}

export function hasSavedPassword(login:Login) {
  const p = app.prefs!
  return p['webdav.hasPassword'] === true && p['webdav.url'] === login.url && p['webdav.username'] === login.username
}

export function settings():Settings {
  const p = app.prefs!
  const text = (key:string) => String(p[`webdav.${key}`] ?? '')
  const login = {url:text('url'), username:text('username'), password:''}
  const folder = text('confirmedFolder')
  const confirmed = hasSavedPassword(login) && folder === destination(login.url) && text('confirmedUser') === login.username ? folder : null
  return {login, confirmed, enabled:!!confirmed && p['webdav.enabled'] === true,
    history:p['webdav.includeHistory'] === true, audio:p['webdav.includeAudio'] === true,
    hours:Number(p['webdav.intervalHours'] ?? 24), keep:Number(p['webdav.keepCount'] ?? 5)}
}

export async function configure(settings:Settings|null) {
  await invoke('webdav_configure', {settings})
  await app.readPrefs()
}

export function list(login:Login) {
  return invoke<Entry[]>('webdav_list', {login})
}

export function bytes(n:number) {
  if (n < 1024) return `${n} B`
  const unit = Math.min(Math.floor(Math.log2(n)/10),3)
  return `${(n/1024**unit).toFixed(1)} ${['B','KB','MB','GB'][unit]}`
}

export function describe(error:unknown, url:string) {
  const code = String(error).trim()
  const {l,t} = app
  switch (code) {
    case 'unreachable': return l('webdav.error.unreachable',{host:new URL(url).hostname})
    case 'invalidUrl': return t('Enter a valid HTTPS folder address without credentials, query parameters or fragments.', '请输入有效的 HTTPS 文件夹地址，不要包含账号、密码、查询参数或片段。')
    case 'redirect': return t('Redirects are blocked. Enter the final HTTPS address.', '不允许重定向，请直接填写最终的 HTTPS 地址。')
    case 'missingSource': return t('Folder not found. Enter an existing folder address.', '找不到文件夹，请填写已有文件夹的地址。')
    case 'invalidListing': return t('Invalid WebDAV directory listing.', '服务器返回的 WebDAV 目录列表无效。')
    case 'largeListing': return t('This folder contains too many files to list safely.', '文件夹中的文件太多，无法安全列出。')
    case 'largeArchive': return t('The backup exceeds the 16 GB limit.', '备份超过 16 GB 限制。')
    case 'downloadSize': return t('The file changed or the download was incomplete. Refresh the list and try again.', '文件已变更或下载不完整，请刷新列表后重试。')
    case 'busy': return t('A WebDAV transfer is in progress.', 'WebDAV 正在传输中。')
    case 'interrupted': return t('The last backup was interrupted.', '上次备份已中断。')
    case 'packing': return t('Could not create the backup archive. Check local storage.', '无法创建备份包，请检查本地存储空间。')
    case 'disk': return t('Could not write the temporary backup file.', '无法写入临时备份文件。')
    case 'unconfirmed': return t('Confirm the separate SayIt Local folder in Backup settings first.', '请先在备份设置中确认独立的 SayIt Local 文件夹。')
    case 'invalidSchedule': return t('Choose a backup interval and number of copies.', '请选择备份间隔和保留份数。')
    case 'invalid_backup': case 'original_backup': case 'backup_busy': return transferError(code)
    default: {
      const key = `webdav.error.${code}`
      return l(key) === key ? code : l(key)
    }
  }
}
