/** API 9/12 同步 fileIo 边界夹具；目录 fsync 后的映射可供新进程恢复。 */
export function createAuthJournalFileIo(journalDisk = new Map(), { finalSyncHook, writeLimit } = {}) {
  const files = new Map(journalDisk)
  const handles = new Map()
  const events = []
  let nextFd = 1
  const OpenMode = { READ_ONLY: 0, READ_WRITE: 2, CREATE: 64, TRUNC: 512 }
  const fileIo = {
    OpenMode,
    accessSync(path) { return files.has(path) },
    openSync(path, mode) {
      if (mode & OpenMode.TRUNC) files.set(path, '')
      const handle = { fd: nextFd++, path }
      handles.set(handle.fd, handle)
      events.push({ op: 'open', path })
      return handle
    },
    writeSync(fd, buffer) {
      const text = typeof buffer === 'string' ? buffer : new TextDecoder().decode(new Uint8Array(buffer))
      const bytes = new TextEncoder().encode(text)
      const limit = writeLimit?.(bytes.length) ?? bytes.length
      files.set(handles.get(fd).path, new TextDecoder().decode(bytes.slice(0, limit)))
      events.push({ op: 'write', length: limit })
      return limit
    },
    fsyncSync(fd) {
      const path = handles.get(fd).path
      events.push({ op: 'fsync', path })
      if (!files.has(path)) {
        if (![...files.keys()].some(key => key.endsWith('/moviepilot_auth_pending_v1.json'))) finalSyncHook?.()
        journalDisk.clear()
        for (const [key, value] of files) journalDisk.set(key, value)
      }
    },
    closeSync(file) { events.push({ op: 'close', path: handles.get(file.fd ?? file)?.path }); handles.delete(file.fd ?? file) },
    renameSync(oldPath, newPath) {
      assertPresent(oldPath)
      files.set(newPath, files.get(oldPath)); files.delete(oldPath)
      events.push({ op: 'rename', path: newPath })
    },
    unlinkSync(path) { assertPresent(path); files.delete(path); events.push({ op: 'unlink', path }) },
    readTextSync(path) { assertPresent(path); return files.get(path) },
  }
  /** 不存在的文件保留 SDK ENOENT 行为，不能被误当作任意 I/O 成功。 */
  function assertPresent(path) {
    if (!files.has(path)) throw Object.assign(new Error('synthetic missing journal'), { code: 13900002 })
  }
  return { fileIo, files, events, journalDisk }
}
