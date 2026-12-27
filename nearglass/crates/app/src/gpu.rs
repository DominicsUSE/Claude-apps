//! Direct3D device, swap chain, and drawing of the video picture.

use crate::decoder::{Picture, Pixels};
use crate::model::Rect;
use std::mem::size_of;
use std::time::{Duration, Instant};
use windows::core::{s, Interface, Result, BOOL, PCSTR};
use windows::Win32::Foundation::{CloseHandle, HANDLE, HMODULE, HWND};
use windows::Win32::Graphics::Direct3D::Fxc::D3DCompile;
use windows::Win32::Graphics::Direct3D::*;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::Win32::Graphics::Dxgi::*;
use windows::Win32::System::Threading::WaitForSingleObject;

#[derive(Clone)]
pub struct Device {
    pub d3d: ID3D11Device,
    pub context: ID3D11DeviceContext,
    pub adapter: String,
    /// The graphics card can decode H.264 itself.
    pub decodes_h264: bool,
    /// Set when there is no graphics card and Windows draws with the processor.
    finished: Option<ID3D11Query>,
}

impl Device {
    pub fn new() -> Result<Self> {
        let base = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        let tries = [
            (D3D_DRIVER_TYPE_HARDWARE, base | D3D11_CREATE_DEVICE_VIDEO_SUPPORT),
            (D3D_DRIVER_TYPE_HARDWARE, base),
            (D3D_DRIVER_TYPE_WARP, base),
        ];
        let mut last = None;
        for (driver, flags) in tries {
            let (mut d3d, mut context) = (None, None);
            let levels =
                [D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0];
            let made = unsafe {
                D3D11CreateDevice(
                    None,
                    driver,
                    HMODULE::default(),
                    flags,
                    Some(&levels),
                    D3D11_SDK_VERSION,
                    Some(&mut d3d),
                    None,
                    Some(&mut context),
                )
            };
            match (made, d3d, context) {
                (Ok(()), Some(d3d), Some(context)) => return Self::finish(d3d, context),
                (Err(e), ..) => last = Some(e),
                _ => {}
            }
        }
        Err(last.unwrap_or_else(windows::core::Error::empty))
    }

    fn finish(d3d: ID3D11Device, context: ID3D11DeviceContext) -> Result<Self> {
        // The decoder and the renderer use this device from different threads.
        unsafe { _ = d3d.cast::<ID3D11Multithread>()?.SetMultithreadProtected(true) };
        let desc = unsafe { d3d.cast::<IDXGIDevice>()?.GetAdapter()?.GetDesc()? };
        let name = String::from_utf16_lossy(&desc.Description);
        let decodes_h264 = d3d.cast::<ID3D11VideoDevice>().is_ok_and(|v| unsafe {
            v.CheckVideoDecoderFormat(&D3D11_DECODER_PROFILE_H264_VLD_NOFGT, DXGI_FORMAT_NV12)
                .is_ok_and(|b| b.as_bool())
        });
        // Microsoft Basic Render Driver.
        let mut finished = None;
        if (desc.VendorId, desc.DeviceId) == (0x1414, 0x8c) {
            let event = D3D11_QUERY_DESC { Query: D3D11_QUERY_EVENT, MiscFlags: 0 };
            unsafe { d3d.CreateQuery(&event, Some(&mut finished))? };
        }
        Ok(Self { d3d, context, adapter: name.trim_end_matches('\0').into(), decodes_h264, finished })
    }
}

impl Device {
    /// A graphics card makes the desktop wait until a frame is complete. The software renderer
    /// does not, and Windows would show frames that are still being drawn.
    fn finish_drawing(&self) {
        let Some(query) = &self.finished else { return };
        let (mut done, began) = (BOOL(0), Instant::now());
        unsafe {
            self.context.End(query);
            while !done.as_bool() && began.elapsed() < Duration::from_millis(100) {
                if self.context.GetData(query, Some((&raw mut done).cast()), size_of::<BOOL>() as u32, 0).is_err() {
                    return; // presenting reports what is wrong with the device
                }
                std::thread::yield_now();
            }
        }
    }
}

pub struct Swapchain {
    chain: IDXGISwapChain2,
    ready: HANDLE,
    size: (u32, u32),
    target: Option<ID3D11RenderTargetView>,
}

