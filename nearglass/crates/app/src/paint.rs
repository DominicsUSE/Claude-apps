//! Direct2D drawing of everything except the video picture.

use crate::gpu::{Device, Swapchain};
use crate::model::{self, Icon, Model, Rect, Screen, Style, TextStyle, Tone};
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
    Heading,
    Body,
    Strong,
    Small,
    Code,
    Icon,
}

impl Font {
    fn spec(self) -> (f32, DWRITE_FONT_WEIGHT) {
        match self {
            Font::Title => (26.0, DWRITE_FONT_WEIGHT_SEMI_BOLD),
            Font::Heading => (18.0, DWRITE_FONT_WEIGHT_SEMI_BOLD),
            Font::Icon => (16.0, DWRITE_FONT_WEIGHT_NORMAL),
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
    /// How much of the window colour still covers a new screen, from 1 to 0.
    pub fade: f32,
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
                // The icon font is part of Windows 10 and 11.
                if font == Font::Icon { w!("Segoe MDL2 Assets") } else { w!("Segoe UI") },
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
            Style::Icon(icon) => {
                if hover {
                    self.fill(r, 4.0, t.hover);
                }
                let glyph = match icon {
                    Icon::Back => "\u{e72b}",
                    Icon::Settings => "\u{e713}",
                    Icon::Statistics => "\u{e9d9}",
                    Icon::FullScreen => "\u{e740}",
                };
                self.line(glyph, r, Font::Icon, t.text, true)?;
                return self.focus_ring(b, model, t);
            }
            Style::Tab { selected } => {
                if hover || selected {
                    self.fill(r, 4.0, if hover { t.hover } else { t.surface });
                }
                if selected {
                    // Beside the name in a list, below it in a row.
                    let mark = if r.w > 150.0 {
                        Rect { y: r.y + 9.0, w: 3.0, h: r.h - 18.0, ..r }
                    } else {
                        Rect { x: r.x + r.w / 2.0 - 10.0, y: r.y + r.h - 3.0, w: 20.0, h: 3.0 }
                    };
                    self.fill(mark, 1.5, t.accent);
                }
                (if selected { Font::Strong } else { Font::Body }, t.text)
            }
            Style::Switch { on } => {
                if hover {
                    self.fill(r, 4.0, t.hover);
                }
                let track = Rect { x: r.x + r.w - 52.0, y: r.y + 15.0, w: 40.0, h: 20.0 };
                if on {
                    self.fill(track, 10.0, t.accent);
                } else {
                    self.outline(track, 10.0, 1.5, t.quiet);
                }
                let knob = Rect { x: track.x + if on { 24.0 } else { 4.0 }, y: track.y + 4.0, w: 12.0, h: 12.0 };
                self.fill(knob, 6.0, if on { t.on_accent } else { t.quiet });
                let state = Rect { x: track.x - 34.0, w: 30.0, ..track };
                self.line(if on { "On" } else { "Off" }, state, Font::Small, t.quiet, false)?;
                let text = Rect { x: r.x + 8.0, y: r.y + 5.0, w: r.w - 100.0, h: 20.0 };
                self.line(&b.label, text, Font::Body, t.text, false)?;
                self.line(&b.detail, Rect { y: r.y + 25.0, h: 18.0, ..text }, Font::Small, t.quiet, false)?;
                return self.focus_ring(b, model, t);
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
            Style::Tab { .. } if r.w > 150.0 => {
                self.line(&b.label, Rect { x: r.x + 14.0, w: r.w - 20.0, ..r }, font, color, false)?
            }
            _ => self.line(&b.label, r, font, color, true)?,
        }
        self.focus_ring(b, model, t)
    }

    fn focus_ring(&self, b: &model::Button, model: &Model, t: &Theme) -> Result<()> {
        let r = b.rect;
        if model.focus == Some(b.action) {
            self.outline(Rect { x: r.x - 3.0, y: r.y - 3.0, w: r.w + 6.0, h: r.h + 6.0 }, 6.0, 2.0, t.text);
        }
        Ok(())
    }

    /// Names the icon button under the pointer or the keyboard focus.
    fn tooltip(&mut self, all: &[model::Button], model: &Model, w: f32, t: &Theme) -> Result<()> {
        let at = model.hover.or(model.focus);
        let Some(b) = all.iter().find(|b| matches!(b.style, Style::Icon(_)) && Some(b.action) == at) else {
            return Ok(());
        };
        let width = b.label.len() as f32 * 7.0 + 20.0;
        let x = (b.rect.x + (b.rect.w - width) / 2.0).clamp(4.0, (w - width - 4.0).max(4.0));
        let r = Rect { x, y: b.rect.y + b.rect.h + 8.0, w: width, h: 26.0 };
        self.fill(r, 4.0, t.surface);
        self.outline(r, 4.0, 1.0, t.line);
        self.line(&b.label, r, Font::Small, t.text, true)
    }

    /// Two overlapping screens, the shape to look for in Control Center.
    fn mirroring_symbol(&self, x: f32, y: f32, scale: f32, color: Color, behind: Color) {
        let r = |dx: f32, dy: f32| Rect { x: x + dx * scale, y: y + dy * scale, w: 17.0 * scale, h: 12.0 * scale };
        let (radius, pen) = (2.5 * scale, 1.5 * scale);
        self.outline(r(5.0, 0.0), radius, pen, color);
        self.fill(r(0.0, 5.0), radius, behind);
        self.outline(r(0.0, 5.0), radius, pen, color);
    }

    /// The app icon.
    fn logo(&self, x: f32, y: f32, size: f32) {
        let r =
            |x0: f32, y0: f32, w: f32, h: f32| Rect { x: x + x0 * size, y: y + y0 * size, w: w * size, h: h * size };
        let (dark, screen, phone) = (rgb(0x20262d), rgb(0x3d4650), rgb(0xebeff3));
        self.fill(r(0.0, 0.13, 1.0, 0.66), 0.12 * size, dark);
        self.fill(r(0.06, 0.19, 0.88, 0.54), 0.06 * size, screen);
        self.fill(r(0.33, 0.0, 0.34, 0.68), 0.09 * size, dark);
        self.fill(r(0.37, 0.05, 0.26, 0.58), 0.05 * size, phone);
        self.fill(r(0.3, 0.87, 0.4, 0.08), 0.04 * size, rgb(0x6c7681));
    }

    /// An iPhone with Control Center open, so the right button is easy to recognise.
    fn control_center(&self, at: Rect, t: &Theme) {
        self.fill(at, 26.0, t.surface);
        self.outline(at, 26.0, 2.0, t.quiet);
        self.fill(Rect { x: at.x + at.w / 2.0 - 22.0, y: at.y + 12.0, w: 44.0, h: 11.0 }, 5.5, t.line);
        // Four columns. Large tiles take two by two, the marked one is Screen Mirroring.
        let (left, top, step, tile) = (at.x + 15.0, at.y + 52.0, 32.5, 28.0);
        let cell = |c: f32, r: f32, w: f32, h: f32| Rect {
            x: left + c * step,
            y: top + r * step,
            w: tile + (w - 1.0) * step,
            h: tile + (h - 1.0) * step,
        };
        for r in [
            cell(0.0, 0.0, 2.0, 2.0),
            cell(2.0, 0.0, 2.0, 2.0),
            cell(0.0, 2.0, 1.0, 1.0),
            cell(2.0, 2.0, 1.0, 2.0),
            cell(3.0, 2.0, 1.0, 2.0),
            cell(0.0, 3.0, 2.0, 1.0),
            cell(0.0, 4.0, 1.0, 1.0),
            cell(1.0, 4.0, 1.0, 1.0),
            cell(2.0, 4.0, 1.0, 1.0),
            cell(3.0, 4.0, 1.0, 1.0),
        ] {
            self.fill(r, 8.0, t.hover);
        }
        let marked = cell(1.0, 2.0, 1.0, 1.0);
        self.fill(marked, 8.0, t.accent);
        self.mirroring_symbol(marked.x + 5.2, marked.y + 7.2, 0.8, t.on_accent, t.accent);
        let ring = Rect { x: marked.x - 4.0, y: marked.y - 4.0, w: marked.w + 8.0, h: marked.h + 8.0 };
        self.outline(ring, 11.0, 2.0, t.accent);
    }

    fn welcome(&mut self, model: &Model, w: f32, h: f32, t: &Theme) -> Result<()> {
        let (x, top, width) = (model::left(w), model::welcome_top(h), model::column_width(w));
        let at = |y: f32, h: f32| Rect { x, y: top + y, w: width, h };
        self.logo(x, top, 64.0);
        self.text("Nearglass", at(84.0, 36.0), Font::Title, t.text)?;
        self.text(
            "Shows your iPhone\u{2019}s screen on this computer, over your own Wi-Fi. Nothing to install on the iPhone.",
            at(124.0, 40.0),
            Font::Body,
            t.text,
        )?;
        self.text(
            "After you start, open Control Center on the iPhone, tap Screen Mirroring and choose this computer. \
             You decide here whether the picture is shown.",
            at(176.0, 60.0),
            Font::Body,
            t.quiet,
        )?;
        if let Some(network) = model.network {
            let bad = network == Err(model::Obstacle::NoNetwork);
            self.dot(x + 4.0, top + 260.0, if bad { t.warning } else { t.good });
            let text = if bad { "Not connected to a network" } else { "Connected to a network" };
            self.line(text, Rect { x: x + 16.0, ..at(250.0, 20.0) }, Font::Small, t.quiet, false)?;
        }
        if let Some(text) = model.obstacle_text() {
            self.text(&text, at(model::WELCOME_NOTE, 52.0), Font::Small, t.warning)?;
        }
        Ok(())
    }

    fn settings(&mut self, labels: &[model::Label], t: &Theme) -> Result<()> {
        for l in labels {
            match l.style {
                TextStyle::Heading => self.line(&l.text, l.rect, Font::Heading, t.text, false)?,
                TextStyle::Strong => self.line(&l.text, l.rect, Font::Strong, t.text, false)?,
                TextStyle::Quiet => _ = self.text(&l.text, l.rect, Font::Small, t.quiet)?,
                TextStyle::Warning => _ = self.text(&l.text, l.rect, Font::Small, t.warning)?,
            }
        }
        Ok(())
    }

    fn ready(&mut self, model: &Model, w: f32, h: f32, t: &Theme) -> Result<()> {
        let (x, top, drawing) = model::ready_layout(w, h);
        let width = model::column_width(w);
        let at = |y: f32| Rect { x, y: top + y, w: width, h: 60.0 };
        let title = if model.obstacle().is_some() { "One thing left to do" } else { "Ready to mirror" };
        self.text(title, at(0.0), Font::Title, t.text)?;
        self.text("Keep the iPhone and this computer on the same Wi-Fi network.", at(42.0), Font::Body, t.quiet)?;
        let steps = [
            "Open Control Center on the iPhone.".to_string(),
            "Tap Screen Mirroring.".to_string(),
            format!("Choose \u{201c}{}\u{201d}.", model.computer),
        ];
        for (i, step) in steps.iter().enumerate() {
            let row = Rect { h: 24.0, ..at(94.0 + i as f32 * 36.0) };
            self.line(&format!("{}", i + 1), Rect { w: 20.0, ..row }, Font::Strong, t.accent, false)?;
            let indent = if i == 1 && drawing.is_none() {
                self.mirroring_symbol(x + 28.0, row.y + 3.0, 1.0, t.text, t.window);
                60.0
            } else {
                28.0
            };
            self.line(step, Rect { x: x + indent, w: width - indent, ..row }, Font::Body, t.text, false)?;
        }
        if let Some(r) = drawing {
            self.control_center(r, t);
        }
        let obstacle = model.obstacle_text().map(|text| (Tone::Warning, text));
        if let Some((tone, note)) = model.note.as_ref().or(obstacle.as_ref()) {
            let color = self.tone(*tone, t);
            self.text(note, Rect { h: 80.0, ..at(model::READY_NOTE) }, Font::Body, color)?;
        }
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
        let (x, y, width) = (model::left(w), model::message_top(h), model::column_width(w));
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
        let (tone, text) = status(model);
        let color = match tone {
            Status::Off => t.quiet,
            Status::Good => t.good,
            Status::Busy => t.accent,
            Status::Warning => t.warning,
        };
        self.dot(20.0, y + model::FOOTER / 2.0, color);
        self.line(text, Rect { x: 32.0, y, w: w - 170.0, h: model::FOOTER }, Font::Small, t.text, false)
    }

    /// Draws over whatever is already in the back buffer.
    pub fn draw(&mut self, chain: &Swapchain, model: &Model, stats: &mut VideoStats, look: &Look) -> Result<()> {
        let Look { dpi, .. } = *look;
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
        let content = self.content(model, stats, look);
        let ended = unsafe { self.context.EndDraw(None, None) };
        // The video drawing binds this same buffer next time.
        unsafe { self.context.SetTarget(None) };
        content.and(ended)
    }

    fn content(&mut self, model: &Model, stats: &mut VideoStats, look: &Look) -> Result<()> {
        let Look { hint, fade, size: (w, h), theme: t, .. } = *look;
        let buttons = model::buttons(model, w, h);
        if model.section.is_some() {
            self.settings(&model::settings_page(model, w, h).0, t)?;
        } else {
            self.screen(model, stats, hint, (w, h), t)?;
        }
        for b in &buttons {
            self.button(b, model, t)?;
        }
        self.tooltip(&buttons, model, w, t)?;
        if fade > 0.0 {
            self.fill(Rect { x: 0.0, y: 0.0, w, h }, 0.0, Color { a: fade, ..t.window });
        }
        Ok(())
    }

    fn screen(
        &mut self,
        model: &Model,
        stats: &mut VideoStats,
        hint: bool,
        (w, h): (f32, f32),
        t: &Theme,
    ) -> Result<()> {
        match &model.screen {
            Screen::Welcome => self.welcome(model, w, h, t)?,
            Screen::Off => {
                let why = model.note.as_ref().map_or("iPhones cannot see this computer now.", |n| n.1.as_str());
                self.message("Not receiving", why, w, h, t)?
            }
            Screen::Starting => self.message("Starting", "Making this computer visible to your iPhone.", w, h, t)?,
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
                let (x, y) = (model::left(w), model::message_top(h) + 100.0);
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
                    let room = Rect { x: 32.0, y: 0.0, w: (w - 296.0).max(1.0), h: model::TOOLBAR };
                    self.line(name, room, Font::Strong, t.text, false)?;
                } else if hint {
                    let r = Rect { x: w / 2.0 - 120.0, y: 24.0, w: 240.0, h: 36.0 };
                    self.fill(r, 4.0, Color { a: 0.94, ..t.surface });
                    self.line("Press Esc to leave full screen", r, Font::Body, t.text, true)?;
                }
                if model.settings.stats {
                    let top = if model.fullscreen { 0.0 } else { model::TOOLBAR };
                    self.statistics(stats, top, t)?;
                }
            }
        }
        if !matches!(model.screen, Screen::Mirroring(_)) {
            self.footer(model, w, h, t)?;
        }
        Ok(())
    }
}

pub enum Status {
    Off,
    Good,
    Busy,
    Warning,
}

/// The connection state in a few words, for the footer and the notification icon.
pub fn status(model: &Model) -> (Status, &'static str) {
    match &model.screen {
        Screen::Welcome | Screen::Off => (Status::Off, "Not receiving"),
        Screen::Starting => (Status::Off, "Starting"),
        Screen::Ready if model.reached => (Status::Busy, "An iPhone has reached this computer"),
        Screen::Ready if model.obstacle().is_some() => (Status::Warning, "iPhones may not see this computer"),
        Screen::Ready if model.search_heard => (Status::Good, "A device nearby is looking for screens"),
        Screen::Ready => (Status::Good, "Waiting for an iPhone"),
        Screen::Code(_) => (Status::Busy, "Pairing"),
        Screen::Ask(_) => (Status::Busy, "Waiting for your answer"),
        Screen::Connecting(_) => (Status::Busy, "Connecting"),
        Screen::Mirroring(_) => (Status::Good, "Connected"),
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
