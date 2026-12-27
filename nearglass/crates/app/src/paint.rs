//! Direct2D drawing of everything except the video picture.

use crate::gpu::{Device, Swapchain};
use crate::model::{self, Model, Rect, Screen, Style, Tone};
use crate::stats::VideoStats;
use std::collections::HashMap;
use windows::core::{w, Interface, Result};
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Dxgi::IDXGIDevice;

pub type Color = D2D1_COLOR_F;

const fn rgb(hex: u32) -> Color {
    let [_, r, g, b] = hex.to_be_bytes();
    Color { r: r as f32 / 255.0, g: g as f32 / 255.0, b: b as f32 / 255.0, a: 1.0 }
}

pub struct Theme {
    pub window: Color,
    surface: Color,
    hover: Color,
    line: Color,
    text: Color,
    quiet: Color,
    accent: Color,
    on_accent: Color,
    good: Color,
    warning: Color,
    error: Color,
}

pub const DARK: Theme = Theme {
    window: rgb(0x1a1c1f),
    surface: rgb(0x232629),
    hover: rgb(0x2e3236),
    line: rgb(0x3b4045),
    text: rgb(0xf1f3f5),
    quiet: rgb(0xa9b0b7),
    accent: rgb(0x6ea8e0),
    on_accent: rgb(0x0f1a26),
    good: rgb(0x5cc08a),
    warning: rgb(0xe0b050),
    error: rgb(0xf08a80),
};

pub const LIGHT: Theme = Theme {
    window: rgb(0xf5f6f7),
    surface: rgb(0xffffff),
    hover: rgb(0xe9ecef),
    line: rgb(0xcfd4d9),
    text: rgb(0x1b1e21),
    quiet: rgb(0x596067),
    accent: rgb(0x22639f),
    on_accent: rgb(0xffffff),
    good: rgb(0x1f7a4a),
    warning: rgb(0x8a5a00),
    error: rgb(0xb3261e),
};

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Font {
    Title,
    Body,
    Strong,
    Small,
    Code,
}

impl Font {
    fn spec(self) -> (f32, DWRITE_FONT_WEIGHT) {
        match self {
            Font::Title => (26.0, DWRITE_FONT_WEIGHT_SEMI_BOLD),
            Font::Body => (14.0, DWRITE_FONT_WEIGHT_NORMAL),
            Font::Strong => (14.0, DWRITE_FONT_WEIGHT_SEMI_BOLD),
            Font::Small => (12.0, DWRITE_FONT_WEIGHT_NORMAL),
            Font::Code => (56.0, DWRITE_FONT_WEIGHT_SEMI_BOLD),
        }
    }
}

pub struct Look<'a> {
    /// Show how to leave full screen.
    pub hint: bool,
    /// Client size in units of 1/96 inch.
    pub size: (f32, f32),
    pub dpi: f32,
    pub theme: &'a Theme,
}

pub struct Painter {
    context: ID2D1DeviceContext,
    write: IDWriteFactory,
    brush: ID2D1SolidColorBrush,
    fonts: HashMap<Font, IDWriteTextFormat>,
    target: Option<ID2D1Bitmap1>,
}

fn d2d(r: Rect) -> D2D_RECT_F {
    D2D_RECT_F { left: r.x, top: r.y, right: r.x + r.w, bottom: r.y + r.h }
}