impl Swapchain {
    pub fn new(device: &Device, window: HWND, size: (u32, u32)) -> Result<Self> {
        let desc = DXGI_SWAP_CHAIN_DESC1 {
            Width: size.0,
            Height: size.1,
            Format: DXGI_FORMAT_B8G8R8A8_UNORM,
            SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
            BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
            // With two, drawing often had to reuse the buffer Windows was still showing. That cost
            // up to a refresh of delay and let half-drawn frames through. See docs/architecture.md.
            BufferCount: 3,
            Scaling: DXGI_SCALING_NONE,
            SwapEffect: DXGI_SWAP_EFFECT_FLIP_DISCARD,
            Flags: DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT.0 as u32,
            ..Default::default()
        };
        unsafe {
            let factory: IDXGIFactory2 = device.d3d.cast::<IDXGIDevice>()?.GetAdapter()?.GetParent()?;
            let chain = factory.CreateSwapChainForHwnd(&device.d3d, window, &desc, None, None)?;
            factory.MakeWindowAssociation(window, DXGI_MWA_NO_ALT_ENTER)?;
            let chain: IDXGISwapChain2 = chain.cast()?;
            chain.SetMaximumFrameLatency(1)?;
            let ready = chain.GetFrameLatencyWaitableObject();
            Ok(Self { chain, ready, size, target: None })
        }
    }

    /// Blocks until Windows can take another frame. Choosing the picture after this, not
    /// before, is what keeps an old frame from waiting in line.
    pub fn wait(&self) {
        unsafe { WaitForSingleObject(self.ready, 100) };
    }

    pub fn needs_resize(&self, size: (u32, u32)) -> bool {
        self.size != size
    }

    /// Every other reference to the back buffer must be released first.
    pub fn resize(&mut self, device: &Device, size: (u32, u32)) -> Result<()> {
        self.target = None;
        unsafe {
            device.context.ClearState();
            device.context.Flush();
            let flags = DXGI_SWAP_CHAIN_FLAG(DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT.0);
            self.chain.ResizeBuffers(0, size.0, size.1, DXGI_FORMAT_UNKNOWN, flags)?;
        }
        self.size = size;
        Ok(())
    }

    pub fn surface(&self) -> Result<IDXGISurface> {
        unsafe { self.chain.GetBuffer(0) }
    }

    pub fn begin(&mut self, device: &Device, color: [f32; 4]) -> Result<()> {
        if self.target.is_none() {
            let texture: ID3D11Texture2D = unsafe { self.chain.GetBuffer(0)? };
            unsafe { device.d3d.CreateRenderTargetView(&texture, None, Some(&mut self.target))? };
        }
        let target = self.target.as_ref().expect("created above");
        unsafe {
            device.context.ClearRenderTargetView(target, &color);
            device.context.OMSetRenderTargets(Some(&[Some(target.clone())]), None);
        }
        Ok(())
    }

    /// Interval 0 on a flip-model window does not tear: Windows shows the newest complete frame
    /// at the next refresh and never lines them up.
    pub fn present(&self, device: &Device) -> Result<()> {
        device.finish_drawing();
        unsafe { self.chain.Present(0, DXGI_PRESENT(0)).ok() }
    }
}

impl Drop for Swapchain {
    fn drop(&mut self) {
        unsafe { _ = CloseHandle(self.ready) };
    }
}

const SHADER: &str = r#"
Texture2D<float> luma : register(t0);
Texture2D<float2> chroma : register(t1);
SamplerState linear_clamp : register(s0);
cbuffer Convert : register(b0) { float4 r, g, b; float2 used; float2 last; };
struct V { float4 at : SV_Position; float2 uv : TEXCOORD; };
V vs(uint i : SV_VertexID) {
    V v; float2 p = float2((i << 1) & 2, i & 2);
    v.uv = p; v.at = float4(p * float2(2, -2) + float2(-1, 1), 0, 1); return v;
}
float4 ps(V v) : SV_Target {
    float2 uv = min(v.uv * used, last);
    float4 yuv = float4(luma.Sample(linear_clamp, uv), chroma.Sample(linear_clamp, uv), 1);
    return float4(saturate(float3(dot(r, yuv), dot(g, yuv), dot(b, yuv))), 1);
}
"#;

fn compile(entry: PCSTR, model: PCSTR) -> Result<ID3DBlob> {
    let mut code = None;
    unsafe {
        D3DCompile(SHADER.as_ptr().cast(), SHADER.len(), None, None, None, entry, model, 0, 0, &mut code, None)?;
    }
    code.ok_or_else(windows::core::Error::empty)
}

