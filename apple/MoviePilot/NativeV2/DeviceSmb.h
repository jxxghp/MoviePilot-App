#ifndef MOVIEPILOT_DEVICE_SMB_H
#define MOVIEPILOT_DEVICE_SMB_H

// 使用调用方持有的 UTF-8 请求，返回 Rust 库分配的独立响应。
char * _Nullable mp_device_smb_handle(const char * _Nonnull input);

// 归还上一函数返回的响应。
void mp_device_smb_free(char * _Nullable output);

#endif
