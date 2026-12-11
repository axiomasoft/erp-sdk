//! Domain-neutral vector barcode generators (`QR` and 2D `PDF417` in pure single-channel black).

use std::fmt::Write as _;

use qrcode::render::svg;
use qrcode::{EcLevel, QrCode};
use rxing::pdf417::PDF417Writer;
use rxing::{BarcodeFormat, EncodeHints, Writer};

use crate::RenderError;

/// Generates a vector SVG QR code (`EcLevel::M`, 15% error correction) for arbitrary UTF-8 data.
pub fn render_qr_svg(payload: &str) -> Result<String, RenderError> {
    if payload.trim().is_empty() {
        return Err(RenderError::InvalidBarcodeInput(
            "QR payload must be non-empty".to_owned(),
        ));
    }
    let code = QrCode::with_error_correction_level(payload.as_bytes(), EcLevel::M)
        .map_err(|err| RenderError::InvalidBarcodeInput(format!("QR encode failed: {err}")))?;
    Ok(code
        .render()
        .min_dimensions(180, 180)
        .dark_color(svg::Color("#000000"))
        .light_color(svg::Color("#ffffff"))
        .build())
}

/// Computes CCITT-FALSE CRC-16 (`poly = 0x1021`, `init = 0xFFFF`).
#[must_use]
pub fn crc16_ccitt_false(bytes: &[u8]) -> u16 {
    let mut crc: u16 = 0xFFFF;
    for &byte in bytes {
        crc ^= u16::from(byte) << 8;
        for _ in 0..8 {
            if (crc & 0x8000) != 0 {
                crc = (crc << 1) ^ 0x1021;
            } else {
                crc <<= 1;
            }
        }
    }
    crc
}

/// Encoded 2D `PDF417` binary module matrix.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pdf417Matrix {
    /// Matrix width in modules.
    pub width: usize,
    /// Matrix height in rows.
    pub height: usize,
    /// Row-major module bits (`true` = pure black `cmyk(0%, 0%, 0%, 100%)`).
    pub modules: Vec<bool>,
}

/// Encodes `payload` into a 2D `PDF417` barcode matrix (error correction level 2, quiet zone 4).
pub fn encode_pdf417_matrix(payload: &str) -> Result<Pdf417Matrix, RenderError> {
    if payload.trim().is_empty() {
        return Err(RenderError::InvalidBarcodeInput(
            "PDF417 payload must be non-empty".to_owned(),
        ));
    }

    let writer = PDF417Writer;
    let hints = EncodeHints {
        Margin: Some("4".to_owned()),
        ErrorCorrection: Some("2".to_owned()),
        CharacterSet: Some("UTF-8".to_owned()),
        ..EncodeHints::default()
    };

    let matrix = writer
        .encode_with_hints(payload, &BarcodeFormat::PDF_417, 1, 1, &hints)
        .map_err(|err| RenderError::InvalidBarcodeInput(format!("PDF417 encode failed: {err}")))?;

    let width = usize::try_from(matrix.width())
        .map_err(|_| RenderError::InvalidBarcodeInput("invalid PDF417 width".to_owned()))?;
    let height = usize::try_from(matrix.height())
        .map_err(|_| RenderError::InvalidBarcodeInput("invalid PDF417 height".to_owned()))?;

    let mut modules = Vec::with_capacity(width.saturating_mul(height));
    for y in 0..matrix.height() {
        for x in 0..matrix.width() {
            modules.push(matrix.get(x, y));
        }
    }

    Ok(Pdf417Matrix {
        width,
        height,
        modules,
    })
}

/// Renders a vector SVG for a 2D `PDF417` barcode with pure black channel metadata.
pub fn render_pdf417_cmyk_svg(payload: &str) -> Result<String, RenderError> {
    let mat = encode_pdf417_matrix(payload)?;
    let module_w = 2usize;
    let module_h = 6usize;
    let svg_w = mat.width.saturating_mul(module_w);
    let svg_h = mat.height.saturating_mul(module_h);

    let mut out = String::with_capacity(mat.modules.len() * 8);
    let _ = write!(
        out,
        r#"<svg xmlns="http://www.w3.org/2000/svg" width="{svg_w}" height="{svg_h}" viewBox="0 0 {svg_w} {svg_h}" data-color-channel="cmyk(0%, 0%, 0%, 100%)">"#,
    );
    let _ = write!(
        out,
        r##"<rect x="0" y="0" width="{svg_w}" height="{svg_h}" fill="#FFFFFF"/>"##,
    );
    out.push_str(r##"<path fill="#000000" d=""##);

    for y in 0..mat.height {
        let mut x = 0usize;
        while x < mat.width {
            if mat.modules[y * mat.width + x] {
                let start_x = x;
                while x < mat.width && mat.modules[y * mat.width + x] {
                    x += 1;
                }
                let run_w = (x - start_x) * module_w;
                let px = start_x * module_w;
                let py = y * module_h;
                let _ = write!(out, "M{px} {py}h{run_w}v{module_h}h-{run_w}z");
            } else {
                x += 1;
            }
        }
    }

    out.push_str(r##""/></svg>"##);
    Ok(out)
}

/// Generates native Typst markup rendering `PDF417` rectangles in pure single-channel black.
pub fn render_pdf417_typst_cmyk(payload: &str) -> Result<String, RenderError> {
    let mat = encode_pdf417_matrix(payload)?;
    let mut out = String::with_capacity(mat.modules.len() * 12);
    let _ = writeln!(
        out,
        "// PDF417 pure black channel: cmyk(0%, 0%, 0%, 100%) / luma(0%)\n#box(width: {}pt, height: {}pt, fill: white, {{",
        mat.width,
        mat.height * 3
    );
    for y in 0..mat.height {
        let mut x = 0usize;
        while x < mat.width {
            if mat.modules[y * mat.width + x] {
                let start_x = x;
                while x < mat.width && mat.modules[y * mat.width + x] {
                    x += 1;
                }
                let run_w = x - start_x;
                let _ = writeln!(
                    out,
                    "  place(dx: {start_x}pt, dy: {}pt, rect(width: {run_w}pt, height: 3pt, fill: luma(0%)))",
                    y * 3
                );
            } else {
                x += 1;
            }
        }
    }
    out.push_str("})");
    Ok(out)
}
