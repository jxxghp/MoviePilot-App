// 全屏形象在独立文档中查询 .v-card。仅映射上沿，保持同一卡片的 DOM 身份以便跟随滚动。
(() => {
  const edges = new Map()
  window.__mpPetSurfaces = rows => {
    const live = new Set()
    for (const [id, x, y, width] of rows) {
      if (![x, y, width].every(Number.isFinite) || y < 0 || y >= innerHeight) continue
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
        edge.setAttribute('aria-hidden', 'true')
        // 插件在上沿下方 2px 做命中测试。原生触摸热区仍只包含角色自身。
        edge.style.cssText = 'all:initial;position:fixed;display:block;height:4px;opacity:0;pointer-events:auto;z-index:1'
        document.body.appendChild(edge)
        edges.set(id, edge)
      }
      edge.style.left = start + 'px'
      edge.style.top = y + 'px'
      edge.style.width = span + 'px'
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
