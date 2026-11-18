//! Image work on the host (what `sharp` does on the web): decode with limits,
//! resize, re-encode, and data URLs for the model.

use std::io::Cursor;

use base64::Engine;
use image::{imageops::FilterType, DynamicImage, ImageFormat, ImageReader};

const MAX_PIXELS: u64 = 64_000_000;

pub fn decode(bytes: &[u8]) -> Result<DynamicImage, String> {
    let mut reader = ImageReader::new(Cursor::new(bytes)).with_guessed_format().map_err(|e| e.to_string())?;
    let mut limits = image::Limits::default();
    limits.max_alloc = Some(MAX_PIXELS * 4);
    reader.limits(limits);
    let (w, h) = reader.into_dimensions().map_err(|_| "Not an image this server can read.".to_string())?;
    if (w as u64) * (h as u64) > MAX_PIXELS {
        return Err("The image is too large.".into());
    }
    let mut reader = ImageReader::new(Cursor::new(bytes)).with_guessed_format().map_err(|e| e.to_string())?;
    reader.no_limits();
    reader.decode().map_err(|_| "Not an image this server can read.".to_string())
}

/// Fits inside `max_w` x `max_h` (never enlarges).
pub fn fit(img: &DynamicImage, max_w: u32, max_h: u32) -> DynamicImage {
    if img.width() <= max_w && img.height() <= max_h {
        return img.clone();
    }
    img.resize(max_w, max_h, FilterType::Triangle)
}

pub fn jpeg(img: &DynamicImage, quality: u8) -> Vec<u8> {
    let mut out = Vec::new();
    let rgb = DynamicImage::ImageRgb8(img.to_rgb8());
    let mut enc = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, quality);
    let _ = enc.encode_image(&rgb);
    out
}

pub fn png(img: &DynamicImage) -> Vec<u8> {
    let mut out = Cursor::new(Vec::new());
    let _ = img.write_to(&mut out, ImageFormat::Png);
    out.into_inner()
}

pub fn has_alpha(img: &DynamicImage) -> bool {
    img.color().has_alpha() && img.to_rgba8().pixels().any(|p| p.0[3] < 255)
}

pub fn data_url(mime: &str, bytes: &[u8]) -> String {
    format!("data:{mime};base64,{}", base64::engine::general_purpose::STANDARD.encode(bytes))
}

/// A JPEG data URL of `bytes` at most `width` wide, for the model to look at.
pub fn preview(bytes: &[u8], width: u32, quality: u8) -> Result<String, String> {
    let img = decode(bytes)?;
    Ok(data_url("image/jpeg", &jpeg(&fit(&img, width, u32::MAX), quality)))
}
