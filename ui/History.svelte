<script lang="ts">
  import {onDestroy, untrack} from 'svelte'
  import {invoke} from '@tauri-apps/api/core'
  import {Download, Search} from '@lucide/svelte'
  import {app} from './desktop.svelte'
  import {dayTitle, exportRecords, groupDays, type Entry} from './records/history'
  import {Playback} from './records/playback.svelte'
  import RecordRow from './records/RecordRow.svelte'
  import Saved from './records/Saved.svelte'

  const l = $derived(app.l)
  const t = $derived(app.t)
  const locale = $derived(t('en', 'zh-CN'))
  const clock = $derived(new Intl.DateTimeFormat(locale, {hour: '2-digit', minute: '2-digit'}))
  const player = new Playback()
  const pageSize = 100
  let visibleCount = pageSize
  let rows = $state.raw<Entry[]>([])
  let more = $state(false)
  let loading = $state(false)
  let failure = $state('')
  let keyword = $state('')
  let favoriteOnly = $state(false)
  let allWidth = $state(0)
  let starredWidth = $state(0)
  let filter = $state.raw({keyword: '', favoriteOnly: false})
  let debounce: number | undefined
  let generation = 0
  const groups = $derived(groupDays(rows))
  const match = $derived(filter.keyword ? new RegExp(`(${filter.keyword.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')})`, 'iu') : null)
  let format = $state<'txt' | 'csv' | 'json'>('json')
  let exportDialog: HTMLDialogElement
  let exporting = $state(false)
  let saved = $state<string | null>(null)
  let canceled = $state(false)

  function applyFilter(starred: boolean) {
    clearTimeout(debounce)
    favoriteOnly = starred
    const search = keyword.trim()
    if (filter.keyword === search && filter.favoriteOnly === starred) return
    rows = []
    more = false
    visibleCount = pageSize
    filter = {keyword: search, favoriteOnly: starred}
  }

  async function load(append: boolean) {
    const request = ++generation
    if (append) visibleCount += pageSize
    loading = true
    failure = ''
    try {
      // One SELECT keeps the entire visible prefix and lookahead in the
      // same snapshot, even if a new dictation just moved the first row.
      const items = await invoke<Entry[]>('query_history', {...filter, offset: 0, limit: visibleCount + 1})
      if (request !== generation) return
      more = items.length > visibleCount
      if (more) items.pop()
      rows = items
    } catch (e) {
      if (request === generation) failure = String(e)
    } finally {
      if (request === generation) loading = false
    }
  }

  $effect(() => {
    app.historyVersion
    filter
    untrack(() => void load(false))
  })
  onDestroy(() => {
    ++generation
    clearTimeout(debounce)
    player.stop()
  })

  async function exportHistory() {
    exportDialog.close()
    exporting = true
    canceled = false
    saved = null
    try {
      saved = await exportRecords({...filter, format})
      canceled = !saved
    } catch (e) { app.error(e) }
    finally { exporting = false }
  }
</script>

<div class="page-title history-heading">
  <div class="inline">
    <h1>{l('history.title')}</h1>
    <div class="filters" role="group" aria-label={l('history.title')}>
      <span aria-hidden="true" style:width="{favoriteOnly ? starredWidth : allWidth}px" style:transform="translateX({favoriteOnly ? allWidth + 4 : 0}px)"></span>
      <button class="quiet" bind:clientWidth={allWidth} aria-pressed={!favoriteOnly} onclick={() => applyFilter(false)}>{l('history.filterAll')}</button>
      <button class="quiet" bind:clientWidth={starredWidth} aria-pressed={favoriteOnly} onclick={() => applyFilter(true)}>{l('history.filterFavorites')}</button>
    </div>
  </div>
  <div class="actions">
    <label class="search">
      <Search size={16}/>
      <input type="search" value={keyword} aria-label={l('history.searchPlaceholder')} placeholder={l('history.searchPlaceholder')}
        oninput={event => {
          keyword = event.currentTarget.value
          clearTimeout(debounce)
          debounce = window.setTimeout(() => applyFilter(favoriteOnly), 300)
        }} />
    </label>
    <button class="icon" aria-label={l('history.export')} title={l('history.export')} disabled={exporting}
      onclick={() => { applyFilter(favoriteOnly); exportDialog.showModal() }}><Download size={16}/></button>
  </div>
