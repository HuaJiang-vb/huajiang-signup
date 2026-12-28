// 臨打名單的正取／候補規則，前端與 Edge Function 共用。
// 名單先依 sortPickupParticipants 排好，再依序分配名額：
// 男女人數都要是雙數（兩隊男女平均），所以最後 1 個名額只留給能讓男女都成雙的性別；
// 性別不符的人排在候補，名額繼續留給後面符合性別的人。
// 季打成員不受限制；主揪按「補上」的人（genderOverride）也不受限制。

// 規則從這一天（上線日）起的場次生效；更早、已結束的場次維持純照順序，歷史名單不會被改動。
export const GENDER_BALANCE_START_DATE = '2026-12-28'

export type PlacementEntry = {
  gender?: string | null
  isSeason?: boolean
  genderOverride?: boolean
}

export type PickupPlacement<T> = {
  confirmed: T[]
  waitlisted: T[]
  // 因性別不符而候補的人；最後 1 個名額還空著時主揪可以把他補上。
  genderHeld: Set<T>
}

function isBinaryGender(gender: string | null | undefined): gender is 'male' | 'female' {
  return gender === 'male' || gender === 'female'
}

export function placePickupParticipants<T extends PlacementEntry>(sortedEntries: T[], capacity: number | null | undefined, activityDate: string | null | undefined): PickupPlacement<T> {
  const limit = Number(capacity) > 0 ? Number(capacity) : Infinity
  // 名額是單數時男女不可能都成雙，無法判斷就不限制。
  const balanceGenders = Number.isFinite(limit) && limit % 2 === 0 && !!activityDate && activityDate >= GENDER_BALANCE_START_DATE
  const confirmed: T[] = []
  const waitlisted: T[] = []
  const genderHeld = new Set<T>()
  let male = 0
  let female = 0
  let hasUnknownGender = false

  for (const entry of sortedEntries) {
    if (confirmed.length >= limit) {
      waitlisted.push(entry)
      continue
    }
    const isLastSeat = limit - confirmed.length === 1
    if (balanceGenders && isLastSeat && !hasUnknownGender && !entry.isSeason && !entry.genderOverride && isBinaryGender(entry.gender)) {
      const maleAfter = male + (entry.gender === 'male' ? 1 : 0)
      const femaleAfter = female + (entry.gender === 'female' ? 1 : 0)
      if (maleAfter % 2 !== 0 || femaleAfter % 2 !== 0) {
        waitlisted.push(entry)
        genderHeld.add(entry)
        continue
      }
    }
    confirmed.push(entry)
    if (entry.gender === 'male') male++
    else if (entry.gender === 'female') female++
    else hasUnknownGender = true
  }

  return { confirmed, waitlisted, genderHeld }
}
