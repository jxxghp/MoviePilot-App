import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';

/** 插件公开标识与系统数值通知标识的持久映射，不保存标题、正文或认证信息。 */
interface PluginNotificationIdentity {
  key: string;
  notificationId: number;
}

/** 统一立即通知和系统代理提醒的身份及替换顺序，跨桥实例和进程重启保持隔离。 */
export class HarmonyPluginNotificationService {
  private static readonly PREFERENCES_NAME = 'mp_plugin_notifications_v1';
  private static readonly IDENTITIES_KEY = 'identities';
  // 已发布旧版使用 0..999999 的哈希 ID；新身份不可覆盖升级后仍展示的旧通知。
  private static readonly MIN_NOTIFICATION_ID = 1000000;
  private static readonly MAX_NOTIFICATION_ID = 2147483647;
  private static queue: Promise<void> = Promise.resolve();

  /** 系统代理与普通通知是独立能力，缺少代理时仍允许立即发布。 */
  static isReminderSupported(): boolean {
    return canIUse('SystemCapability.Notification.ReminderAgent');
  }

  /** 串行化身份分配和系统提交，失败不阻塞随后其它插件的合法请求。 */
  static submit(
    context: common.UIAbilityContext,
    key: string,
    title: string,
    body: string,
    delaySec: number,
    publishImmediate: (request: notificationManager.NotificationRequest) => Promise<void>
  ): Promise<void> {
    const work = HarmonyPluginNotificationService.queue.then(() =>
      HarmonyPluginNotificationService.submitSerial(context, key, title, body, delaySec, publishImmediate));
    HarmonyPluginNotificationService.queue = work.then((): void => {}, (): void => {});
    return work;
  }

  /** 先持久化无碰撞身份，再替换该身份的旧提醒；成功回执只在系统接纳之后返回。 */
  private static async submitSerial(
    context: common.UIAbilityContext,
    key: string,
    title: string,
    body: string,
    delaySec: number,
    publishImmediate: (request: notificationManager.NotificationRequest) => Promise<void>
  ): Promise<void> {
    try {
      const pref = preferences.getPreferencesSync(context, {
        name: HarmonyPluginNotificationService.PREFERENCES_NAME
      });
      const identities = HarmonyPluginNotificationService.readIdentities(
        String(pref.getSync(HarmonyPluginNotificationService.IDENTITIES_KEY, '[]')));
      let identity = identities.find((entry: PluginNotificationIdentity) => entry.key === key);
      const hasPreviousIdentity = identity !== undefined;
      if (!identity) {
        const nextId = identities.reduce((maximum: number, entry: PluginNotificationIdentity): number =>
          Math.max(maximum, entry.notificationId), HarmonyPluginNotificationService.MIN_NOTIFICATION_ID - 1) + 1;
        if (nextId > HarmonyPluginNotificationService.MAX_NOTIFICATION_ID) {
          throw new Error('插件通知标识空间已满');
        }
        identity = { key, notificationId: nextId };
        identities.push(identity);
        pref.putSync(HarmonyPluginNotificationService.IDENTITIES_KEY, JSON.stringify(identities));
      }
      // 每次提交前都确认映射落盘，先前 flush 失败留下的内存值不能冒充已持久化身份。
      await pref.flush();
      const notificationId = identity.notificationId;
      if (delaySec === 0) {
        // 先枚举确认旧安排可读取；系统接纳立即通知之后才撤销，发布失败保留旧提醒。
        const reminders: reminderAgentManager.ReminderInfo[] =
          hasPreviousIdentity && HarmonyPluginNotificationService.isReminderSupported()
            ? await reminderAgentManager.getAllValidReminders() : [];
        await publishImmediate({
          id: notificationId,
          content: {
            notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: { title, text: body || title }
          }
        });
        for (const reminder of reminders) {
          if (reminder.reminderReq.notificationId === notificationId) {
            try {
              await reminderAgentManager.cancelReminder(reminder.reminderId);
            } catch (error) {
              // 系统两步操作不具备事务性；撤销失败仍返回失败，不能报告已完整替换。
              if ((error as BusinessError).code !== 1700003) { throw error as Error; }
            }
          }
        }
        return;
      }
      // 定时到定时由系统按同 ID 替换，提交失败时保留旧安排。
      const reminder: reminderAgentManager.ReminderRequestTimer = {
        reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
        triggerTimeInSeconds: delaySec,
        title,
        content: body || title,
        notificationId,
        // 系统代理负责到期发送；普通通知音，避免默认闹钟持续响铃。
        ringDuration: 0,
        wantAgent: {
          pkgName: context.abilityInfo.bundleName,
          abilityName: context.abilityInfo.name
        }
      };
      await reminderAgentManager.publishReminder(reminder);
    } catch (error) {
      // 保留系统 BusinessError 的 code，由桥接调用方映射权限、额度和存储失败。
      throw error as Error;
    }
  }

  /** 损坏或重复的持久身份直接报错，避免重新分配后覆盖其它插件的通知。 */
  private static readIdentities(raw: string): PluginNotificationIdentity[] {
    const identities = JSON.parse(raw) as PluginNotificationIdentity[];
    if (!Array.isArray(identities)) {
      throw new Error('插件通知标识存储格式错误');
    }
    const keys: Set<string> = new Set<string>();
    const ids: Set<number> = new Set<number>();
    for (const identity of identities) {
      if (!identity || typeof identity.key !== 'string' || identity.key.length === 0 ||
        !Number.isInteger(identity.notificationId) || identity.notificationId < HarmonyPluginNotificationService.MIN_NOTIFICATION_ID ||
        identity.notificationId > HarmonyPluginNotificationService.MAX_NOTIFICATION_ID ||
        keys.has(identity.key) || ids.has(identity.notificationId)) {
        throw new Error('插件通知标识存储损坏');
      }
      keys.add(identity.key);
      ids.add(identity.notificationId);
    }
    return identities;
  }
}
