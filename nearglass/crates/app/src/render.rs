//! The drawing thread. It sleeps until there is a new picture or something on screen changes.

use crate::app::{App, Command, Work};
use crate::gpu::{Device, Swapchain, VideoLayer};
use crate::model::{self, Rect, Screen};
use crate::paint::{Look, Painter, DARK, LIGHT};
use std::sync::atomic::Ordering::Relaxed;
use std::sync::Arc;
use std::time::{Duration, Instant};
use windows::core::Result;
use windows::Win32::Foundation::HWND;

struct Stage {
    device: Device,
    chain: Swapchain,
    video: VideoLayer,
    painter: Painter,
    dpi: u64,
    /// The last frame was still partly covered, so another one has to follow.
    fading: bool,
}

impl Stage {
    fn new(app: &App, window: HWND) -> Result<Self> {
        let device = Device::new()?;
        app.log(&format!("graphics: {}, decodes H.264: {}", device.adapter, device.decodes_h264));
        let stage = Self {
            chain: Swapchain::new(&device, window, size(app))?,
            video: VideoLayer::new(&device)?,
            painter: Painter::new(&device)?,
            dpi: app.dpi.load(Relaxed),
            fading: false,
            device: device.clone(),
        };
        *app.device.lock().unwrap() = Some(device);
        Ok(stage)
    }

    fn draw(&mut self, app: &App) -> Result<()> {
        let (size, dpi) = (size(app), app.dpi.load(Relaxed));
        if self.chain.needs_resize(size) || self.dpi != dpi {
            self.painter.release();
            self.chain.resize(&self.device, size)?;
            self.dpi = dpi;
        }
        self.chain.wait();
        // Taken as late as possible, so this is the newest picture there is.
        let picture = app.take_picture();
        let began = Instant::now();
        if let Some(p) = &picture {
            self.video.upload(&self.device, p)?;
        }

        let model = app.model.lock().unwrap();
        let mirroring = model.showing_video();
        if !matches!(model.screen, Screen::Mirroring(_)) && picture.is_none() {
            self.video.clear();
        }
        let theme = if app.dark.load(Relaxed) { &DARK } else { &LIGHT };
        let fullscreen = mirroring && model.fullscreen;
        let back =
            if fullscreen { [0.0, 0.0, 0.0, 1.0] } else { [theme.window.r, theme.window.g, theme.window.b, 1.0] };
        self.chain.begin(&self.device, back)?;
        let scale = dpi as f32 / 96.0;
        let logical = (size.0 as f32 / scale, size.1 as f32 / scale);
        if let Some(shape) = self.video.picture_size.filter(|_| mirroring) {
            let a = model::video_area(&model, logical.0, logical.1);
            let pixels = Rect { x: a.x * scale, y: (a.y * scale).round(), w: a.w * scale, h: a.h * scale };
            self.video.draw(&self.device, model::fit(pixels, shape, model.settings.enlarge));
        }
        let hint = app.hint_until.lock().unwrap().is_some_and(|t| Instant::now() < t);
        {
            let mut stats = app.stats.lock().unwrap();
            let fade = app.fade();
            self.fading = fade > 0.0;
            let look = Look { hint, fade, size: logical, dpi: dpi as f32, theme };
            self.painter.draw(&self.chain, &model, &mut stats, &look)?;
        }
        drop(model);
        self.chain.present()?;

        if let Some(p) = picture {
            let now = Instant::now();
            let mut s = app.stats.lock().unwrap();
            s.shown.tick(now);
            s.total_shown += 1;
            s.draw.add(now - began);
            s.receive_to_present.add(now - p.received);
            if let Some(age) = app.clock().and_then(|c| c.age(p.stamp)) {
                s.phone_to_present.add(age);
            }
        }
        Ok(())
    }
}

fn size(app: &App) -> (u32, u32) {
    let packed = app.client.load(Relaxed);
    (((packed >> 32) as u32).max(1), (packed as u32).max(1))
}

pub fn run(app: Arc<App>, window: isize) {
    let window = HWND(window as *mut _);
    let mut stage: Option<Stage> = None;
    let mut failures = 0;
    loop {
        let live = {
            let m = app.model.lock().unwrap();
            m.settings.stats && m.showing_video()
        };
        let hint = app.hint_until.lock().unwrap().is_some_and(|t| Instant::now() < t);
        let refresh = if stage.as_ref().is_some_and(|s| s.fading) {
            Some(Duration::from_millis(15))
        } else {
            (live || hint).then_some(Duration::from_millis(500))
        };
        if let Work::Quit = app.wait_for_work(refresh) {
            return;
        }
        let result = match &mut stage {
            Some(s) => s.draw(&app),
            None => Stage::new(&app, window).and_then(|s| stage.insert(s).draw(&app)),
        };
        match result {
            Ok(()) => failures = 0,
            Err(e) => {
                // Usually a driver update or a remote desktop switch. Build everything again.
                app.log(&format!("drawing failed: {e}"));
                stage = None;
                // Pictures already decoded belong to the lost device.
                app.command(Command::Disconnect);
                drop(app.take_picture());
                *app.device.lock().unwrap() = None;
                failures += 1;
                std::thread::sleep(Duration::from_millis(200 * failures.min(10)));
                app.redraw();
            }
        }
    }
}
