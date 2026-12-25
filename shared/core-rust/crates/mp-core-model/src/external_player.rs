//! 受控外部播放器地址模板。

use url::Url;

/// 按模板构造交给系统外部播放器的链接。
pub struct ExternalPlayerUrl;

impl ExternalPlayerUrl {
    /// 安全构建自定义外部播放器启动链接：
    /// - 仅接受无内嵌凭据的 `http://` / `https://` 媒体 URL（或受控无凭据流）；
    /// - 拒绝危险目标协议（`javascript:` / `file:` / `data:` / `vbscript:` / `about:` / `blob:`）；
    /// - 对 `{url}`、`{title}` 与 `{raw_url}` 占位符执行安全替换（`{url}` / `{title}` 自动 URL 编码）。
    pub fn build_external_player_url(
        template: &str,
        media_url: &str,
        title: &str,
    ) -> Result<String, String> {
        let clean_tpl = template.trim();
        if clean_tpl.is_empty() {
            return Err("外部播放器 URL 模板不能为空".into());
        }
        let clean_media = media_url.trim();
        let parsed_media = Url::parse(clean_media).map_err(|_| "无效的媒体播放链接".to_string())?;
        if !matches!(parsed_media.scheme(), "http" | "https") || parsed_media.host().is_none() {
            return Err("外部播放器仅支持安全 HTTP(S) 媒体链接".into());
        }
        if !parsed_media.username().is_empty() || parsed_media.password().is_some() {
            return Err("禁止向外部播放器传递包含内嵌凭据的链接".into());
        }

        let scheme_end = clean_tpl
            .find("://")
            .ok_or_else(|| "模板必须以合法 URL Scheme（如 player://）开头".to_string())?;
        let scheme = clean_tpl[..scheme_end].trim().to_ascii_lowercase();
        if scheme.is_empty()
            || !scheme
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'+' || b == b'-' || b == b'.')
            || !scheme.as_bytes()[0].is_ascii_alphabetic()
        {
            return Err("外部播放器 URL Scheme 格式非法".into());
        }
        if matches!(
            scheme.as_str(),
            "javascript" | "vbscript" | "data" | "file" | "about" | "blob" | "tel" | "sms"
        ) {
            return Err("不允许使用该危险协议呼起外部应用".into());
        }

        let encoded_url = Self::percent_encode(clean_media);
        let encoded_title = Self::percent_encode(title.trim());

        let result = if clean_tpl.contains("{url}") || clean_tpl.contains("{raw_url}") {
            clean_tpl
                .replace("{url}", &encoded_url)
                .replace("{raw_url}", clean_media)
                .replace("{title}", &encoded_title)
        } else {
            format!("{clean_tpl}{encoded_url}")
        };
        Ok(result)
    }

    /// 对模板参数进行百分号编码，保留 URL 非保留字符。
    fn percent_encode(input: &str) -> String {
        let mut out = String::with_capacity(input.len() * 2);
        for byte in input.as_bytes() {
            let unreserved =
                byte.is_ascii_alphanumeric() || matches!(*byte, b'-' | b'_' | b'.' | b'~');
            if unreserved {
                out.push(*byte as char);
            } else {
                out.push('%');
                const HEX: &[u8; 16] = b"0123456789ABCDEF";
                out.push(HEX[(byte >> 4) as usize] as char);
                out.push(HEX[(byte & 0x0F) as usize] as char);
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 验证外部播放器只接收合法的模板和媒体地址。
    #[test]
    fn external_template_security() {
        let ok = ExternalPlayerUrl::build_external_player_url(
            "mpplayer://play?url={url}&title={title}",
            "https://cdn.example.com/video.mkv?sign=1",
            "星际穿越",
        )
        .unwrap();
        assert!(ok.starts_with("mpplayer://play?url=https%3A%2F%2Fcdn.example.com"));
        assert!(ok.contains("&title=%E6%98%9F%E9%99%85%E7%A9%BF%E8%B6%8A"));

        assert!(
            ExternalPlayerUrl::build_external_player_url(
                "javascript://alert(1)?url={url}",
                "https://cdn.example.com/v.mp4",
                "t",
            )
            .is_err()
        );
        assert!(
            ExternalPlayerUrl::build_external_player_url(
                "mpplayer://play?url={url}",
                "https://user:pass@cdn.example.com/v.mp4",
                "t",
            )
            .is_err()
        );
    }
}