impl Painter {
    pub fn new(device: &Device) -> Result<Self> {
        unsafe {
            // Multithreaded, because the decoder uses the same graphics device.
            let factory: ID2D1Factory1 = D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, None)?;
            let context = factory
                .CreateDevice(&device.d3d.cast::<IDXGIDevice>()?)?
                .CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE)?;
            context.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            Ok(Self {
                write: DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?,
                brush: context.CreateSolidColorBrush(&DARK.text, None)?,
                context,
                fonts: HashMap::new(),
                target: None,
            })
        }
    }

    /// Lets go of the back buffer, which has to happen before the window changes size.
    pub fn release(&mut self) {
        unsafe { self.context.SetTarget(None) };
        self.target = None;
    }

    fn font(&mut self, font: Font) -> Result<IDWriteTextFormat> {
        if let Some(f) = self.fonts.get(&font) {
            return Ok(f.clone());
        }
        let (size, weight) = font.spec();
        let f = unsafe {
            self.write.CreateTextFormat(
                w!("Segoe UI"),
                None,
                weight,
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                size,
                w!(""),
            )?
        };
        self.fonts.insert(font, f.clone());
        Ok(f)
    }

    /// Draws wrapped text and returns its height.
    fn text(&mut self, text: &str, at: Rect, font: Font, color: Color) -> Result<f32> {
        let format = self.font(font)?;
        let wide: Vec<u16> = text.encode_utf16().collect();
        unsafe {
            let layout = self.write.CreateTextLayout(&wide, &format, at.w, at.h.max(1.0))?;
            let mut m = DWRITE_TEXT_METRICS::default();
            layout.GetMetrics(&mut m)?;
            self.brush.SetColor(&color);
            self.context.DrawTextLayout(point(at.x, at.y), &layout, &self.brush, D2D1_DRAW_TEXT_OPTIONS_CLIP);
            Ok(m.height)
        }
    }

    /// One line, centred vertically, cut off with an ellipsis when too long.
    fn line(&mut self, text: &str, at: Rect, font: Font, color: Color, centre: bool) -> Result<()> {
        let format = self.font(font)?;
        let wide: Vec<u16> = text.encode_utf16().collect();
        unsafe {
            let layout = self.write.CreateTextLayout(&wide, &format, at.w, at.h)?;
            layout.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP)?;
            layout.SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER)?;
            if centre {
                layout.SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER)?;
            }
            let dots = self.write.CreateEllipsisTrimmingSign(&format)?;
            let trim = DWRITE_TRIMMING { granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER, ..Default::default() };
            layout.SetTrimming(&trim, &dots)?;
            self.brush.SetColor(&color);
            self.context.DrawTextLayout(point(at.x, at.y), &layout, &self.brush, D2D1_DRAW_TEXT_OPTIONS_CLIP);
        }
        Ok(())
    }

    fn fill(&self, r: Rect, radius: f32, color: Color) {
        let shape = D2D1_ROUNDED_RECT { rect: d2d(r), radiusX: radius, radiusY: radius };
        unsafe {
            self.brush.SetColor(&color);
            self.context.FillRoundedRectangle(&shape, &self.brush);
        }
    }

    fn outline(&self, r: Rect, radius: f32, width: f32, color: Color) {
        // Inset by half the pen, so the line stays inside the rectangle.
        let h = width / 2.0;
        let r = Rect { x: r.x + h, y: r.y + h, w: r.w - width, h: r.h - width };
        let shape = D2D1_ROUNDED_RECT { rect: d2d(r), radiusX: radius, radiusY: radius };
        unsafe {
            self.brush.SetColor(&color);
            self.context.DrawRoundedRectangle(&shape, &self.brush, width, None);
        }
    }

    fn dot(&self, x: f32, y: f32, color: Color) {
        self.fill(Rect { x: x - 4.0, y: y - 4.0, w: 8.0, h: 8.0 }, 4.0, color);
    }

    fn button(&mut self, b: &model::Button, model: &Model, t: &Theme) -> Result<()> {
        let hover = model.hover == Some(b.action);
        let r = b.rect;
        let (font, color) = match b.style {
            Style::Primary => {
                self.fill(r, 4.0, t.accent);
                (Font::Strong, t.on_accent)
            }
            Style::Plain => {
                self.fill(r, 4.0, if hover { t.hover } else { t.surface });
                self.outline(r, 4.0, 1.0, t.line);
                (Font::Body, t.text)
            }
            Style::Choice { selected } => {
                if hover || selected {
                    self.fill(r, 4.0, if hover { t.hover } else { t.surface });
                }
                let ring = Rect { x: r.x + 10.0, y: r.y + (r.h - 16.0) / 2.0, w: 16.0, h: 16.0 };
                self.outline(ring, 8.0, if selected { 5.0 } else { 1.5 }, if selected { t.accent } else { t.quiet });
                (Font::Body, t.text)
            }
        };
        match b.style {
            Style::Choice { .. } => {
                self.line(&b.label, Rect { x: r.x + 38.0, w: r.w - 46.0, ..r }, font, color, false)?
            }
            _ => self.line(&b.label, r, font, color, true)?,
        }
        if model.focus == Some(b.action) {
            self.outline(Rect { x: r.x - 3.0, y: r.y - 3.0, w: r.w + 6.0, h: r.h + 6.0 }, 6.0, 2.0, t.text);
        }
        Ok(())
    }

    /// The Screen Mirroring symbol from Control Center: two overlapping screens.
    fn mirroring_symbol(&self, x: f32, y: f32, t: &Theme) {
        self.outline(Rect { x: x + 5.0, y, w: 17.0, h: 12.0 }, 2.5, 1.5, t.text);
        self.fill(Rect { x, y: y + 5.0, w: 17.0, h: 12.0 }, 2.5, t.window);
        self.outline(Rect { x, y: y + 5.0, w: 17.0, h: 12.0 }, 2.5, 1.5, t.text);
    }

    fn ready(&mut self, model: &Model, w: f32, h: f32, t: &Theme) -> Result<()> {
        let (x, top) = model::column(w, h);
        let width = model::COLUMN.min(w - 48.0);
        let at = |y: f32| Rect { x, y: top + y, w: width, h: 60.0 };
        self.text("Ready to mirror", at(0.0), Font::Title, t.text)?;
        self.text("Keep the iPhone and this computer on the same Wi-Fi network.", at(42.0), Font::Body, t.quiet)?;
        let steps = [
            "Open Control Center on the iPhone.".to_string(),
            "Tap Screen Mirroring.".to_string(),
            format!("Choose \u{201c}{}\u{201d}.", model.computer),
        ];
        for (i, step) in steps.iter().enumerate() {
            let y = 88.0 + i as f32 * 34.0;
            let row = Rect { h: 24.0, ..at(y) };
            self.line(&format!("{}", i + 1), Rect { w: 20.0, ..row }, Font::Strong, t.accent, false)?;
            let indent = if i == 1 {
                self.mirroring_symbol(x + 28.0, top + y + 3.0, t);
                60.0
            } else {
                28.0
            };
            self.line(step, Rect { x: x + indent, w: width - indent, ..row }, Font::Body, t.text, false)?;
        }
        let obstacle = model.obstacle.clone().map(|o| (Tone::Warning, o));
        if let Some((tone, note)) = model.note.as_ref().or(obstacle.as_ref()) {
            let color = self.tone(*tone, t);
            self.text(note, Rect { h: 80.0, ..at(200.0) }, Font::Body, color)?;
        }
        self.text("Connection mode", Rect { h: 20.0, ..at(296.0) }, Font::Small, t.quiet)?;
        Ok(())
    }

    fn tone(&self, tone: Tone, t: &Theme) -> Color {
        match tone {
            Tone::Neutral => t.quiet,
            Tone::Warning => t.warning,
            Tone::Error => t.error,
        }
    }

    fn message(&mut self, title: &str, body: &str, w: f32, h: f32, t: &Theme) -> Result<()> {
        let (x, _) = model::column(w, h);
        let y = model::message_top(h);
        let width = model::COLUMN.min(w - 48.0);
        let used = self.text(title, Rect { x, y, w: width, h: 72.0 }, Font::Title, t.text)?;
        self.text(body, Rect { x, y: y + used + 8.0, w: width, h: 60.0 }, Font::Body, t.quiet)?;
        Ok(())
    }

    fn statistics(&mut self, stats: &mut VideoStats, top: f32, t: &Theme) -> Result<()> {
        let lines = stats.lines();
        let panel = Rect { x: 12.0, y: top + 12.0, w: 380.0, h: lines.len() as f32 * 20.0 + 20.0 };
        self.fill(panel, 4.0, Color { a: 0.94, ..t.surface });
        for (i, (k, v)) in lines.iter().enumerate() {
            let row = Rect { x: panel.x + 12.0, y: panel.y + 10.0 + i as f32 * 20.0, w: 190.0, h: 20.0 };
            self.line(k, row, Font::Small, t.quiet, false)?;
            self.line(v, Rect { x: row.x + 196.0, w: 164.0, ..row }, Font::Small, t.text, false)?;
        }
        Ok(())
    }

    fn footer(&mut self, model: &Model, w: f32, h: f32, t: &Theme) -> Result<()> {
        let y = h - model::FOOTER;
        self.fill(Rect { x: 0.0, y, w, h: 1.0 }, 0.0, t.line);
        let (color, text) = match &model.screen {
            Screen::Offline => (t.quiet, "Not available to iPhones"),
            Screen::Ready if model.search_heard => (t.good, "A device nearby is looking for screens"),
            Screen::Ready => (t.good, "Waiting for an iPhone"),
            Screen::Code(_) => (t.accent, "Pairing"),
            Screen::Ask(_) => (t.accent, "Waiting for your answer"),
            Screen::Connecting(_) => (t.accent, "Connecting"),
            Screen::Mirroring(_) => (t.good, "Connected"),
        };
        self.dot(20.0, y + model::FOOTER / 2.0, color);
        self.line(text, Rect { x: 32.0, y, w: w - 170.0, h: model::FOOTER }, Font::Small, t.text, false)
    }

    /// Draws over whatever is already in the back buffer.
    pub fn draw(&mut self, chain: &Swapchain, model: &Model, stats: &mut VideoStats, look: &Look) -> Result<()> {
        let Look { hint, size, dpi, theme: t } = *look;
        let target = match &self.target {
            Some(t) => t.clone(),
            None => {
                let props = D2D1_BITMAP_PROPERTIES1 {
                    pixelFormat: D2D1_PIXEL_FORMAT {
                        format: DXGI_FORMAT_B8G8R8A8_UNORM,
                        alphaMode: D2D1_ALPHA_MODE_IGNORE,
                    },
                    dpiX: dpi,
                    dpiY: dpi,
                    bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
                    ..Default::default()
                };
                let t = unsafe { self.context.CreateBitmapFromDxgiSurface(&chain.surface()?, Some(&props))? };
                self.target.insert(t).clone()
            }
        };
        unsafe {
            self.context.SetTarget(&target);
            self.context.SetDpi(dpi, dpi);
            self.context.BeginDraw();
        }
        let content = self.content(model, stats, hint, size, t);
        let ended = unsafe { self.context.EndDraw(None, None) };
        // The video drawing binds this same buffer next time.
        unsafe { self.context.SetTarget(None) };
        content.and(ended)
    }

    fn content(
        &mut self,
        model: &Model,
        stats: &mut VideoStats,
        hint: bool,
        (w, h): (f32, f32),
        t: &Theme,
    ) -> Result<()> {
        match &model.screen {
            Screen::Offline => self.message("Starting", "Making this computer available to your iPhone.", w, h, t)?,
            Screen::Ready => self.ready(model, w, h, t)?,
            Screen::Code(code) => {
                self.message(
                    "Enter this code on the iPhone",
                    "The iPhone will be remembered on this computer.",
                    w,
                    h,
                    t,
                )?;
                let spaced: Vec<String> = code.chars().map(String::from).collect();
                let (x, _) = model::column(w, h);
                let y = model::message_top(h) + 100.0;
                self.text(&spaced.join("\u{2002}"), Rect { x, y, w: model::COLUMN, h: 90.0 }, Font::Code, t.accent)?;
            }
            Screen::Ask(name) => {
                let title = format!("Show the screen of \u{201c}{name}\u{201d}?");
                self.message(&title, "Allow this only if you just started it yourself.", w, h, t)?;
            }
            Screen::Connecting(name) => {
                let title = format!("Connecting to {name}");
                self.message(&title, "The picture appears as soon as the iPhone sends it.", w, h, t)?;
            }
            Screen::Mirroring(name) => {
                if !model.fullscreen {
                    self.fill(Rect { x: 0.0, y: 0.0, w, h: model::TOOLBAR }, 0.0, t.surface);
                    self.dot(20.0, model::TOOLBAR / 2.0, t.good);
                    let room = Rect { x: 32.0, y: 0.0, w: (w - 372.0).max(1.0), h: model::TOOLBAR };
                    self.line(name, room, Font::Strong, t.text, false)?;
                } else if hint {
                    let r = Rect { x: w / 2.0 - 120.0, y: 24.0, w: 240.0, h: 36.0 };
                    self.fill(r, 4.0, Color { a: 0.94, ..t.surface });
                    self.line("Press Esc to leave full screen", r, Font::Body, t.text, true)?;
                }
                if model.stats {
                    let top = if model.fullscreen { 0.0 } else { model::TOOLBAR };
                    self.statistics(stats, top, t)?;
                }
            }
        }
        if !matches!(model.screen, Screen::Mirroring(_)) {
            self.footer(model, w, h, t)?;
        }
        for b in model::buttons(model, w, h) {
            self.button(&b, model, t)?;
        }
        Ok(())
    }
}

/// Window title, which screen readers announce when it changes.
pub fn title(model: &Model) -> String {
    match &model.screen {
        Screen::Mirroring(n) => format!("{n} - Nearglass"),
        Screen::Ask(n) => format!("{n} wants to show its screen - Nearglass"),
        _ => "Nearglass".into(),
    }
}

fn point(x: f32, y: f32) -> windows_numerics::Vector2 {
    windows_numerics::Vector2 { X: x, Y: y }
}
