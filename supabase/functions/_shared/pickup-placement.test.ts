import { placePickupParticipants, type PlacementEntry } from './pickup-placement.ts'

function assertEquals(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`)
}

type Entry = PlacementEntry & { name: string }
const DATE = '2027-01-09'
const entry = (name: string, gender: string | null, extra: Partial<Entry> = {}): Entry => ({ name, gender, ...extra })
const names = (entries: Entry[]) => entries.map(item => item.name)

Deno.test('the last seat waits for the gender that makes both counts even', () => {
  const list = [entry('a', 'male'), entry('b', 'male'), entry('c', 'male'), entry('d', 'female'), entry('e', 'male'), entry('f', 'male')]
  const placement = placePickupParticipants(list, 4, DATE)
  assertEquals(names(placement.confirmed), ['a', 'b', 'c', 'e'])
  assertEquals(names(placement.waitlisted), ['d', 'f'])
  assertEquals(names([...placement.genderHeld]), ['d'])
})

Deno.test('the seat stays open while only the other gender is waiting', () => {
  const placement = placePickupParticipants([entry('a', 'male'), entry('b', 'male'), entry('c', 'male'), entry('d', 'female')], 4, DATE)
  assertEquals(names(placement.confirmed), ['a', 'b', 'c'])
  assertEquals(names([...placement.genderHeld]), ['d'])
})

Deno.test('an organizer override or a season member takes the last seat regardless of gender', () => {
  const base = [entry('a', 'male'), entry('b', 'male'), entry('c', 'male')]
  assertEquals(names(placePickupParticipants([...base, entry('d', 'female', { genderOverride: true })], 4, DATE).confirmed), ['a', 'b', 'c', 'd'])
  assertEquals(names(placePickupParticipants([...base, entry('d', 'female', { isSeason: true })], 4, DATE).confirmed), ['a', 'b', 'c', 'd'])
})

Deno.test('order alone decides when the rule cannot be judged', () => {
  const list = [entry('a', 'male'), entry('b', 'male'), entry('c', 'male'), entry('d', 'female')]
  // 生效日之前的場次
  assertEquals(names(placePickupParticipants(list, 4, '2026-12-27').confirmed), ['a', 'b', 'c', 'd'])
  // 有人未填性別
  assertEquals(names(placePickupParticipants([entry('a', null), ...list.slice(1)], 4, DATE).confirmed), ['a', 'b', 'c', 'd'])
  // 名額是單數
  assertEquals(names(placePickupParticipants(list.slice(0, 3), 3, DATE).confirmed), ['a', 'b', 'c'])
  // 沒有名額上限
  assertEquals(placePickupParticipants(list, null, DATE).waitlisted.length, 0)
})