fn bytes(blob: &ID3DBlob) -> &[u8] {
    unsafe { std::slice::from_raw_parts(blob.GetBufferPointer().cast(), blob.GetBufferSize()) }
}

/// Rows that turn (Y, U, V, 1), each sampled as 0 to 1, into red, green and blue.
pub fn color_rows(full_range: bool, bt601: bool) -> [[f32; 4]; 3] {
    let (kr, kb) = if bt601 { (0.299, 0.114) } else { (0.2126, 0.0722) };
    let kg = 1.0 - kr - kb;
    let (ys, y0, cs) = if full_range { (1.0, 0.0, 1.0) } else { (255.0 / 219.0, 16.0 / 255.0, 255.0 / 224.0) };
    let mid = 128.0 / 255.0;
    let row = |u: f32, v: f32| [ys, u * cs, v * cs, -ys * y0 - (u + v) * cs * mid];
    [
        row(0.0, 2.0 * (1.0 - kr)),
        row(-2.0 * kb * (1.0 - kb) / kg, -2.0 * kr * (1.0 - kr) / kg),
        row(2.0 * (1.0 - kb), 0.0),
    ]
}

#[repr(C)]
struct Constants {
    rows: [[f32; 4]; 3],
    used: [f32; 2],
    last: [f32; 2],
}

struct Planes {
    /// One NV12 texture, or separate luma and chroma textures.
    textures: Vec<ID3D11Texture2D>,
    views: [Option<ID3D11ShaderResourceView>; 2],
    size: (u32, u32),
    on_gpu: bool,
}

/// Keeps the most recent picture, so the window can be redrawn without a new frame.
pub struct VideoLayer {
    vs: ID3D11VertexShader,
    ps: ID3D11PixelShader,
    sampler: ID3D11SamplerState,
    constants: ID3D11Buffer,
    planes: Option<Planes>,
    pub picture_size: Option<(u32, u32)>,
}

impl VideoLayer {
    pub fn new(device: &Device) -> Result<Self> {
        let d = &device.d3d;
        let (mut vs, mut ps, mut sampler, mut constants) = (None, None, None, None);
        unsafe {
            d.CreateVertexShader(bytes(&compile(s!("vs"), s!("vs_4_0"))?), None, Some(&mut vs))?;
            d.CreatePixelShader(bytes(&compile(s!("ps"), s!("ps_4_0"))?), None, Some(&mut ps))?;
            let desc = D3D11_SAMPLER_DESC {
                Filter: D3D11_FILTER_MIN_MAG_MIP_LINEAR,
                AddressU: D3D11_TEXTURE_ADDRESS_CLAMP,
                AddressV: D3D11_TEXTURE_ADDRESS_CLAMP,
                AddressW: D3D11_TEXTURE_ADDRESS_CLAMP,
                MaxLOD: f32::MAX,
                ..Default::default()
            };
            d.CreateSamplerState(&desc, Some(&mut sampler))?;
            let desc = D3D11_BUFFER_DESC {
                ByteWidth: size_of::<Constants>() as u32,
                Usage: D3D11_USAGE_DEFAULT,
                BindFlags: D3D11_BIND_CONSTANT_BUFFER.0 as u32,
                ..Default::default()
            };
            d.CreateBuffer(&desc, None, Some(&mut constants))?;
        }
        Ok(Self {
            vs: vs.unwrap(),
            ps: ps.unwrap(),
            sampler: sampler.unwrap(),
            constants: constants.unwrap(),
            planes: None,
            picture_size: None,
        })
    }

    pub fn clear(&mut self) {
        self.planes = None;
        self.picture_size = None;
    }

