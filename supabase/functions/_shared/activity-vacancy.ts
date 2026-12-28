import { pickupGuestPriorityCutoff, sortPickupParticipants } from './pickup-priority.ts'
import { placePickupParticipants } from './pickup-placement.ts'
import { seasonPlanCoversDate } from './season-plan.ts'

// get_activity_page 不含主揪「補上」標記，計算正取／候補前先補進 page。
export async function attachGenderOverrides(supabase: any, page: any, activityDateId: number): Promise<void> {
  const [registrations, guests] = await Promise.all(
    ['registrations', 'registration_guests'].map(table => supabase.from(table).select('id').eq('activity_date_id', activityDateId).is('cancelled_at', null).not('gender_override_at', 'is', null))
  )
  if (registrations.error) throw registrations.error
  if (guests.error) throw guests.error
  page.gender_override_ids = [...(registrations.data || []), ...(guests.data || [])].map((row: { id: string }) => row.id)
}

type SessionParticipant = { name: string; ts: string; isGuest: boolean; isPickup: boolean; isSeason: boolean; gender: string | null; genderOverride: boolean }

function placeSession(page: any) {
  const { activity } = page
  const date = activity.selected_activity_date
  const overrides = new Set<string>(page.gender_override_ids || [])
  const participants: SessionParticipant[] = [
    ...(page.season_registrations || [])
      .filter(
        (registration: any) =>
          !registration.cancelled_at && registration.is_self_registration && seasonPlanCoversDate(registration.season_plan, date, activity.dates) && !(registration.leave_dates || []).includes(date)
      )
      .map((registration: any) => ({
        name: registration.display_name || '未提供姓名',
        ts: registration.rejoin_times?.[date] || registration.created_at,
        isGuest: false,
        isPickup: false,
        isSeason: true,
        gender: registration.member_gender || null,
        genderOverride: false,
      })),
    ...(page.pickup_registrations || []).flatMap((registration: any) => [
      ...(registration.is_self_registration && !registration.cancelled_at
        ? [
            {
              name: registration.display_name || '未提供姓名',
              ts: registration.created_at,
              isGuest: false,
              isPickup: true,
              isSeason: false,
              gender: registration.member_gender || null,
              genderOverride: overrides.has(registration.id),
            },
          ]
        : []),
      ...(registration.guests || [])
        .filter((guest: any) => !guest.cancelled_at)
        .map((guest: any) => ({
          name: guest.name || '群外',
          ts: guest.created_at || registration.created_at,
          isGuest: true,
          isPickup: true,
          isSeason: false,
          gender: guest.gender || null,
          genderOverride: overrides.has(guest.id),
        })),
    ]),
  ]
  const cutoff = pickupGuestPriorityCutoff(date, activity.pickup_open_days_before, activity.pickup_open_time)
  return placePickupParticipants(sortPickupParticipants(participants, cutoff), activity.single_capacity, date)
}

export function sessionVacancy(page: any): number {
  return Math.max(0, page.activity.single_capacity - placeSession(page).confirmed.length)
}

export function confirmedPickupNames(page: any): string[] {
  return placeSession(page)
    .confirmed.filter(participant => participant.isPickup)
    .map(participant => participant.name)
}