</div>

{#if !app.prefs!.historyEnabled}
  <p class="help">{t('New dictations are not being saved.', '新听写内容不会保存。')}</p>
{/if}
{#if saved}<Saved path={saved}/>{:else if canceled}<small role="status">{l('history.exportCanceled')}</small>{/if}
{#if failure}
  <div class="actions issue" role="alert">{failure}<button onclick={() => load(false)}>{l('common.retry')}</button></div>
{/if}
{#if !rows.length && !failure}
  <p class="empty">{l(loading ? 'common.loading' : filter.keyword ? 'history.emptyNoMatch' : favoriteOnly ? 'history.emptyFavorites' : 'history.empty')}</p>
{/if}
{#each groups as group (group.start)}
  <section class="group day">
    <h2>{dayTitle(group.start, locale)}</h2>
    {#each group.entries as entry (entry.id)}
      <RecordRow {entry} {player} {match} time={clock.format(entry.timestamp)}/>
    {/each}
  </section>
{/each}
{#if more}
  <div class="more"><button disabled={loading} onclick={() => load(true)}>{l(loading ? 'common.loading' : 'history.loadMore')}</button></div>
{/if}

<dialog bind:this={exportDialog} aria-labelledby="history-export">
  <div class="fields">
    <h2 id="history-export">{l('history.export')}</h2>
    <div class="row">
      <label for="format">{t('File format', '文件格式')}</label>
      <select id="format" bind:value={format}>
        <option value="json">JSON</option>
        <option value="csv">CSV</option>
        <option value="txt">{t('Plain text', '纯文本')} (.txt)</option>
      </select>
    </div>
    <small>{l(favoriteOnly ? 'history.filterFavorites' : 'history.filterAll')}{filter.keyword ? ` · ${filter.keyword}` : ''}</small>
    <div class="actions end">
      <button class="quiet" onclick={() => exportDialog.close()}>{l('common.cancel')}</button>
      <button class="primary" onclick={exportHistory}>{l('history.export')}</button>
    </div>
  </div>
</dialog>

<style>
  .history-heading {flex-wrap:wrap; margin-bottom:16px}
  .history-heading .inline {gap:16px}
  .filters {position:relative; display:flex; gap:4px; border:1px solid var(--border); border-radius:8px; padding:2px}
  .filters span {position:absolute; inset:2px auto 2px 2px; border-radius:6px; background:var(--active); transition:transform .18s ease-out,width .18s ease-out}
  .filters button {position:relative; min-height:24px; border:0; padding:4px 12px; font-size:12px; font-weight:400; line-height:16px; border-radius:6px; transition:background-color .16s,color .16s}
  .filters button[aria-pressed=true] {color:var(--text); background:transparent; font-weight:500}
  .search {display:flex; align-items:center; position:relative; color:var(--muted)}
  .search :global(svg) {position:absolute; left:8px; pointer-events:none}
  .search input {width:clamp(190px,26vw,256px); min-height:34px; padding:6px 12px 6px 32px; color:var(--text); border-radius:6px; font-weight:400}
  .day {padding:16px; margin-top:12px; overflow-anchor:none}
  .day h2 {margin:0 0 8px; font-weight:500; font-size:14px; line-height:20px; color:var(--muted)}
  .more {display:flex; justify-content:center; margin-top:16px}
  .issue {color:var(--danger); overflow-wrap:anywhere}
  dialog {width:360px; overflow-wrap:anywhere}
</style>
