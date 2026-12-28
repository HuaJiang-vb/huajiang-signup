import { addTaiwanDays, getTaiwanWeekday, parseTaiwanDateTime } from '~/utils/taiwanDate'

// 與 Edge Function _shared/pickup-priority.ts 相同的規則：
// 臨打開放報名後的前 2 小時內報名的人，群內成員排在群外朋友前面；
// 之後才報名的人一律依報名時間排在後面，不分群內外。
const PRIORITY_WINDOW_MS = 2 * 60 * 60 * 1000
// 2 小時規則只適用這個時間點之後才開放報名的場次；更早開放（或沒有設定開放時間）的場次
// 維持舊規則：優先到開放後第一個星期二 23:59。
const SHORT_PRIORITY_OPEN_FROM = parseTaiwanDateTime('2026-10-04', '12:00')
const TUESDAY = 2
const FRIDAY = 5
// 規則從 10 月的場次開始生效；之前的場次維持原本純照報名時間排序，舊名單顯示不變。
const GUEST_PRIORITY_START_DATE = '2026-10-01'
// 群內優先暫時取消：這個時間點之後才開放報名的場次（沒有設定開放時間就看活動日）一律依報名時間排序；
// 已經開放的場次維持原本的排序，名單不會變動。要恢復規則時把這個常數設回 null。
const GUEST_PRIORITY_PAUSED_FROM = parseTaiwanDateTime('2026-12-28', '00:00')

// 臨打開放報名後的第一個星期二 23:59。
function firstTuesdayCutoff(activityDate, pickupOpenDaysBefore) {
  if (!activityDate || activityDate < GUEST_PRIORITY_START_DATE) return null
  let cutoffDate
  if (pickupOpenDaysBefore != null && pickupOpenDaysBefore !== '') {
    const openDate = addTaiwanDays(activityDate, -Number(pickupOpenDaysBefore))
    cutoffDate = addTaiwanDays(openDate, (TUESDAY - getTaiwanWeekday(openDate) + 7) % 7)
  } else {
    cutoffDate = addTaiwanDays(activityDate, -((getTaiwanWeekday(activityDate) - TUESDAY + 7) % 7 || 7))
  }
  return parseTaiwanDateTime(addTaiwanDays(cutoffDate, 1), '00:00')
}

export function pickupGuestPriorityCutoff(activityDate, pickupOpenDaysBefore, pickupOpenTime) {
  if (!activityDate || activityDate < GUEST_PRIORITY_START_DATE) return null
  if (pickupOpenDaysBefore != null && pickupOpenDaysBefore !== '' && pickupOpenTime) {
    const openAt = parseTaiwanDateTime(addTaiwanDays(activityDate, -Number(pickupOpenDaysBefore)), pickupOpenTime)
    if (GUEST_PRIORITY_PAUSED_FROM && openAt >= GUEST_PRIORITY_PAUSED_FROM) return null
    if (openAt >= SHORT_PRIORITY_OPEN_FROM) return new Date(openAt.getTime() + PRIORITY_WINDOW_MS)
  } else if (GUEST_PRIORITY_PAUSED_FROM && parseTaiwanDateTime(activityDate, '00:00') >= GUEST_PRIORITY_PAUSED_FROM) {
    return null
  }
  return firstTuesdayCutoff(activityDate, pickupOpenDaysBefore)
}

// 群內成員平常最多帶 1 位群外朋友，開放日之後的第一個星期五 00:00 起可以再多帶 1 位。
// 與資料庫 pickup_second_guest_cutoff、Edge Function _shared/pickup-priority.ts 相同。
export const MEMBER_GUEST_LIMIT = 1
export const MEMBER_GUEST_LIMIT_AFTER_SECOND_GUEST_CUTOFF = 2

export function pickupSecondGuestCutoff(activityDate, pickupOpenDaysBefore) {
  if (!activityDate || activityDate < GUEST_PRIORITY_START_DATE) return null
  let cutoffDate
  if (pickupOpenDaysBefore != null && pickupOpenDaysBefore !== '') {
    const openDate = addTaiwanDays(activityDate, -Number(pickupOpenDaysBefore))
    cutoffDate = addTaiwanDays(openDate, ((FRIDAY - getTaiwanWeekday(openDate) + 6) % 7) + 1)
  } else {
    cutoffDate = addTaiwanDays(activityDate, -((getTaiwanWeekday(activityDate) - FRIDAY + 7) % 7 || 7))
  }
  return parseTaiwanDateTime(cutoffDate, '00:00')
}

export function memberGuestLimit(activityDate, pickupOpenDaysBefore, now = new Date()) {
  const cutoff = pickupSecondGuestCutoff(activityDate, pickupOpenDaysBefore)
  return cutoff && now >= cutoff ? MEMBER_GUEST_LIMIT_AFTER_SECOND_GUEST_CUTOFF : MEMBER_GUEST_LIMIT
}

// entries 需帶 _ts（報名時間）與 isGuest；回傳排序後的新陣列。
export function sortPickupParticipants(entries, cutoff) {
  const cutoffTime = cutoff ? cutoff.getTime() : null
  const rank = entry => {
    const time = new Date(entry._ts).getTime()
    if (cutoffTime === null || !(time < cutoffTime)) return [2, time]
    return [entry.isGuest ? 1 : 0, time]
  }
  return entries
    .map(entry => ({ entry, key: rank(entry) }))
    .sort((a, b) => a.key[0] - b.key[0] || a.key[1] - b.key[1])
    .map(({ entry }) => entry)
}

// 回傳「因為群內優先而排到群外朋友前面」的 entries：優先時段內報名的群內成員，
// 而且有群外朋友比他更早報名。
export function priorityPromotedParticipants(entries, cutoff) {
  if (!cutoff) return new Set()
  const cutoffTime = cutoff.getTime()
  const timeOf = entry => new Date(entry._ts).getTime()
  const earliestGuestTime = Math.min(...entries.filter(entry => entry.isGuest && timeOf(entry) < cutoffTime).map(timeOf))
  return new Set(entries.filter(entry => !entry.isGuest && timeOf(entry) < cutoffTime && timeOf(entry) > earliestGuestTime))
}
