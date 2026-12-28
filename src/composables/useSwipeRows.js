import { ref } from 'vue'

const SWIPE_OPEN_WIDTH = 72
const SWIPE_DIRECTION_THRESHOLD = 5

// 往左滑露出右側按鈕；getOpenWidth(index) 可依列決定滑開的寬度（例如有兩顆按鈕的列）。
export function useSwipeRows(canSwipe = () => true, getOpenWidth = () => SWIPE_OPEN_WIDTH) {
  const rowOffsets = ref({})
  const activeDrag = ref(null)

  function getOffset(index) {
    return rowOffsets.value[index] ?? 0
  }

  function closeRow(index) {
    delete rowOffsets.value[index]
  }

  function closeRows() {
    rowOffsets.value = {}
  }

  function resetRows() {
    closeRows()
    activeDrag.value = null
  }

  function rowStyle(index) {
    const drag = activeDrag.value
    return {
      transform: `translateX(${getOffset(index)}px)`,
      transition: drag?.index === index && drag.direction === 'h' ? 'none' : 'transform 0.25s ease',
    }
  }

  function onTouchStart(index, event) {
    if (!canSwipe()) return
    closeRows()
    const { clientX, clientY } = event.touches[0]
    activeDrag.value = { index, startX: clientX, startY: clientY, direction: null }
  }

  function onTouchMove(index, event) {
    const drag = activeDrag.value
    if (!canSwipe() || drag?.index !== index) return

    const dx = event.touches[0].clientX - drag.startX
    const dy = event.touches[0].clientY - drag.startY
    if (!drag.direction && (Math.abs(dx) > SWIPE_DIRECTION_THRESHOLD || Math.abs(dy) > SWIPE_DIRECTION_THRESHOLD)) {
      drag.direction = Math.abs(dx) >= Math.abs(dy) ? 'h' : 'v'
      return
    }

    if (drag.direction !== 'h') return
    event.preventDefault()
    rowOffsets.value[index] = Math.min(0, Math.max(dx, -getOpenWidth(index)))
  }

  function onTouchEnd(index) {
    const drag = activeDrag.value
    if (!canSwipe() || drag?.index !== index) return

    if (drag.direction === 'h') {
      const openWidth = getOpenWidth(index)
      rowOffsets.value[index] = getOffset(index) < -(openWidth / 2) ? -openWidth : 0
    }
    activeDrag.value = null
  }

  return { getOffset, closeRow, closeRows, resetRows, rowStyle, onTouchStart, onTouchMove, onTouchEnd }
}
