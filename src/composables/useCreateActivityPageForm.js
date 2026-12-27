import { computed, reactive, ref, watch } from 'vue'
import { createActivityFormDefaults, getActivityFormErrors } from '~/utils/activityForm'
import { addTaiwanDays } from '~/utils/taiwanDate'
import { SEASON_PLAN_LATE_QUARTER, SEASON_PLAN_QUARTER, seasonPlanDates, seasonPlanMonthRange } from '~/utils/seasonPlan'
import { acMonthsOfDates, isAcOnForDate } from '../../supabase/functions/_shared/ac-months.ts'

const capacityOptions = ['unlimited', ...Array.from({ length: 18 }, (_, index) => String(index + 1))]
const dayBeforeOptions = Array.from({ length: 7 }, (_, index) => `前 ${index + 1} 天`)

export function useCreateActivityPageForm({ isPopulatingForm }) {
  const form = reactive(createActivityFormDefaults())
  const selectedDates = ref([])
  const seasonEnabled = ref(true)
  const isSeasonDisabledNoteAlert = ref(false)
  const errorFields = ref(new Set())

  const isSeasonAvailabilityDisabled = computed(() => selectedDates.value.length > 0 && selectedDates.value.length < 4)
  const quarterDates = computed(() => seasonPlanDates(SEASON_PLAN_QUARTER, selectedDates.value))
  const lateQuarterDates = computed(() => seasonPlanDates(SEASON_PLAN_LATE_QUARTER, selectedDates.value))
  const isLateQuarterAvailable = computed(() => lateQuarterDates.value.length > 0)
  const lateQuarterRangeLabel = computed(() => seasonPlanMonthRange(lateQuarterDates.value))

  // 冷氣以月為單位：選項是活動日期涵蓋的月份，跨年時標示年份以免混淆。
  const acMonthOptions = computed(() => {
    const months = acMonthsOfDates(selectedDates.value)
    const spansYears = new Set(months.map(month => month.slice(0, 4))).size > 1
    return months.map(month => {
      const [year, monthNumber] = month.split('-').map(Number)
      return {
        value: month,
        label: spansYears ? `${year}/${monthNumber}月` : `${monthNumber}月`,
        sessionCount: selectedDates.value.filter(date => date.startsWith(month)).length,
        enabled: form.acMonths.includes(month),
      }
    })
  })
  const acSessionCount = computed(() => acMonthOptions.value.reduce((sum, option) => sum + (option.enabled ? option.sessionCount : 0), 0))

  // 後季沿用一季單價，只是場次不同；冷氣費只計入開冷氣月份的場次。
  function seasonFeeTotal(feePerSession, dates) {
    if (!dates.length) return ''
    const base = Number(feePerSession || 0)
    const ac = form.seasonIncludeAc ? Number(form.acFee || 0) : 0
    return String(dates.reduce((sum, date) => sum + base + (isAcOnForDate(form.acMonths, date) ? ac : 0), 0))
  }

  const seasonFee = computed(() => seasonFeeTotal(form.seasonSingleFee, quarterDates.value))
  const seasonFeeDigits = computed(() => Math.max(seasonFee.value.length, 1))
  const lateSeasonFee = computed(() => seasonFeeTotal(form.seasonSingleFee, lateQuarterDates.value))

  watch(
    () => form.activityStartTime,
    startTime => {
      if (isPopulatingForm.value || !startTime || form.activityEndTime) return
      const [h, m] = startTime.split(':').map(Number)
      const endH = (h + 3) % 24
      form.activityEndTime = `${String(endH).padStart(2, '0')}:${String(m).padStart(2, '0')}`
      clearError('activityEndTime')
    }
  )

  watch(selectedDates, dates => {
    if (isPopulatingForm.value) return
    clearError('activityDates')
    isSeasonDisabledNoteAlert.value = false

    if (dates.length > 0) {
      form.seasonOpenDate = addTaiwanDays(dates[0], -30)
      clearError('seasonOpenDate')
    }

    if (lateQuarterDates.value.length > 0) {
      form.seasonLateOpenDate = addTaiwanDays(lateQuarterDates.value[0], -30)
      clearError('seasonLateOpenDate')
    } else {
      form.seasonLateEnabled = false
    }

    if (isSeasonAvailabilityDisabled.value) {
      seasonEnabled.value = false
    }
  })

  function toggleSeason() {
    if (isSeasonAvailabilityDisabled.value) {
      isSeasonDisabledNoteAlert.value = true
      return
    }
    seasonEnabled.value = !seasonEnabled.value
  }

  function toggleAcMonth(month) {
    form.acMonths = form.acMonths.includes(month) ? form.acMonths.filter(value => value !== month) : [...form.acMonths, month].sort()
  }

  function setAllAcMonths(enabled) {
    form.acMonths = enabled ? acMonthOptions.value.map(option => option.value) : []
  }

  function toggleLateSeason() {
    if (!isLateQuarterAvailable.value) return
    form.seasonLateEnabled = !form.seasonLateEnabled
  }

  function setChoice(field, value) {
    form[field] = value
    clearError(field)
  }

  function isError(field) {
    return errorFields.value.has(field)
  }

  function clearError(field) {
    errorFields.value.delete(field)
  }

  function validateForm() {
    errorFields.value = getActivityFormErrors(form, selectedDates.value, seasonEnabled.value)
    return errorFields.value.size === 0
  }

  return {
    form,
    selectedDates,
    seasonEnabled,
    isSeasonDisabledNoteAlert,
    capacityOptions,
    dayBeforeOptions,
    isSeasonAvailabilityDisabled,
    seasonFee,
    seasonFeeDigits,
    lateSeasonFee,
    isLateQuarterAvailable,
    lateQuarterRangeLabel,
    acMonthOptions,
    acSessionCount,
    toggleAcMonth,
    setAllAcMonths,
    toggleSeason,
    toggleLateSeason,
    setChoice,
    isError,
    clearError,
    validateForm,
  }
}
