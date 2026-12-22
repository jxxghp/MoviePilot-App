package com.moviepilot.app

import android.app.Application
import com.moviepilot.rustbridge.MoviePilotRepository

/**
 * MoviePilot 进程级应用容器：Activity、前台服务和 WorkManager 在同一进程内共享认证会话。
 * 进程被系统回收后，仓库仍按既有“保持登录”策略从安全存储恢复。
 */
class MoviePilotApplication : Application() {
    val repository: MoviePilotRepository by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        MoviePilotRepository.shared(this)
    }
}
