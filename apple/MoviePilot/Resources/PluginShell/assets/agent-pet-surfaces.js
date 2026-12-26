// 全屏形象在独立文档中采样 .v-card 内部，落在上沿。复用节点以便跟随滚动。
(() => {
  const edges = new Map()
  const layer = document.createElement('div')
  layer.setAttribute('aria-hidden', 'true')
  layer.style.cssText = 'position:fixed;inset:0;overflow:hidden;pointer-events:none'
  window.__mpPetSurfaces = rows => {
    // 卡片层排在角色之前，重叠时点击和拖动仍优先命中角色。
    const stage = document.querySelector('.mp-shell-mount-stage') || document.body
    if (layer.parentElement !== stage) stage.prepend(layer)
    const live = new Set()
    for (const [id, x, y, width, height = 4] of rows) {
      if (![x, y, width, height].every(Number.isFinite) || height <= 0 || y < 0 || y >= innerHeight) continue
      const left = Math.max(0, x)
      const right = Math.min(innerWidth, x + width)
      // 插件要求站立面至少 120 CSS px。窄海报以可见中心补宽，排除屏幕边缘的碎片。
      const visibleWidth = right - left
      if (visibleWidth < 64 || (visibleWidth < 120 && visibleWidth < width / 2)) continue
      const span = Math.min(innerWidth, Math.max(120, visibleWidth))
      const start = Math.max(0, Math.min(innerWidth - span, (left + right - span) / 2))
      live.add(id)
      let edge = edges.get(id)
      if (!edge) {
        edge = document.createElement('div')
        edge.className = 'v-card'
        // 使用绝对定位，避免插件把靠近屏幕底部的宽卡片当作固定底栏。
        edge.style.cssText = 'all:initial;position:absolute;display:block;opacity:0;pointer-events:auto'
        layer.appendChild(edge)
        edges.set(id, edge)
      }
      edge.style.left = start + 'px'
      edge.style.top = y + 'px'
      edge.style.width = span + 'px'
      edge.style.height = Math.min(height, innerHeight - y) + 'px'
      // 大卡片包含其他卡片时，保留下方卡片上沿的命中优先级。
      edge.style.zIndex = Math.floor(y)
    }
    for (const [id, edge] of edges) {
      if (!live.has(id)) {
        edge.remove()
        edges.delete(id)
      }
    }
    window.dispatchEvent(new Event('scroll'))
  }
})()
