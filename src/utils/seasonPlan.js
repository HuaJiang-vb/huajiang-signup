import { isAcOnForDate } from '../../supabase/functions/_shared/ac-months.ts'
import { SEASON_PLAN_HALF_YEAR, SEASON_PLAN_LATE_QUARTER, SEASON_PLAN_QUARTER, normalizeSeasonPlan, seasonPlanDates } from '../../supabase/functions/_shared/season-plan.ts'

// 前端沿用同一份純規則；此檔只保留顯示用的標籤與月份範圍。
export {
  SEASON_PLAN_QUARTER,
  SEASON_PLAN_LATE_QUARTER,
  SEASON_PLAN_HALF_YEAR,
  normalizeSeasonPlan,
  seasonQuarterCutoff,
  seasonPlanCoversDate,
  seasonPlanCoversDateAtCutoff,
  seasonPlanDates,
  seasonPlansOverlap,
} from '../../supabase/functions/_shared/season-plan.ts'

const SEASON_PLAN_LABELS = {
  [SEASON_PLAN_QUARTER]: '一季',
  [SEASON_PLAN_LATE_QUARTER]: '後季',
  [SEASON_PLAN_HALF_YEAR]: '半年',
}

export function seasonPlanLabel(seasonPlan) {
  return SEASON_PLAN_LABELS[normalizeSeasonPlan(seasonPlan)]
}

// 例如 7-9月、10-12月，用於方案卡片與建立活動頁的說明文字。
export function seasonPlanMonthRange(dates) {
  const sorted = seasonPlanDates(SEASON_PLAN_HALF_YEAR, dates)
  if (!sorted.length) return ''

  const firstMonth = Number(sorted[0].split('-')[1])
  const lastMonth = Number(sorted[sorted.length - 1].split('-')[1])
  return firstMonth === lastMonth ? `${firstMonth}月` : `${firstMonth}-${lastMonth}月`
}

// 後季與一季共用單場費用，半年有獨立費率。
export function seasonFeePerSession(plan, activity) {
  return plan === SEASON_PLAN_HALF_YEAR ? activity?.season_half_year_fee_per_session : activity?.season_fee_per_session
}

// 請假退費：每場退季打單場費用；季打費用含冷氣時，開冷氣月份的場次連冷氣費一起退。
// 與季打總額的算法一致（見 SCHEMA.md「Air conditioning by month」），成員繳了多少就退多少。
export function seasonLeaveRefundAmount(plan, activity, leaveDates) {
  const fee = Number(seasonFeePerSession(plan, activity)) || 0
  const acFee = activity?.season_include_ac === false ? 0 : Number(activity?.ac_fee) || 0
  return (leaveDates || []).reduce((sum, date) => sum + fee + (isAcOnForDate(activity?.ac_months, date) ? acFee : 0), 0)
}
