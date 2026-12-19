export function moved<T>(list:T[], from:number, to:number) {
  const result = list.slice()
  result.splice(to,0,...result.splice(from,1))
  return result
}

// Early data had no IDs. Stable keys keep drafts attached to the same row until saved.
export function identified<T extends {id:string}>(list:T[], prefix:string):T[] {
  const used = new Set<string>()
  return list.map((row,index) => {
    let id = row.id || `${prefix}_${index}`
    while(used.has(id)) id += '_'
    used.add(id)
    return id === row.id ? row : {...row,id}
  })
}
