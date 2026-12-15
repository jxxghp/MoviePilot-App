/** 保存序列中暂时缺席的插件保留位置，新 ID 按当前列表次序追加。 */
export function mergeInstalledPluginOrder(saved: string[], installed: string[]): string[] {
  return Array.from(new Set(saved.concat(installed).filter((id: string) => id.length > 0)));
}

/** 可见插件填回原有槽位，筛选隐藏项与更新期间暂时缺席项不会移动。 */
export function replaceInstalledPluginSlots(order: string[], visible: string[], edited: string[]): string[] {
  const slots = new Set(visible);
  if (slots.size !== visible.length || edited.length !== visible.length || new Set(edited).size !== slots.size ||
    edited.some((id: string) => !slots.has(id))) { return order; }
  const current = order.filter((id: string) => slots.has(id));
  if (current.length !== visible.length || current.some((id: string, index: number) => id !== visible[index])) {
    return order;
  }
  let index = 0;
  return order.map((id: string) => slots.has(id) ? edited[index++] : id);
}
