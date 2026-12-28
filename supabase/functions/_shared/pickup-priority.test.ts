import { pickupGuestPriorityCutoff, pickupSecondGuestCutoff, sortPickupParticipants } from './pickup-priority.ts'

function assertEquals(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`)
}

Deno.test('cutoff is two hours after pickup opens', () => {
  // 2026-10-11 提前 7 天（10/4）20:00 開放，群內優先到 22:00（台灣時間）。
  assertEquals(pickupGuestPriorityCutoff('2026-10-11', 7, '20:00:00')?.toISOString(), '2026-10-04T14:00:00.000Z')
})

Deno.test('dates that opened before 2026-10-04 12:00 keep the first Tuesday 23:59 cutoff', () => {
  // 2026-10-10 提前 7 天（10/3）20:00 開放，第一個星期二是 10/6。
  assertEquals(pickupGuestPriorityCutoff('2026-10-10', 7, '20:00:00')?.toISOString(), '2026-10-06T16:00:00.000Z')
  // 2026-10-11 當天 10:00 開放，仍早於生效時間。
  assertEquals(pickupGuestPriorityCutoff('2026-10-11', 7, '10:00:00')?.toISOString(), '2026-10-06T16:00:00.000Z')
})

Deno.test('activities without a pickup open time fall back to the Tuesday before the activity date', () => {
  assertEquals(pickupGuestPriorityCutoff('2026-10-17', null, null)?.toISOString(), '2026-10-13T16:00:00.000Z')
})

Deno.test('second guest cutoff is the first Friday 00:00 after the pickup open date', () => {
  // 2027-01-10 提前 10 天（12/31 星期四）開放，隔天星期五 1/1 00:00 起可帶第 2 位。
  assertEquals(pickupSecondGuestCutoff('2027-01-10', 10)?.toISOString(), '2026-12-31T16:00:00.000Z')
  // 2026-10-11 提前 7 天（10/4 星期日）開放，第一個星期五是 10/9。
  assertEquals(pickupSecondGuestCutoff('2026-10-11', 7)?.toISOString(), '2026-10-08T16:00:00.000Z')
  // 星期五當天開放（2026-10-09），要到下一個星期五 10/16。
  assertEquals(pickupSecondGuestCutoff('2026-10-16', 7)?.toISOString(), '2026-10-15T16:00:00.000Z')
  // 沒有設定開放時間：活動日前的星期五。
  assertEquals(pickupSecondGuestCutoff('2026-10-17', null)?.toISOString(), '2026-10-15T16:00:00.000Z')
  assertEquals(pickupSecondGuestCutoff('2026-09-27', 7), null)
})

Deno.test('activity dates before October 2026 keep pure time order', () => {
  assertEquals(pickupGuestPriorityCutoff('2026-09-27', 7, '20:00:00'), null)
})

Deno.test('member priority is paused for dates that open from 2026-12-28', () => {
  // 2027-01-10 提前 10 天（12/31）20:00 開放：暫停群內優先，純照報名時間。
  assertEquals(pickupGuestPriorityCutoff('2027-01-10', 10, '20:00:00'), null)
  // 2027-01-03 提前 10 天（12/24）20:00 開放：暫停前已開放，維持 2 小時優先。
  assertEquals(pickupGuestPriorityCutoff('2027-01-03', 10, '20:00:00')?.toISOString(), '2026-12-24T14:00:00.000Z')
  // 沒有設定開放時間：看活動日。
  assertEquals(pickupGuestPriorityCutoff('2027-01-09', null, null), null)
  assertEquals(pickupGuestPriorityCutoff('2026-12-27', null, null)?.toISOString(), '2026-12-22T16:00:00.000Z')
})

Deno.test('members registered before the cutoff come before guests; later signups keep time order', () => {
  const cutoff = new Date('2026-09-27T13:00:00.000Z')
  const sorted = sortPickupParticipants(
    [
      { id: 'guest-early', ts: '2026-09-27T12:01:00.000Z', isGuest: true },
      { id: 'member-before-cutoff', ts: '2026-09-27T12:30:00.000Z', isGuest: false },
      { id: 'guest-after-cutoff', ts: '2026-09-27T13:05:00.000Z', isGuest: true },
      { id: 'member-after-cutoff', ts: '2026-09-27T14:00:00.000Z', isGuest: false },
    ],
    cutoff
  )
  assertEquals(
    sorted.map(entry => entry.id),
    ['member-before-cutoff', 'guest-early', 'guest-after-cutoff', 'member-after-cutoff']
  )
})
