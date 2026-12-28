import { seasonPlansOverlap } from './seasonPlan.js'

// 季打各期間各自編號、各自計算正取與候補。
export function getSeasonTabMembers(members, tabPlan, capacity) {
  if (!tabPlan) return members
  return members.filter(member => seasonPlansOverlap(member.seasonPlan, tabPlan)).map((member, index) => ({ ...member, status: index >= (capacity ?? Infinity) ? '候補' : undefined }))
}

export function getVacancyCount(activityType, capacity, members) {
  if (activityType === 'season' && (!capacity || capacity === 'unlimited')) return '∞'
  const confirmedCount = members.filter(member => !member.status).length
  return Math.max(0, (activityType === 'season' ? Number(capacity) : (capacity ?? 0)) - confirmedCount)
}

// 男女人數都要是雙數（兩隊男女平均）：把缺額拆成「要 1 男」「要 1 女」與「同性別成對」的名額。
// 有人未填性別或名額湊不成雙時無法判斷，回傳 null 不顯示。
export function getGenderNeeds(vacancy, genderCounts, confirmedCount) {
  if (!Number.isInteger(vacancy) || vacancy <= 0 || !genderCounts) return null
  const { male, female } = genderCounts
  if (male + female !== confirmedCount) return null
  const needMale = male % 2
  const needFemale = female % 2
  const sameGender = vacancy - needMale - needFemale
  if (sameGender < 0 || sameGender % 2 !== 0) return null
  return { male: needMale, female: needFemale, sameGender }
}

// 報名按鈕下方的缺額說明，例如「缺 1 男 1 女、同性別 2 人」。
export function formatGenderNeeds(needs) {
  if (!needs) return ''
  const single = [needs.male ? `${needs.male} 男` : '', needs.female ? `${needs.female} 女` : ''].filter(Boolean).join(' ')
  const pair = needs.sameGender ? `同性別 ${needs.sameGender} 人` : ''
  const text = [single, pair].filter(Boolean).join('、')
  return text ? `缺${single ? ' ' : ''}${text}` : ''
}
