//! Fetches a public https image for a deck. Private, loopback, link-local and
//! metadata addresses are refused (SSRF), at most 3 redirects are followed
//! (each re-checked), and the size is capped.

use std::net::IpAddr;
use std::time::Duration;

const MAX_BYTES: usize = 10 * 1024 * 1024;

fn is_private(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v) => {
            let [a, b, ..] = v.octets();
            a == 0 || a == 10 || a == 127 || (a == 100 && (64..=127).contains(&b)) || (a == 169 && b == 254) || (a == 172 && (16..=31).contains(&b))
                || (a == 192 && b == 168) || (a == 198 && (b == 18 || b == 19)) || a >= 224
        }
        IpAddr::V6(v) => {
            if let Some(v4) = v.to_ipv4_mapped() {
                return is_private(IpAddr::V4(v4));
            }
            let s = v.segments();
            v.is_loopback() || v.is_unspecified() || (s[0] & 0xfe00) == 0xfc00 || (s[0] & 0xffc0) == 0xfe80
        }
    }
}

async fn check(raw: &str) -> Result<reqwest::Url, String> {
    let url = reqwest::Url::parse(raw).map_err(|_| "Not a valid URL.".to_string())?;
    if url.scheme() != "https" {
        return Err("Only https:// image URLs are allowed.".into());
    }
    if !url.username().is_empty() || url.password().is_some() {
        return Err("URLs with credentials are not allowed.".into());
    }
    let host = url.host_str().ok_or("No host.")?.trim_matches(|c| c == '[' || c == ']').to_string();
    let addrs: Vec<IpAddr> = match host.parse::<IpAddr>() {
        Ok(ip) => vec![ip],
        Err(_) => tokio::net::lookup_host((host.as_str(), 443)).await.map_err(|_| "That host does not resolve.".to_string())?.map(|a| a.ip()).collect(),
    };
    if addrs.is_empty() || addrs.into_iter().any(is_private) {
        return Err("That host is not a public address.".into());
    }
    Ok(url)
}

pub async fn fetch_public_image(http: &reqwest::Client, raw: &str) -> Result<(Vec<u8>, String), String> {
    let no_redirects = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(15))
        .user_agent("OctoSlides/1.0 (+https://octopilotai.app)")
        .build()
        .unwrap_or_else(|_| http.clone());
    let mut current = check(raw).await?;
    for _ in 0..4 {
        let res = no_redirects.get(current.clone()).send().await.map_err(|e| format!("Image request failed: {e}"))?;
        if res.status().is_redirection() {
            let loc = res.headers().get("location").and_then(|v| v.to_str().ok()).ok_or("Redirect without a location.")?;
            let next = current.join(loc).map_err(|_| "Bad redirect.".to_string())?;
            current = check(next.as_str()).await?;
            continue;
        }
        if !res.status().is_success() {
            return Err(format!("Image request failed ({}).", res.status().as_u16()));
        }
        let ct = res.headers().get("content-type").and_then(|v| v.to_str().ok()).unwrap_or("").split(';').next().unwrap_or("").trim().to_lowercase();
        if !matches!(ct.as_str(), "image/png" | "image/jpeg" | "image/jpg" | "image/webp" | "image/gif" | "image/svg+xml") {
            return Err(format!("Not an image ({}).", if ct.is_empty() { "unknown type" } else { &ct }));
        }
        if res.content_length().is_some_and(|n| n as usize > MAX_BYTES) {
            return Err("Image is larger than 10 MB.".into());
        }
        let data = res.bytes().await.map_err(|e| e.to_string())?;
        if data.len() > MAX_BYTES {
            return Err("Image is larger than 10 MB.".into());
        }
        return Ok((data.to_vec(), ct));
    }
    Err("Too many redirects.".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn private_addresses() {
        for ip in ["127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1", "::1", "fc00::1", "fe80::1", "::ffff:127.0.0.1"] {
            assert!(is_private(ip.parse().unwrap()), "{ip}");
        }
        for ip in ["8.8.8.8", "151.101.1.69", "2606:4700::1111"] {
            assert!(!is_private(ip.parse().unwrap()), "{ip}");
        }
    }

    #[tokio::test]
    async fn refuses_http_and_internal_hosts() {
        assert!(check("http://example.com/a.png").await.is_err());
        assert!(check("https://127.0.0.1/a.png").await.is_err());
        assert!(check("https://user:pw@example.com/a.png").await.is_err());
    }
}