    pub fn upload(&mut self, device: &Device, picture: &Picture) -> Result<()> {
        let (coded, on_gpu) = match &picture.pixels {
            Pixels::Gpu { coded, .. } => (*coded, true),
            Pixels::Cpu { .. } => (picture.size, false),
        };
        if !self.planes.as_ref().is_some_and(|p| p.size == coded && p.on_gpu == on_gpu) {
            self.planes = Some(Planes::new(device, coded, on_gpu)?);
        }
        let planes = self.planes.as_ref().expect("created above");
        let c = &device.context;
        match &picture.pixels {
            Pixels::Gpu { texture, slice, .. } => unsafe {
                // The copy lets the decoder reuse its surface at once.
                c.CopySubresourceRegion(&planes.textures[0], 0, 0, 0, 0, texture, *slice, None);
            },
            Pixels::Cpu { nv12 } => {
                let (w, h) = (coded.0 as usize, coded.1 as usize);
                let (luma, chroma) = nv12.split_at(w * h);
                for (t, data) in planes.textures.iter().zip([luma, chroma]) {
                    unsafe { c.UpdateSubresource(t, 0, None, data.as_ptr().cast(), coded.0, 0) };
                }
            }
        }
        let (w, h) = (coded.0 as f32, coded.1 as f32);
        let used = [picture.size.0 as f32 / w, picture.size.1 as f32 / h];
        // Stops filtering from reading the padding next to the picture. A chroma sample covers
        // two pixels, so its centre is one pixel in.
        let last = [used[0] - 1.0 / w, used[1] - 1.0 / h];
        let constants = Constants { rows: color_rows(picture.full_range, picture.bt601), used, last };
        unsafe { c.UpdateSubresource(&self.constants, 0, None, (&raw const constants).cast(), 0, 0) };
        self.picture_size = Some(picture.size);
        Ok(())
    }

    /// `at` is in physical pixels.
    pub fn draw(&self, device: &Device, at: Rect) {
        let Some(planes) = &self.planes else { return };
        let c = &device.context;
        let viewport =
            D3D11_VIEWPORT { TopLeftX: at.x, TopLeftY: at.y, Width: at.w, Height: at.h, MinDepth: 0.0, MaxDepth: 1.0 };
        unsafe {
            c.RSSetViewports(Some(&[viewport]));
            c.RSSetState(None);
            c.OMSetBlendState(None, None, u32::MAX);
            c.OMSetDepthStencilState(None, 0);
            c.IASetInputLayout(None);
            c.IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
            c.VSSetShader(&self.vs, None);
            c.GSSetShader(None, None);
            c.PSSetShader(&self.ps, None);
            c.PSSetShaderResources(0, Some(&planes.views));
            c.PSSetSamplers(0, Some(&[Some(self.sampler.clone())]));
            c.PSSetConstantBuffers(0, Some(&[Some(self.constants.clone())]));
            c.Draw(3, 0);
            c.PSSetShaderResources(0, Some(&[None, None]));
        }
    }
}

impl Planes {
    fn new(device: &Device, size: (u32, u32), on_gpu: bool) -> Result<Self> {
        let make = |format, (w, h)| -> Result<ID3D11Texture2D> {
            let desc = D3D11_TEXTURE2D_DESC {
                Width: w,
                Height: h,
                MipLevels: 1,
                ArraySize: 1,
                Format: format,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                Usage: D3D11_USAGE_DEFAULT,
                BindFlags: D3D11_BIND_SHADER_RESOURCE.0 as u32,
                ..Default::default()
            };
            let mut t = None;
            unsafe { device.d3d.CreateTexture2D(&desc, None, Some(&mut t))? };
            t.ok_or_else(windows::core::Error::empty)
        };
        let textures = if on_gpu {
            vec![make(DXGI_FORMAT_NV12, size)?]
        } else {
            vec![make(DXGI_FORMAT_R8_UNORM, size)?, make(DXGI_FORMAT_R8G8_UNORM, (size.0 / 2, size.1 / 2))?]
        };
        let mut views = [None, None];
        for (i, (view, format)) in views.iter_mut().zip([DXGI_FORMAT_R8_UNORM, DXGI_FORMAT_R8G8_UNORM]).enumerate() {
            let desc = D3D11_SHADER_RESOURCE_VIEW_DESC {
                Format: format,
                ViewDimension: D3D_SRV_DIMENSION_TEXTURE2D,
                Anonymous: D3D11_SHADER_RESOURCE_VIEW_DESC_0 {
                    Texture2D: D3D11_TEX2D_SRV { MostDetailedMip: 0, MipLevels: 1 },
                },
            };
            let texture = &textures[i.min(textures.len() - 1)];
            unsafe { device.d3d.CreateShaderResourceView(texture, Some(&desc), Some(view))? };
        }
        Ok(Self { textures, views, size, on_gpu })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn grey_stays_grey_and_ends_are_exact() {
        for bt601 in [false, true] {
            for (full, black, white) in [(true, 0.0, 255.0), (false, 16.0, 235.0)] {
                for (y, want) in [(black, 0.0), (white, 1.0)] {
                    for row in color_rows(full, bt601) {
                        let v = row[0] * y / 255.0 + (row[1] + row[2]) * 128.0 / 255.0 + row[3];
                        assert!((v - want).abs() < 1e-4, "{v} {want}");
                    }
                }
            }
        }
    }
}
