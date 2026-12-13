import type { Database, JournalEntry, PhotoRow, PoopLog, WalkSession } from '~/types/database'

// 歷史記錄資料層：抓近 N 天的散步＋便便，依「當地日期」分組。
// 便便依 session_id 掛回對應散步；找不到散步的便便（無 session 或跨日）
// 歸入當日的 strayPoops，確保每筆記錄都看得到。

/** 照片（私有 bucket，用 1 小時的 signed URL 顯示；網頁版只能看，新增要用 App） */
export interface PhotoView {
  id: string
  url: string
}

export interface PoopWithPhotos extends PoopLog {
  photos: PhotoView[]
}

export interface WalkWithPoops extends WalkSession {
  poops: PoopWithPhotos[]
  photos: PhotoView[]
}

export interface JournalWithPhotos extends JournalEntry {
  photos: PhotoView[]
}

export interface DayGroup {
  /** YYYY-MM-DD（當地） */
  date: string
  label: string
  walks: WalkWithPoops[]
  strayPoops: PoopWithPhotos[]
  journals: JournalWithPhotos[]
  walkCount: number
  poopCount: number
  abnormalCount: number
}

function localDateKey(iso: string): string {
  const d = new Date(iso)
  const y = d.getFullYear()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

const todayKey = () => localDateKey(new Date().toISOString())

type I18n = ReturnType<typeof useNuxtApp>['$i18n']

// i18n 由 composable 在 setup 時取得後傳入：fetchHistory 內 await 之後（SSR）拿不到 Nuxt context
function dayLabel(key: string, $i18n: I18n): string {
  if (key === todayKey()) return $i18n.t('time.today')
  const y = new Date()
  y.setDate(y.getDate() - 1)
  if (key === localDateKey(y.toISOString())) return $i18n.t('time.yesterday')
  const [yy, mm, dd] = key.split('-').map(Number)
  return new Intl.DateTimeFormat($i18n.localeProperties.value.language || 'en-US', { month: 'long', day: 'numeric', weekday: 'short' })
    .format(new Date(yy!, mm! - 1, dd!))
}

export function isAbnormalPoop(p: PoopLog): boolean {
  return p.consistency !== 'normal' || p.color !== 'brown'
}

export function useHistory() {
  const supabase = useSupabaseClient<Database>()
  const user = useSupabaseUser()
  const { $i18n } = useNuxtApp()

  /** 抓近 days 天並分組（只含已結束的散步，進行中的不列入歷史） */
  async function fetchHistory(days = 30): Promise<DayGroup[]> {
    if (!user.value) return []
    const since = new Date()
    since.setDate(since.getDate() - (days - 1))
    since.setHours(0, 0, 0, 0)
    const sinceIso = since.toISOString()

    const [walksRes, poopsRes, journalsRes] = await Promise.all([
      supabase.from('walk_sessions').select('*')
        .gte('started_at', sinceIso).not('ended_at', 'is', null)
        .order('started_at', { ascending: false }),
      supabase.from('poop_logs').select('*')
        .gte('logged_at', sinceIso).order('logged_at', { ascending: false }),
      supabase.from('journal_entries').select('*')
        .gte('logged_at', sinceIso).order('logged_at', { ascending: false }),
    ])
    if (walksRes.error) throw walksRes.error
    if (poopsRes.error) throw poopsRes.error
    // 日記與照片是附加資訊：讀不到（例如 migration 還沒跑）不該讓整個歷史頁壞掉
    const journalRows = journalsRes.error ? [] : (journalsRes.data ?? [])

    const photoMap = await fetchPhotos([
      ...(walksRes.data ?? []).map((w) => w.id),
      ...(poopsRes.data ?? []).map((p) => p.id),
      ...journalRows.map((j) => j.id),
    ])
    const photosOf = (id: string) => photoMap.get(id) ?? []

    const walks = walksRes.data ?? []
    const poops: PoopWithPhotos[] = (poopsRes.data ?? []).map((p) => ({ ...p, photos: photosOf(p.id) }))
    const journals: JournalWithPhotos[] = journalRows.map((j) => ({ ...j, photos: photosOf(j.id) }))

    // 便便依 session_id 分桶
    const bySession = new Map<string, PoopWithPhotos[]>()
    const claimedWalkIds = new Set(walks.map((w) => w.id))
    for (const p of poops) {
      if (p.session_id && claimedWalkIds.has(p.session_id)) {
        const bucket = bySession.get(p.session_id) ?? []
        bucket.push(p)
        bySession.set(p.session_id, bucket)
      }
    }
    const claimedPoopIds = new Set(
      [...bySession.values()].flat().map((p) => p.id),
    )

    // 依日期建立分組
    const groups = new Map<string, DayGroup>()
    const ensure = (key: string): DayGroup => {
      let g = groups.get(key)
      if (!g) {
        g = { date: key, label: dayLabel(key, $i18n), walks: [], strayPoops: [], journals: [], walkCount: 0, poopCount: 0, abnormalCount: 0 }
        groups.set(key, g)
      }
      return g
    }

    for (const w of walks) {
      const g = ensure(localDateKey(w.started_at))
      const wp = (bySession.get(w.id) ?? []).slice().sort((a, b) => a.logged_at.localeCompare(b.logged_at))
      g.walks.push({ ...w, poops: wp, photos: photosOf(w.id) })
      g.walkCount++
    }
    for (const p of poops) {
      if (claimedPoopIds.has(p.id)) continue
      ensure(localDateKey(p.logged_at)).strayPoops.push(p)
    }
    for (const j of journals) {
      ensure(localDateKey(j.logged_at)).journals.push(j)
    }
    // 統計每日便便數
    for (const g of groups.values()) {
      const all = [...g.walks.flatMap((w) => w.poops), ...g.strayPoops]
      g.poopCount = all.length
      g.abnormalCount = all.filter(isAbnormalPoop).length
    }

    // 依日期新→舊
    return [...groups.values()].sort((a, b) => b.date.localeCompare(a.date))
  }

  /**
   * 抓這些紀錄的照片並換成 signed URL，回傳「紀錄 id → 照片」。
   * id 很多時分批查，避免 URL 太長（.in() 會把 id 全放進網址）。
   */
  async function fetchPhotos(parentIds: string[]): Promise<Map<string, PhotoView[]>> {
    const result = new Map<string, PhotoView[]>()
    if (!parentIds.length) return result
    const rows: PhotoRow[] = []
    for (let i = 0; i < parentIds.length; i += 100) {
      const ids = parentIds.slice(i, i + 100)
      const { data, error } = await supabase.from('photos').select('*')
        .or(`walk_id.in.(${ids}),poop_id.in.(${ids}),journal_id.in.(${ids})`)
        .order('taken_at')
      if (error) return result
      rows.push(...(data ?? []))
    }
    if (!rows.length) return result

    const { data: signed } = await supabase.storage.from('photos')
      .createSignedUrls(rows.map((r) => r.storage_path), 3600)
    const urlByPath = new Map((signed ?? []).filter((s) => s.signedUrl).map((s) => [s.path, s.signedUrl]))
    for (const r of rows) {
      const url = urlByPath.get(r.storage_path)
      const parent = r.walk_id ?? r.poop_id ?? r.journal_id
      if (!url || !parent) continue
      const bucket = result.get(parent) ?? []
      bucket.push({ id: r.id, url })
      result.set(parent, bucket)
    }
    return result
  }

  /** 刪除散步（連帶便便由 FK ON DELETE CASCADE 清除） */
  async function deleteWalk(id: string): Promise<void> {
    // 照片的資料列會跟著 cascade 刪掉，但 Storage 的檔案不會，要先記下路徑自己刪
    const { data: poopIds } = await supabase.from('poop_logs').select('id').eq('session_id', id)
    const parentIds = [id, ...(poopIds ?? []).map((p) => p.id)]
    const { data: photos } = await supabase.from('photos').select('storage_path')
      .or(`walk_id.in.(${parentIds}),poop_id.in.(${parentIds})`)

    const { error } = await supabase.from('walk_sessions').delete().eq('id', id)
    if (error) throw error
    if (photos?.length) {
      await supabase.storage.from('photos').remove(photos.map((p) => p.storage_path))
    }
  }

  return { fetchHistory, deleteWalk }
}
