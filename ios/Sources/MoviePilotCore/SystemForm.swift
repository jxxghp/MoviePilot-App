// 由 shared/forms/system.json 生成，请通过 tools/sync-all.py 同步。
/// 管理员高级设置的可编辑字段。
public enum SystemForm {
  public static let fields: [SystemField] = [
    SystemField(
      "常规与更新", "GLOBAL_IMAGE_CACHE", "全局图片缓存", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "APP_DOMAIN", "外网访问域名", "text", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "AUXILIARY_AUTH_ENABLE", "辅助认证", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "COMMUNITY_MEDALS_ENABLE", "社区勋章", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "BIG_MEMORY_MODE", "大内存模式", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "DB_WAL_ENABLE", "SQLiteWAL模式", "toggle", 0, 2_147_483_647, [], [], ["DB_TYPE"],
      ["sqlite"]),
    SystemField(
      "常规与更新", "MOVIEPILOT_AUTO_UPDATE", "检查稳定版本更新", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "MOVIEPILOT_UPDATE_DEV", "跟踪开发版本", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "AUTO_UPDATE_RESOURCE", "检查站点资源更新", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "常规与更新", "WALLPAPER", "登录壁纸", "text", 0, 2_147_483_647,
      ["tmdb", "bing", "mediaserver", "static", "customize", ""],
      ["TMDB", "必应", "媒体服务器", "静态图片", "自定义接口", "关闭"], [], []),
    SystemField(
      "常规与更新", "CUSTOMIZE_WALLPAPER_API_URL", "壁纸接口", "optional", 0, 2_147_483_647, [], [],
      ["WALLPAPER"], ["customize"]),
    SystemField(
      "常规与更新", "WALLPAPER_IMAGE_URL", "壁纸图片地址", "optional", 0, 2_147_483_647, [], [], ["WALLPAPER"],
      ["static"]),
    SystemField(
      "常规与更新", "WALLPAPER_ROTATION_INTERVAL", "轮换间隔", "integer", 0, 2_147_483_647,
      ["0", "15", "60", "300", "600", "1800", "3600", "21600", "43200", "86400"],
      ["不轮换", "15秒", "1分钟", "5分钟", "10分钟", "30分钟", "1小时", "6小时", "12小时", "1天"], [], []),
    SystemField(
      "常规与更新", "API_TOKEN", "API令牌（至少16字符）", "secret", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "网络与代理", "PROXY_HOST", "代理服务器", "secret", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "网络与代理", "GITHUB_PROXY", "GitHub代理", "secret", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "网络与代理", "PIP_PROXY", "PIP镜像源", "secret", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "网络与代理", "DOH_ENABLE", "启用DoH解析", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "网络与代理", "DOH_RESOLVERS", "解析服务器", "text", 0, 2_147_483_647, [], [], ["DOH_ENABLE"],
      ["true"]),
    SystemField(
      "网络与代理", "DOH_DOMAINS", "解析域名", "text", 0, 2_147_483_647, [], [], ["DOH_ENABLE"], ["true"]),
    SystemField(
      "网络与代理", "SECURITY_IMAGE_DOMAINS", "受信图片域名（逗号分隔）", "list", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "网络与代理", "IMAGE_PROXY_ALLOWED_PRIVATE_RANGES", "图片代理私网范围（逗号分隔）", "list", 0, 2_147_483_647, [],
      [], [], []),
    SystemField(
      "备份与清理", "DB_BACKUP_ENABLE", "自动备份数据库", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "备份与清理", "DB_BACKUP_ON_UPGRADE", "升级前备份", "toggle", 0, 2_147_483_647, [], [],
      ["DB_BACKUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DB_BACKUP_CRON", "备份周期（Cron）", "text", 0, 2_147_483_647, [], [],
      ["DB_BACKUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DB_BACKUP_PATH", "备份目录", "optional", 0, 2_147_483_647, [], [], ["DB_BACKUP_ENABLE"],
      ["true"]),
    SystemField(
      "备份与清理", "DB_BACKUP_RETENTION_DAYS", "备份保留天数", "integer", 0, 2_147_483_647, [], [],
      ["DB_BACKUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DB_BACKUP_MAX_COUNT", "最多保留份数", "integer", 0, 2_147_483_647, [], [],
      ["DB_BACKUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_ENABLE", "自动清理数据", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "备份与清理", "DATA_CLEANUP_MESSAGE_DAYS", "消息保留天数（0停用）", "integer", 0, 2_147_483_647, [], [],
      ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_DOWNLOAD_HISTORY_DAYS", "下载历史保留天数（0停用）", "integer", 0, 2_147_483_647,
      [], [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_SITE_USERDATA_DAYS", "站点流量保留天数（0停用）", "integer", 0, 2_147_483_647, [],
      [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_TRANSFER_HISTORY_DAYS", "整理历史保留天数（0停用）", "integer", 0, 2_147_483_647,
      [], [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_DOWNLOAD_FAILURE_DAYS", "下载失败保留天数（0停用）", "integer", 0, 2_147_483_647,
      [], [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_SUBSCRIBE_HISTORY_DAYS", "订阅历史保留天数（0停用）", "integer", 0, 2_147_483_647,
      [], [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_AGENT_CHAT_DAYS", "助手会话保留天数（0停用）", "integer", 0, 2_147_483_647, [], [],
      ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_AGENT_TASK_RUN_DAYS", "任务记录保留天数（0停用）", "integer", 0, 2_147_483_647, [],
      [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_OUTBOX_COMPLETED_DAYS", "已发消息保留天数（0停用）", "integer", 0, 2_147_483_647,
      [], [], ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "备份与清理", "DATA_CLEANUP_OUTBOX_DEAD_DAYS", "死信保留天数（0停用）", "integer", 0, 2_147_483_647, [], [],
      ["DATA_CLEANUP_ENABLE"], ["true"]),
    SystemField(
      "媒体与元数据", "RECOGNIZE_PLUGIN_FIRST", "插件优先识别", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "MEDIA_RECOGNIZE_SHARE", "共享媒体识别", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "META_CACHE_EXPIRE", "元数据缓存（小时）", "integer", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "TMDB_API_DOMAIN", "TMDB接口域名", "text", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "TMDB_API_KEY", "TMDB密钥", "secret", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "TMDB_IMAGE_DOMAIN", "TMDB图片域名", "text", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "TMDB_LOCALE", "TMDB语言", "text", 0, 2_147_483_647, ["zh", "zh-TW", "en"],
      ["简体中文", "繁体中文", "英语"], [], []),
    SystemField(
      "媒体与元数据", "BANGUMI_PROXY_ENABLE", "启用Bangumi代理", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "BANGUMI_API_DOMAIN", "Bangumi接口域名", "text", 0, 2_147_483_647, [], [],
      ["BANGUMI_PROXY_ENABLE"], ["true"]),
    SystemField(
      "媒体与元数据", "BANGUMI_IMAGE_DOMAIN", "Bangumi图片域名", "text", 0, 2_147_483_647, [], [],
      ["BANGUMI_PROXY_ENABLE"], ["true"]),
    SystemField(
      "媒体与元数据", "SCRAP_FOLLOW_TMDB", "刮削跟随TMDB", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "TMDB_SCRAP_ORIGINAL_IMAGE", "使用原始语种图片", "toggle", 0, 2_147_483_647, [], [], [],
      []),
    SystemField(
      "媒体与元数据", "SCRAP_IMAGE_ALIAS", "图片别名", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "SCRAP_4K_BACKGROUND", "4K背景", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "SCRAP_SEASON_IMAGE_TO_ROOT", "季图片复制到根目录", "toggle", 0, 2_147_483_647, [], [], [],
      []),
    SystemField(
      "媒体与元数据", "FANART_ENABLE", "启用Fanart", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "媒体与元数据", "FANART_LANG", "图片语言优先级", "text", 0, 2_147_483_647, [], [], ["FANART_ENABLE"],
      ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_ENABLE", "启用音乐", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "音乐与歌词", "MUSIC_SITE_ACCESS_ENABLE", "音乐站点访问", "toggle", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "ACOUSTID_API_KEY", "AcoustID密钥", "secret", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "THEAUDIODB_API_KEY", "TheAudioDB密钥", "secret", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_COVER_PROXY", "封面代理", "secret", 0, 2_147_483_647, [], [], ["MUSIC_ENABLE"],
      ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_TRACK_MATCH", "曲目匹配", "text", 0, 2_147_483_647,
      ["strict", "fallback_ignore_duration", "ignore_duration"], ["严格匹配", "失败后忽略时长", "忽略时长"],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_RELEASE_REGION_PRIORITY", "发行地区优先级", "text", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_RELEASE_SCRIPT_PRIORITY", "发行文字优先级", "text", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_ARTIST_CANONICAL_NAME", "艺人规范名", "toggle", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_ARTIST_NAME_FALLBACK", "艺人别名回退", "text", 0, 2_147_483_647,
      ["none", "zh_then_latin", "latin_then_zh"], ["保留原名", "中文优先", "拉丁文字优先"], ["MUSIC_ENABLE"],
      ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_METADATA_TO_SIMPLIFIED", "元数据转简体", "toggle", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_LOCAL_COVER_ENABLE", "本地封面", "toggle", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_CUE_ENABLE", "读取CUE", "toggle", 0, 2_147_483_647, [], [], ["MUSIC_ENABLE"],
      ["true"]),
    SystemField(
      "音乐与歌词", "LRCLIB_BASE_URL", "LRCLIB地址", "text", 0, 2_147_483_647, [], [], ["MUSIC_ENABLE"],
      ["true"]),
    SystemField(
      "音乐与歌词", "AMLL_BASE_URL", "AMLL地址", "text", 0, 2_147_483_647, [], [], ["MUSIC_ENABLE"],
      ["true"]),
    SystemField(
      "音乐与歌词", "LYRICS_BATCH_TIMEOUT", "歌词查询时限（秒）", "integer", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "LYRICS_PROVIDER_RETRY_MAX_WAIT", "歌词重试等待上限（秒）", "integer", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "音乐与歌词", "MUSIC_LYRICS_TO_SIMPLIFIED", "歌词转简体", "toggle", 0, 2_147_483_647, [], [],
      ["MUSIC_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_ENABLE", "启用智能助手", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "智能助手", "AI_AGENT_GLOBAL", "全局助手", "toggle", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_HIDE_ENTRY", "隐藏入口", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_VERBOSE", "显示详细过程", "toggle", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_KNOWLEDGE_ENABLE", "知识库", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_PET", "助手形象ID", "text", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_OUTPUT_LANGUAGE", "输出语言", "text", 0, 2_147_483_647,
      ["zh-CN", "zh-TW", "en-US", "ja-JP", "ko-KR"], ["简体中文", "繁体中文", "英语", "日语", "韩语"],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_JOB_INTERVAL", "任务检查周期", "integer", 0, 2_147_483_647,
      ["0", "1", "3", "6", "12", "24", "168", "720"],
      ["关闭", "1小时", "3小时", "6小时", "12小时", "1天", "1周", "30天"], ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_AGENT_RETRY_TRANSFER", "整理失败时重试", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_RECOMMEND_ENABLED", "智能推荐", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "智能助手", "AI_RECOMMEND_USER_PREFERENCE", "推荐偏好", "text", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "AI_RECOMMEND_ENABLED"], ["true", "true"]),
    SystemField(
      "智能助手", "AI_RECOMMEND_MAX_ITEMS", "推荐数量", "integer", 1, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "AI_RECOMMEND_ENABLED"], ["true", "true"]),
    SystemField(
      "模型与音频", "LLM_PROVIDER", "模型供应商", "text", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "模型与音频", "LLM_MODEL", "模型名称", "text", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "模型与音频", "LLM_API_PROTOCOL", "API协议", "text", 0, 2_147_483_647,
      ["auto", "chat_completions", "responses"], ["自动 (auto)", "Chat Completions", "Responses"],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_BASE_URL_PRESET", "接口预设", "optional", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_BASE_URL", "接口地址", "optional", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "模型与音频", "LLM_API_KEY", "模型密钥", "secret", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "模型与音频", "LLM_WEB_SEARCH_MODE", "联网搜索", "text", 0, 2_147_483_647,
      ["local", "builtin", "auto", "disabled"],
      ["MoviePilot 本地搜索", "模型服务端搜索", "自动（服务端优先）", "关闭联网搜索"], ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_THINKING_LEVEL", "思考强度", "optional", 0, 2_147_483_647,
      ["off", "auto", "minimal", "low", "medium", "high", "max", "xhigh"],
      ["关闭 (off)", "自动 (auto)", "最小 (minimal)", "低 (low)", "中 (medium)", "高 (high)", "极高 (max)", "超高 (xhigh)"],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_TEMPERATURE", "温度（0至2）", "decimal", 0, 2, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "模型与音频", "LLM_MAX_CONTEXT_TOKENS", "最大上下文（K）", "integer", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_USER_AGENT", "自定义User-Agent", "optional", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_USE_PROXY", "使用代理", "toggle", 0, 2_147_483_647, [], [], ["AI_AGENT_ENABLE"],
      ["true"]),
    SystemField(
      "模型与音频", "LLM_SUPPORT_IMAGE_INPUT", "图片输入", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_SUPPORT_AUDIO_INPUT", "音频输入", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "LLM_SUPPORT_AUDIO_OUTPUT", "音频输出", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE"], ["true"]),
    SystemField(
      "模型与音频", "AUDIO_INPUT_PROVIDER", "语音识别提供方", "text", 0, 2_147_483_647,
      ["openai", "openai_chat_audio", "mimo", "minimax"],
      ["OpenAI Audio 兼容", "Chat Audio 兼容", "小米 MiMo", "MiniMax"],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_INPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_INPUT_MODEL", "识别模型", "text", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_INPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_INPUT_API_KEY", "识别密钥", "secret", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_INPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_INPUT_BASE_URL", "识别接口地址", "optional", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_INPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_INPUT_LANGUAGE", "识别语言", "text", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_INPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_OUTPUT_PROVIDER", "语音合成提供方", "text", 0, 2_147_483_647,
      ["openai", "openai_chat_audio", "mimo", "minimax"],
      ["OpenAI Audio 兼容", "Chat Audio 兼容", "小米 MiMo", "MiniMax"],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_OUTPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_OUTPUT_MODEL", "合成模型", "text", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_OUTPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_OUTPUT_API_KEY", "合成密钥", "secret", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_OUTPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_OUTPUT_BASE_URL", "合成接口地址", "optional", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_OUTPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_OUTPUT_VOICE", "音色", "text", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_OUTPUT"], ["true", "true"]),
    SystemField(
      "模型与音频", "AUDIO_OUTPUT_INCLUDE_TEXT", "附带文字", "toggle", 0, 2_147_483_647, [], [],
      ["AI_AGENT_ENABLE", "LLM_SUPPORT_AUDIO_OUTPUT"], ["true", "true"]),
    SystemField(
      "日志与统计", "DEBUG", "调试模式", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "LOG_LEVEL", "日志级别", "text", 0, 2_147_483_647,
      ["DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"],
      ["DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"], ["DEBUG"], ["false"]),
    SystemField(
      "日志与统计", "LOG_MAX_FILE_SIZE", "单个文件上限（MB）", "integer", 1, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "LOG_BACKUP_COUNT", "备份文件数", "integer", 1, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "LOG_FILE_FORMAT", "日志文件格式", "text", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "SUBSCRIBE_STATISTIC_SHARE", "共享订阅统计", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "PLUGIN_STATISTIC_SHARE", "共享插件统计", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "USAGE_STATISTIC_SHARE", "共享使用统计", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "日志与统计", "WORKFLOW_STATISTIC_SHARE", "共享工作流统计", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "TRANSFER_THREADS", "整理并发线程", "integer", 1, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "TRANSFER_MAX_FAILED_RETRIES", "失败重试上限", "integer", 1, 10, [], [], [], []),
    SystemField(
      "整理与实验功能", "TRANSFER_SUCCESS_NOTIFICATION_AGGREGATION", "汇总整理成功通知", "toggle", 0,
      2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "TRANSFER_FAILURE_NOTIFICATION_AGGREGATION", "汇总整理失败通知", "toggle", 0,
      2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "TRANSFER_COPY_TRY_REFLINK", "尝试写时复制", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "PLUGIN_AUTO_RELOAD", "自动重载插件", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "PLUGIN_LOCAL_REPO_PATHS", "本地插件目录", "optional", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "API_DOCS_ENABLE", "启用API文档", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "RUST_ACCEL", "Rust加速", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "ENCODING_DETECTION_PERFORMANCE_MODE", "编码检测性能模式", "toggle", 0, 2_147_483_647, [],
      [], [], []),
    SystemField(
      "整理与实验功能", "MONITOR_NETWORK_FAST_MODE", "网络监控快速模式", "toggle", 0, 2_147_483_647, [], [], [],
      []),
    SystemField(
      "整理与实验功能", "FS_PROXY_ENABLED", "启用文件系统代理", "toggle", 0, 2_147_483_647, [], [], [], []),
    SystemField(
      "整理与实验功能", "FS_PROXY_TIMEOUT", "单次操作时限（秒）", "integer", 5, 2_147_483_647, [], [],
      ["FS_PROXY_ENABLED"], ["true"]),
    SystemField(
      "整理与实验功能", "FS_PROXY_STALL_TIMEOUT", "无响应时限（秒）", "integer", 10, 2_147_483_647, [], [],
      ["FS_PROXY_ENABLED"], ["true"]),
    SystemField(
      "整理与实验功能", "MEDIASERVER_SYNC_INTERVAL", "媒体库同步间隔（小时）", "integer", 0, 2_147_483_647, [], [],
      [], []),
  ]
}
