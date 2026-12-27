// 冷氣以月為單位開關：seasons.ac_months 存放開冷氣的月份（YYYY-MM）。
// 前端與 Edge Function 共用這份純規則；資料庫以 to_char(activity_date, 'YYYY-MM') = any(ac_months) 做相同判斷。
export const AC_MONTH_PATTERN = /^\d{4}-(0[1-9]|1[0-2])$/

export function acMonthOf(activityDate: string | null | undefined): string | null {
  const month = typeof activityDate === 'string' ? activityDate.slice(0, 7) : ''
  return AC_MONTH_PATTERN.test(month) ? month : null
}

// 活動日期實際涵蓋的月份，依時間排序且不重複。
export function acMonthsOfDates(dates: string[] | null | undefined): string[] {
  const months = new Set<string>()
  for (const date of dates || []) {
    const month = acMonthOf(date)
    if (month) months.add(month)
  }
  return [...months].sort()
}

export function isAcOnForDate(acMonths: string[] | null | undefined, activityDate: string | null | undefined): boolean {
  const month = acMonthOf(activityDate)
  return !!month && Array.isArray(acMonths) && acMonths.includes(month)
}

// 只保留活動日期涵蓋到的月份，避免移除日期後留下無效月份。
export function normalizeAcMonths(acMonths: string[] | null | undefined, dates: string[] | null | undefined): string[] {
  const selected = new Set(acMonths || [])
  return acMonthsOfDates(dates).filter(month => selected.has(month))
}
