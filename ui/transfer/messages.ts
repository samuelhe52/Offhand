import {app} from '../desktop.svelte'

export type Selection = {mode:'full'|'settings'} | {mode:'selected'; groups:string[]; replacements:boolean; presets:string[]}
export type Progress = {phase:string; percent:number; processedBytes:number; totalBytes:number; processedFiles:number; totalFiles:number}

export function transferError(error:unknown) {
  const t = app.t
  switch (String(error)) {
    case 'invalid_backup': return t('Invalid, damaged or unsupported SayIt file. Choose a different backup.', 'SayIt 文件无效、损坏或不受支持，请选择其他备份。')
    case 'original_backup': return t('This backup is from the original SayIt (0.2.x), which this app does not support.', '此备份来自原版 SayIt（0.2.x），本应用不支持导入。')
    case 'backup_changed': return t('The backup or local data has changed. Select the file again to review it.', '备份文件或本机数据已更改，请重新选择文件并预览。')
    case 'backup_busy': return t('Wait for recording and other operations to finish, then preview again.', '请等待录音及其他操作完成，然后重新预览。')
    case 'backup_expired': return app.l('configTransfer.missingConfirmation')
    default: return String(error)
  }
}

export function bytes(n:number) {
  const unit = Math.min(3, Math.max(0, Math.floor(Math.log2(n || 1) / 10)))
  return `${(n / 1024**unit).toFixed(unit ? 1 : 0)} ${['B','KB','MB','GB'][unit]}`
}
