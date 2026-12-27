import { computed } from 'vue'
import { evaluateSeasonPlans } from '../../supabase/functions/_shared/season-plan-eligibility.ts'
import { acMonthsOfDates, isAcOnForDate } from '../../supabase/functions/_shared/ac-months.ts'
import { SEASON_PLAN_HALF_YEAR, SEASON_PLAN_LATE_QUARTER, SEASON_PLAN_QUARTER, seasonPlanLabel, seasonPlanMonthRange } from '~/utils/seasonPlan'

const REASON_LABELS = {
  already_registered: '已報名',
  season_plan_overlap: '方案重疊',
  registration_closed: '已截止',
  season_plan_started: '已開打',
  registration_not_open: '尚未開放',
  season_plan_unavailable: '無法報名',
}

function planTotal(plan, activity) {
  if (plan === SEASON_PLAN_QUARTER) return activity?.season_total_fee || 0
  if (plan === SEASON_PLAN_LATE_QUARTER) return activity?.season_late_total_fee || 0
  return activity?.season_half_year_total_fee || 0
}

// 方案內開冷氣的場次與月份；季打不含冷氣或冷氣費為 0 時視為沒有冷氣費。
// 場地小計由總額扣掉冷氣小計推得，明細加總才會與資料庫算出的總額一致。
function planAcBreakdown(planDates, total, activity) {
  const acFee = activity?.season_include_ac === false ? 0 : Number(activity?.ac_fee) || 0
  const acDates = acFee > 0 ? planDates.filter(date => isAcOnForDate(activity?.ac_months, date)) : []
  const acTotal = Math.min(acDates.length * acFee, total)
  return {
    acFee,
    acCount: acDates.length,
    acTotal,
    acMonthLabels: acMonthsOfDates(acDates).map(month => `${Number(month.slice(5))}月`),
    venueTotal: total - acTotal,
  }
}

export function useSeasonPlanData(activityData, registeredPlans, nowTick) {
  return computed(() => {
    const activity = activityData.value
    // 半年方案已停用，不再出現在方案選單。
    return evaluateSeasonPlans(activity || {}, activity?.dates || [], registeredPlans.value, nowTick.value)
      .filter(plan => plan.plan !== SEASON_PLAN_HALF_YEAR)
      .map(plan => {
        const total = planTotal(plan.plan, activity)
        return {
          ...plan,
          name: seasonPlanLabel(plan.plan),
          count: plan.planDates.length,
          dateRange: seasonPlanMonthRange(plan.planDates),
          total,
          ...planAcBreakdown(plan.planDates, total, activity),
          feePerSession: plan.plan === SEASON_PLAN_HALF_YEAR ? activity?.season_half_year_fee_per_session || 0 : activity?.season_fee_per_session || 0,
          isRegistered: plan.reason === 'already_registered',
          unselectableReason: REASON_LABELS[plan.reason] || '',
          selectable: plan.reason === null,
        }
      })
  })
}
