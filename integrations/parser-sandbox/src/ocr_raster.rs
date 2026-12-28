//! Bounded PNG/JPEG decoding and QR detection inside the single-use worker.
use crate::{MAX_IPC_FRAME_BYTES, SandboxedParserHost, WorkerRequest, WorkerResponse};
use erp_sdk_core::ProblemDetails;
use erp_sdk_ports::SandboxQuota;
use image::{ImageFormat, ImageReader};
use serde::{Deserialize, Serialize};
use std::io::Cursor;

/// Geometry and decoded QR text accompanying the worker's raw RGB body.
#[derive(Serialize, Deserialize)]
pub struct RasterInfo {
    /// Display width.
    pub width: u32,
    /// Display height.
    pub height: u32,
    /// Optical QR result, still untrusted.
    pub qr: Option<String>,
}
pub(crate) fn decode(bytes: &[u8]) -> Result<(WorkerResponse, Vec<u8>), String> {
    let reader = || {
        ImageReader::new(Cursor::new(bytes))
            .with_guessed_format()
            .map_err(|e| e.to_string())
    };
    let decoder = reader()?;
    if !matches!(decoder.format(), Some(ImageFormat::Png | ImageFormat::Jpeg)) {
        return Err("unsupported image format".into());
    }
    let (width, height) = decoder.into_dimensions().map_err(|e| e.to_string())?;
    let pixels = u64::from(width) * u64::from(height);
    if pixels == 0 || pixels > MAX_IPC_FRAME_BYTES as u64 / 3 {
        return Err("decoded raster exceeds worker limit".into());
    }
    let img = reader()?.decode().map_err(|e| e.to_string())?;
    let qr = rxing::helpers::detect_in_luma(
        img.to_luma8().into_raw(),
        width,
        height,
        Some(rxing::BarcodeFormat::QR_CODE),
    )
    .ok()
    .map(|symbol| symbol.getText().to_owned());
    let info = RasterInfo { width, height, qr };
    let payload = serde_json::to_value(info).map_err(|e| e.to_string())?;
    Ok((
        WorkerResponse {
            ok: true,
            problem_code: None,
            detail: None,
            payload,
        },
        img.into_rgb8().into_raw(),
    ))
}

impl SandboxedParserHost {
    /// Decode from an attested source under the same OS sandbox as spreadsheet parsing.
    pub fn decode_raster(
        &self,
        bytes: &[u8],
        limits: &SandboxQuota,
    ) -> Result<(RasterInfo, Vec<u8>), ProblemDetails> {
        let mut outcome = self.execute_raw(limits, &WorkerRequest::DecodeRaster, bytes)?;
        let pixels = std::mem::take(&mut outcome.response_body);
        let info =
            serde_json::from_value(super::extract_worker_payload(outcome)?).map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "bad raster geometry",
                )
            })?;
        Ok((info, pixels))
    }
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    #[test]
    fn ocr_raster_decodes_valid_png_and_preserves_geometry() -> Result<(), String> {
        let mut png_bytes = Vec::new();
        let img = image::RgbImage::from_pixel(4, 3, image::Rgb([10, 20, 30]));
        img.write_to(&mut Cursor::new(&mut png_bytes), image::ImageFormat::Png)
            .map_err(|e| e.to_string())?;
        let (header, rgb) = super::decode(&png_bytes)?;
        let info: super::RasterInfo =
            serde_json::from_value(header.payload).map_err(|e| e.to_string())?;
        assert_eq!((info.width, info.height), (4, 3));
        assert_eq!(rgb.len(), (info.width * info.height * 3) as usize);
        Ok(())
    }
}
