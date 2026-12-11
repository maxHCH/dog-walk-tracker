// deno test supabase/functions/ai-report/period_test.ts
import { assertEquals } from 'jsr:@std/assert@1'
import { addDays, analysisPeriod, localDate, monthWindow, safeTimeZone, startOfDay } from './period.ts'

Deno.test('台北早上 7 點仍算當地的今天（UTC 還是前一天）', () => {
  assertEquals(localDate('2026-12-10T23:00:00Z', 'Asia/Taipei'), '2026-12-11')
  assertEquals(localDate('2026-12-10T23:00:00Z', 'UTC'), '2026-12-10')
})

Deno.test('當地午夜換算成 UTC', () => {
  assertEquals(startOfDay('2026-12-01', 'Asia/Taipei'), '2026-11-30T16:00:00.000Z')
  assertEquals(startOfDay('2026-07-01', 'America/New_York'), '2026-07-01T04:00:00.000Z') // 夏令 -4
  assertEquals(startOfDay('2026-12-01', 'America/New_York'), '2026-12-01T05:00:00.000Z') // 冬令 -5
})

Deno.test('近 30 天含今天', () => {
  const p = analysisPeriod(new Date('2026-12-11T04:00:00Z'), 'Asia/Taipei', 30)
  assertEquals(p, { start: '2026-11-12', end: '2026-12-11', sinceIso: '2026-11-11T16:00:00.000Z' })
})

Deno.test('每月配額：月初起算、下個月 1 號重置（含跨年）', () => {
  assertEquals(monthWindow(new Date('2026-12-31T20:00:00Z'), 'Asia/Taipei'), {
    // 台北已經是 1 月 1 日凌晨
    monthStartIso: '2026-12-31T16:00:00.000Z',
    nextMonth: '2027-02-01',
  })
  assertEquals(monthWindow(new Date('2026-12-11T04:00:00Z'), 'Asia/Taipei').nextMonth, '2027-01-01')
})

Deno.test('日期運算與不合法時區', () => {
  assertEquals(addDays('2026-03-01', -1), '2026-02-28')
  assertEquals(safeTimeZone('Not/AZone'), 'UTC')
  assertEquals(safeTimeZone(undefined), 'UTC')
})
