import assert from 'node:assert/strict'
import test from 'node:test'
import { seasonLeaveRefundAmount } from './seasonPlan.js'

const activity = { season_fee_per_session: 100, ac_fee: 50, ac_months: ['2027-03'], season_include_ac: true }

test('開冷氣月份的請假場次連冷氣費一起退', () => {
  assert.equal(seasonLeaveRefundAmount('quarter', activity, ['2027-02-05', '2027-03-05', '2027-03-12']), 400)
})

test('季打費用不含冷氣時只退場地費', () => {
  assert.equal(seasonLeaveRefundAmount('quarter', { ...activity, season_include_ac: false }, ['2027-03-05']), 100)
})

test('沒有請假場次時退費為 0', () => {
  assert.equal(seasonLeaveRefundAmount('quarter', activity, []), 0)
})
