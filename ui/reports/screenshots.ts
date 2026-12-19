import {app} from '../desktop.svelte'

export type Picture={file:File; preview:string}
export const countLimit=5
const mib=1024*1024
const mimeTypes=['image/png','image/jpeg','image/jpg','image/gif','image/webp']
export const accept=mimeTypes.join(',')

export async function addPictures(current:Picture[],selected:File[]):Promise<Picture[]>{
  const l=app.l
  if(current.length+selected.length>countLimit)throw l('diagnosticsReport.maxImages',{count:countLimit})
  let total=current.reduce((n,p)=>n+p.file.size,0)
  for(const file of selected){
    if(!file.size||!mimeTypes.includes(file.type))throw l('diagnosticsReport.notImage',{name:file.name})
    if(file.size>5*mib)throw l('diagnosticsReport.imageTooLarge',{name:file.name})
    total+=file.size
  }
  if(total>20*mib)throw l('diagnosticsReport.maxTotalSize')

  // Keep thumbnails, not base64 copies of every file. Decode in sequence so
  // selecting several large screenshots doesn't pin full-size bitmaps.
  const pictures=current.slice()
  const canvas=document.createElement('canvas')
  canvas.width=canvas.height=180
  const ctx=canvas.getContext('2d')!
  for(const file of selected){
    const bitmap=await createImageBitmap(file).catch(()=>null)
    if(!bitmap)throw l('diagnosticsReport.notImage',{name:file.name})
    try{
      if(bitmap.width>16384||bitmap.height>16384||bitmap.width*bitmap.height>32*mib)throw l('diagnosticsReport.imageValidationFailed')
      const side=Math.min(bitmap.width,bitmap.height)
      ctx.clearRect(0,0,180,180)
      ctx.drawImage(bitmap,(bitmap.width-side)/2,(bitmap.height-side)/2,side,side,0,0,180,180)
      pictures.push({file,preview:canvas.toDataURL('image/jpeg',.8)})
    }finally{bitmap.close()}
  }
  return pictures
}

export async function frame(form:{issueType:string;occurrence:string;description:string;server:string|null},pictures:Picture[]){
  const images=pictures.map(({file})=>({size:file.size,mime:file.type}))
  const header=JSON.stringify({...form,images})+'\n'
  return new Uint8Array(await new Blob([header,...pictures.map(pic=>pic.file)]).arrayBuffer())
}
