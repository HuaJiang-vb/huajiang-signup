import { isAcOnForDate } from './ac-months.ts'
import { SEASON_PLAN_LATE_QUARTER, SEASON_PLAN_QUARTER, seasonPlanDates } from './season-plan.ts'

// 後季沿用一季的單場費用，只有涵蓋的場次數不同。
// 冷氣費只計入開冷氣月份（acMonths）的場次；半年方案已停用，總額僅為相容舊資料而保留。
export function calculateSeasonTotals(dates: string[], seasonFee: number, halfYearFee: number, acFee: number, includesAc: boolean, acMonths: string[] = []) {
  const sortedDates = [...new Set(dates)].sort()
  const total = (planDates: string[], feePerSession: number) => planDates.reduce((sum, activityDate) => sum + feePerSession + (includesAc && isAcOnForDate(acMonths, activityDate) ? acFee : 0), 0)

  return {
    quarter: total(seasonPlanDates(SEASON_PLAN_QUARTER, sortedDates), seasonFee),
    lateQuarter: total(seasonPlanDates(SEASON_PLAN_LATE_QUARTER, sortedDates), seasonFee),
    halfYear: total(sortedDates, halfYearFee),
  }
}
