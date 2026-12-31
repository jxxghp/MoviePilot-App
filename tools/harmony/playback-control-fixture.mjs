import fs from 'node:fs'
import vm from 'node:vm'

/** 为仓库模块提供与设备启动时间相同量纲的单调时钟。 */
export const basicServices = {
  systemDateTime: {
    TimeType: { STARTUP: 0 },
    getUptime: () => Math.floor(performance.now()),
  },
}

/** 装入实际播放控制器，让播放器方法夹具和组件共用同一套准入与失效处理。 */
export function createPlaybackControl(ts, bridge = {}) {
  const url = new URL('../../harmony/commons/media_player/src/main/ets/LocalPlaybackControl.ets', import.meta.url)
  const code = ts.transpileModule(fs.readFileSync(url, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 },
  }).outputText
  const exports = {}
  vm.runInNewContext(code, {
    exports, setTimeout, clearTimeout,
    require(name) {
      if (name === '@moviepilot/core_rust_bridge') return bridge
      throw new Error('未提供播放控制器的测试依赖 ' + name)
    },
  })
  return new exports.LocalPlaybackControl()
}
