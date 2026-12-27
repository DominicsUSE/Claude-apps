//! H.264 decoding with the decoder built into Windows, on the graphics card when it can.

use crate::gpu::Device;
use std::collections::VecDeque;
use std::mem::ManuallyDrop;
use std::time::{Duration, Instant};
use windows::core::{Interface, Result, GUID};
use windows::Win32::Foundation::E_FAIL;
use windows::Win32::Graphics::Direct3D11::{ID3D11Texture2D, D3D11_TEXTURE2D_DESC};
use windows::Win32::Media::MediaFoundation::*;
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED,
};

/// Sample times only number the frames, so that outputs can be matched to inputs.
const TICKS_PER_FRAME: i64 = 166_667;

pub enum Pixels {
    /// A surface owned by the decoder. Holding the sample keeps it from being overwritten.
    Gpu { texture: ID3D11Texture2D, slice: u32, coded: (u32, u32), _sample: IMFSample },
    /// Tightly packed NV12.
    Cpu { nv12: Vec<u8> },
}

pub struct Picture {
    pub pixels: Pixels,
    pub size: (u32, u32),
    pub full_range: bool,
    pub bt601: bool,
    pub received: Instant,
    pub stamp: u64,
    pub decode_time: Duration,
}

// The device is multithread protected and Media Foundation samples are free threaded.
unsafe impl Send for Picture {}

struct Pending {
    time: i64,
    received: Instant,
    stamp: u64,
    submitted: Instant,
}

/// COM and Media Foundation for the current thread.
struct Runtime;

impl Runtime {
    fn start() -> Result<Self> {
        unsafe {
            CoInitializeEx(None, COINIT_MULTITHREADED).ok()?;
            if let Err(e) = MFStartup(MF_VERSION, MFSTARTUP_LITE) {
                CoUninitialize();
                return Err(e);
            }
        }
        Ok(Self)
    }
}

impl Drop for Runtime {
    fn drop(&mut self) {
        unsafe {
            _ = MFShutdown();
            CoUninitialize();
        }
    }
}

#[derive(Default, Clone, Copy)]
struct Format {
    coded: (u32, u32),
    visible: (u32, u32),
    stride: i32,
    full_range: bool,
    bt601: bool,
}

pub struct Decoder {
    transform: IMFTransform,
    _manager: Option<IMFDXGIDeviceManager>,
    hardware: bool,
    format: Format,
    pending: VecDeque<Pending>,
    next_time: i64,
    // Dropped last, after every COM object above.
    _runtime: Runtime,
}

