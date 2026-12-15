/** 本地自然周中的日期和用于匹配服务端排期的日期键。 */
export interface SubscribeCalendarDay {
  date: Date;
  key: string;
  weekday: string;
}

/** 查询窗口从周日开始，截止日期为下周日且不包含当天。 */
export interface SubscribeCalendarWeek {
  start: string;
  end: string;
  days: SubscribeCalendarDay[];
}

/** 以本地日历的日为单位位移，跨夏令时仍落在正确日期。 */
export function calendarDateAfter(date: Date, days: number = 0): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() + days, 12);
}

/** 依据设备本地日历生成后端采用的日期键。 */
export function calendarDateKey(date: Date): string {
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${date.getFullYear()}-${month}-${day}`;
}

/** 依据选中的日期计算周日至周六的日期条与后端查询窗口。 */
export function subscribeCalendarWeek(date: Date): SubscribeCalendarWeek {
  const sunday = calendarDateAfter(date, -date.getDay());
  const weekdays = ['日', '一', '二', '三', '四', '五', '六'];
  const days: SubscribeCalendarDay[] = [];
  for (let offset = 0; offset < weekdays.length; offset++) {
    const day = calendarDateAfter(sunday, offset);
    days.push({ date: day, key: calendarDateKey(day), weekday: weekdays[offset] });
  }
  return { start: calendarDateKey(sunday), end: calendarDateKey(calendarDateAfter(sunday, 7)), days };
}
