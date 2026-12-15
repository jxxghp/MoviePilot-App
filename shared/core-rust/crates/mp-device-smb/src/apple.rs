//! iOS 原生调用的 C 边界。Swift 在后台调用并显式释放响应。

use std::ffi::{CStr, CString, c_char};

/// 读取调用方在整个调用期间持有的 UTF-8 字符串，返回由库分配的独立响应。
#[unsafe(no_mangle)]
pub extern "C" fn mp_device_smb_handle(input: *const c_char) -> *mut c_char {
    let input = if input.is_null() {
        ""
    } else {
        // C 声明要求调用者传入仍有效的、以 NUL 结束的字符串。
        unsafe { CStr::from_ptr(input) }.to_str().unwrap_or("")
    };
    CString::new(crate::handle_json(input))
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

/// 释放本库返回且尚未释放的响应，空响应无需处理。
#[unsafe(no_mangle)]
pub extern "C" fn mp_device_smb_free(output: *mut c_char) {
    if !output.is_null() {
        // output 来自本模块的 CString::into_raw，调用方只转交所有权一次。
        drop(unsafe { CString::from_raw(output) });
    }
}
