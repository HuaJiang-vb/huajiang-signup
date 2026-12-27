import assert from 'node:assert/strict'
import { registerHooks } from 'node:module'
import test from 'node:test'
import { ref } from 'vue'

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (!specifier.startsWith('~/')) return nextResolve(specifier, context)
    const path = specifier.slice(2)
    return nextResolve(new URL(`../${path}${path.endsWith('.js') ? '' : '.js'}`, import.meta.url).href, context)
  },
})

const { useSeasonPlanData } = await import('./useSeasonPlanData.js')

const dates = ['2027-01-08', '2027-01-15', '2027-02-05', '2027-03-05', '2027-03-12']

function quarterPlan(activity) {
  const plans = useSeasonPlanData(ref({ dates, season_enabled: true, season_fee_per_session: 100, ...activity }), ref([]), ref(new Date('2026-12-27T00:00:00+08:00')))
  return plans.value.find(plan => plan.plan === 'quarter')
}

test('冷氣月份的場次拆成冷氣小計，場地小計與冷氣小計加總等於總額', () => {
  const plan = quarterPlan({ season_total_fee: 600, ac_fee: 50, ac_months: ['2027-03'], season_include_ac: true })

  assert.equal(plan.acCount, 2)
  assert.equal(plan.acTotal, 100)
  assert.equal(plan.venueTotal, 500)
  assert.deepEqual(plan.acMonthLabels, ['3月'])
})

test('沒有開冷氣的月份或季打不含冷氣時沒有冷氣明細', () => {
  assert.equal(quarterPlan({ season_total_fee: 500, ac_fee: 50, ac_months: [] }).acCount, 0)
  assert.equal(quarterPlan({ season_total_fee: 500, ac_fee: 50, ac_months: ['2027-03'], season_include_ac: false }).acCount, 0)
})