impl Decoder {
    /// Uses `device` for decoding when given, otherwise the processor.
    pub fn new(device: Option<&Device>) -> Result<Self> {
        let runtime = Runtime::start()?;
        let device = device.filter(|d| d.decodes_h264);
        unsafe {
            let transform: IMFTransform = CoCreateInstance(&CLSID_MSH264DecoderMFT, None, CLSCTX_INPROC_SERVER)?;
            let attributes = transform.GetAttributes()?;
            // Return each picture as soon as it is decoded instead of buffering for reordering.
            attributes.SetUINT32(&MF_LOW_LATENCY, 1)?;
            let mut manager = None;
            if let Some(d) = device.filter(|_| attributes.GetUINT32(&MF_SA_D3D11_AWARE).unwrap_or(0) != 0) {
                let mut token = 0;
                MFCreateDXGIDeviceManager(&mut token, &mut manager)?;
                let m = manager.as_ref().ok_or_else(windows::core::Error::empty)?;
                m.ResetDevice(&d.d3d, token)?;
                transform.ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, m.as_raw() as usize)?;
            }
            let input = MFCreateMediaType()?;
            input.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
            input.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_H264)?;
            input.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
            transform.SetInputType(0, &input, 0)?;
            let mut decoder = Self {
                transform,
                hardware: manager.is_some(),
                _manager: manager,
                format: Format::default(),
                pending: VecDeque::new(),
                next_time: 0,
                _runtime: runtime,
            };
            decoder.choose_output()?;
            decoder.transform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0)?;
            decoder.transform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0)?;
            Ok(decoder)
        }
    }

    pub fn hardware(&self) -> bool {
        self.hardware
    }

    pub fn held(&self) -> usize {
        self.pending.len()
    }

    fn choose_output(&mut self) -> Result<()> {
        unsafe {
            for i in 0.. {
                let t = self.transform.GetOutputAvailableType(0, i)?;
                if t.GetGUID(&MF_MT_SUBTYPE)? == MFVideoFormat_NV12 {
                    self.transform.SetOutputType(0, &t, 0)?;
                    self.format = read_format(&t);
                    return Ok(());
                }
            }
        }
        unreachable!("the list above ends with an error")
    }

    /// Decodes one access unit and passes on every picture that is ready.
    pub fn decode(&mut self, data: &[u8], received: Instant, stamp: u64, out: &mut dyn FnMut(Picture)) -> Result<()> {
        let submitted = Instant::now();
        let sample = unsafe {
            let buffer = MFCreateMemoryBuffer(data.len() as u32)?;
            let mut to = std::ptr::null_mut();
            buffer.Lock(&mut to, None, None)?;
            std::ptr::copy_nonoverlapping(data.as_ptr(), to, data.len());
            buffer.Unlock()?;
            buffer.SetCurrentLength(data.len() as u32)?;
            let sample = MFCreateSample()?;
            sample.AddBuffer(&buffer)?;
            sample.SetSampleTime(self.next_time)?;
            sample
        };
        self.pending.push_back(Pending { time: self.next_time, received, stamp, submitted });
        self.next_time += TICKS_PER_FRAME;
        match unsafe { self.transform.ProcessInput(0, &sample, 0) } {
            Err(e) if e.code() == MF_E_NOTACCEPTING => {
                self.drain(out)?;
                unsafe { self.transform.ProcessInput(0, &sample, 0)? };
            }
            other => other?,
        }
        self.drain(out)
    }

    fn drain(&mut self, out: &mut dyn FnMut(Picture)) -> Result<()> {
        loop {
            let info = unsafe { self.transform.GetOutputStreamInfo(0)? };
            let own = info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 as u32) == 0;
            let sample = own
                .then(|| unsafe {
                    let s = MFCreateSample()?;
                    s.AddBuffer(&MFCreateMemoryBuffer(info.cbSize)?)?;
                    Result::Ok(s)
                })
                .transpose()?;
            let mut slot = [MFT_OUTPUT_DATA_BUFFER { pSample: ManuallyDrop::new(sample), ..Default::default() }];
            let mut status = 0;
            let result = unsafe { self.transform.ProcessOutput(0, &mut slot, &mut status) };
            let [slot] = slot;
            let sample = ManuallyDrop::into_inner(slot.pSample);
            drop(ManuallyDrop::into_inner(slot.pEvents));
            match result {
                Ok(()) => {
                    if let Some(p) = sample.map(|s| self.picture(s)).transpose()?.flatten() {
                        out(p);
                    }
                }
                Err(e) if e.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => return Ok(()),
                Err(e) if e.code() == MF_E_TRANSFORM_STREAM_CHANGE => self.choose_output()?,
                Err(e) => return Err(e),
            }
        }
    }

    fn picture(&mut self, sample: IMFSample) -> Result<Option<Picture>> {
        let time = unsafe { sample.GetSampleTime()? };
        // Drops entries for inputs that never produced a picture.
        while self.pending.front().is_some_and(|p| p.time < time) {
            self.pending.pop_front();
        }
        let Some(p) = self.pending.pop_front_if(|p| p.time == time) else { return Ok(None) };
        let f = self.format;
        let buffer = unsafe { sample.GetBufferByIndex(0)? };
        let pixels = match buffer.cast::<IMFDXGIBuffer>() {
            Ok(b) => {
                let mut texture: Option<ID3D11Texture2D> = None;
                let slice = unsafe {
                    b.GetResource(&ID3D11Texture2D::IID, &mut texture as *mut _ as *mut _)?;
                    b.GetSubresourceIndex()?
                };
                let texture = texture.ok_or_else(windows::core::Error::empty)?;
                let mut desc = D3D11_TEXTURE2D_DESC::default();
                unsafe { texture.GetDesc(&mut desc) };
                Pixels::Gpu { texture, slice, coded: (desc.Width, desc.Height), _sample: sample }
            }
            Err(_) => {
                self.hardware = false;
                Pixels::Cpu { nv12: copy_nv12(&buffer, f)? }
            }
        };
        Ok(Some(Picture {
            pixels,
            size: f.visible,
            full_range: f.full_range,
            bt601: f.bt601,
            received: p.received,
            stamp: p.stamp,
            decode_time: p.submitted.elapsed(),
        }))
    }
}

fn copy_nv12(buffer: &IMFMediaBuffer, f: Format) -> Result<Vec<u8>> {
    let (w, h) = (f.visible.0 as usize, f.visible.1 as usize);
    let (stride, rows) = (f.stride as usize, f.coded.1 as usize);
    let mut out = vec![0; w * h + w * h / 2];
    unsafe {
        let (mut from, mut length) = (std::ptr::null_mut(), 0);
        buffer.Lock(&mut from, None, Some(&mut length))?;
        let source = std::slice::from_raw_parts(from, length as usize);
        let fits = f.stride > 0 && stride >= w && rows >= h && source.len() >= stride * (rows + rows / 2);
        if fits {
            let starts = (0..h).map(|y| y * stride).chain((0..h / 2).map(|y| (rows + y) * stride));
            for (line, start) in out.chunks_exact_mut(w).zip(starts) {
                line.copy_from_slice(&source[start..start + w]);
            }
        }
        buffer.Unlock()?;
        if fits {
            Ok(out)
        } else {
            Err(E_FAIL.into())
        }
    }
}

fn read_format(t: &IMFMediaType) -> Format {
    let number = |key: &GUID| unsafe { t.GetUINT32(key).ok() };
    let packed = unsafe { t.GetUINT64(&MF_MT_FRAME_SIZE).unwrap_or(0) };
    let coded = ((packed >> 32) as u32, packed as u32);
    let mut area = MFVideoArea::default();
    let bytes = unsafe { std::slice::from_raw_parts_mut((&raw mut area).cast::<u8>(), size_of::<MFVideoArea>()) };
    let cropped = unsafe { t.GetBlob(&MF_MT_MINIMUM_DISPLAY_APERTURE, bytes, None).is_ok() };
    let visible = if cropped && area.Area.cx > 0 && area.Area.cy > 0 {
        ((area.Area.cx as u32).min(coded.0), (area.Area.cy as u32).min(coded.1))
    } else {
        coded
    };
    Format {
        coded,
        // Chroma is stored at half size, so both sides must be even.
        visible: (visible.0 & !1, visible.1 & !1),
        stride: number(&MF_MT_DEFAULT_STRIDE).map_or(coded.0 as i32, |s| s as i32),
        full_range: number(&MF_MT_VIDEO_NOMINAL_RANGE) == Some(MFNominalRange_0_255.0 as u32),
        bt601: number(&MF_MT_YUV_MATRIX) == Some(MFVideoTransferMatrix_BT601.0 as u32),
    }
}
