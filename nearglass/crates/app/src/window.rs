//! The window: input, full screen, theme and startup. Drawing happens on another thread.

use crate::app::{self, App, Command};
use crate::model::{self, Action, Screen, Switch, Tone};
use crate::settings::Appearance;
use crate::shell::{self, Choice};
use crate::{paint, render};
use std::sync::atomic::Ordering::Relaxed;
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};
use windows::core::{w, Error, Result, BOOL, HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DwmSetWindowAttribute, DWMWA_USE_IMMERSIVE_DARK_MODE};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::DataExchange::{CloseClipboard, EmptyClipboard, OpenClipboard, SetClipboardData};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE};
use windows::Win32::System::Ole::CF_UNICODETEXT;
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_DWORD};
use windows::Win32::System::SystemInformation::{ComputerNamePhysicalDnsHostname, GetComputerNameExW};
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::Controls::WM_MOUSELEAVE;
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForSystem, GetDpiForWindow};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;

const CLASS: PCWSTR = w!("NearglassWindow");
const DEFAULT_SIZE: (i32, i32) = (900, 680);
/// Sent by other threads when the window title or full-screen state may need to change.
const WM_SYNC: u32 = WM_APP + 1;
const WM_ATTENTION: u32 = WM_APP + 2;
// WM_APP + 3 is the notification icon.
const WM_QUIT_APP: u32 = WM_APP + 4;
const HINT_TIME: Duration = Duration::from_secs(3);
const CURSOR_TIMER: usize = 1;

static APP: OnceLock<Arc<App>> = OnceLock::new();

/// Used by the window thread only.
struct View {
    before_fullscreen: Option<(WINDOWPLACEMENT, WINDOW_STYLE)>,
    pressed: Option<Action>,
    tracking_mouse: bool,
    cursor_hidden: bool,
    title: String,
    /// Broadcast when Explorer restarts and has lost every notification icon.
    taskbar_created: u32,
    mirroring: bool,
    on_top: bool,
}

/// Asks a running copy to close, and waits for it. The uninstaller needs its files free.
pub fn quit_other() {
    let other = || unsafe { FindWindowW(CLASS, None) };
    if let Ok(w) = other() {
        _ = unsafe { PostMessageW(Some(w), WM_QUIT_APP, WPARAM(0), LPARAM(0)) };
    }
    let until = Instant::now() + Duration::from_secs(8);
    while other().is_ok() && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(50));
    }
}

pub fn run(background: bool) {
    if let Err(e) = start(background) {
        let text = HSTRING::from(format!("Nearglass could not start.\n\n{}", e.message()));
        unsafe { MessageBoxW(None, &text, w!("Nearglass"), MB_ICONERROR) };
    }
}

fn start(background: bool) -> Result<()> {
    unsafe {
        // Kept for the life of the process: a second copy would compete for the same port.
        let _only = CreateMutexW(None, false, w!("Local\\NearglassRunning"))?;
        if GetLastError() == ERROR_ALREADY_EXISTS {
            if let Ok(other) = FindWindowW(CLASS, None) {
                if !background {
                    bring_forward(other);
                }
            }
            return Ok(());
        }

        let instance: HINSTANCE = GetModuleHandleW(None)?.into();
        let class = WNDCLASSEXW {
            cbSize: size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(procedure),
            hInstance: instance,
            hIcon: LoadIconW(Some(instance), PCWSTR(std::ptr::without_provenance(1))).unwrap_or_default(),
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            lpszClassName: CLASS,
            ..Default::default()
        };
        if RegisterClassExW(&class) == 0 {
            return Err(Error::from_win32());
        }
        let dpi = GetDpiForSystem();
        let (width, height) = outer_size(DEFAULT_SIZE, dpi)?;
        let window = CreateWindowExW(
            WINDOW_EX_STYLE::default(),
            CLASS,
            w!("Nearglass"),
            WS_OVERLAPPEDWINDOW,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            width,
            height,
            None,
            None,
            Some(instance),
            None,
        )?;

        let handle = window.0 as isize;
        let attention = move || _ = PostMessageW(Some(HWND(handle as *mut _)), WM_ATTENTION, WPARAM(0), LPARAM(0));
        let sync = move || _ = PostMessageW(Some(HWND(handle as *mut _)), WM_SYNC, WPARAM(0), LPARAM(0));
        let (app, queue) = App::new(computer_name(), app::load_settings(), Box::new(attention), Box::new(sync));
        let view = Box::new(View {
            before_fullscreen: None,
            pressed: None,
            tracking_mouse: false,
            cursor_hidden: false,
            title: String::new(),
            taskbar_created: RegisterWindowMessageW(w!("TaskbarCreated")),
            mirroring: false,
            on_top: false,
        });
        SetWindowLongPtrW(window, GWLP_USERDATA, Box::into_raw(view) as isize);
        _ = APP.set(app.clone());
        let settings = app.model.lock().unwrap().settings.clone();
        restore_position(window, &settings);
        store_size(window, &app);
        apply_theme(window, &app);
        app.edit(|m| m.open_with_windows = shell::opens_with_windows());
        if settings.tray {
            shell::show_icon(window, "Nearglass");
        }

        let renderer = std::thread::Builder::new().name("render".into()).spawn({
            let app = app.clone();
            move || render::run(app, handle)
        });
        std::thread::Builder::new().name("network".into()).spawn({
            let app = app.clone();
            move || crate::network::watch(app)
        })?;
        let controller = std::thread::Builder::new().name("controller".into()).spawn({
            let app = app.clone();
            move || app::control(app, queue)
        });
        let (Ok(renderer), Ok(controller)) = (renderer, controller) else { return Err(E_OUTOFMEMORY.into()) };
        if settings.welcomed && settings.receive_on_open {
            app.command(Command::Start);
        }
        app.redraw();
        let show = match (background, settings.tray, settings.maximized) {
            (true, true, _) => SW_HIDE,
            (true, false, _) => SW_SHOWMINNOACTIVE,
            (false, _, true) => SW_SHOWMAXIMIZED,
            (false, _, false) => SW_SHOWDEFAULT,
        };
        _ = ShowWindow(window, show);

        let mut message = MSG::default();
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        app.command(Command::Quit);
        _ = controller.join();
        app.quit_renderer();
        _ = renderer.join();
        Ok(())
    }
}

fn outer_size((w, h): (i32, i32), dpi: u32) -> Result<(i32, i32)> {
    let scale = |v: i32| v * dpi as i32 / 96;
    let mut r = RECT { left: 0, top: 0, right: scale(w), bottom: scale(h) };
    unsafe { AdjustWindowRectExForDpi(&mut r, WS_OVERLAPPEDWINDOW, false, WINDOW_EX_STYLE::default(), dpi)? };
    Ok((r.right - r.left, r.bottom - r.top))
}

fn restore_position(window: HWND, settings: &crate::settings::Settings) {
    let Some([left, top, right, bottom]) = settings.window else { return };
    let place = RECT { left, top, right, bottom };
    unsafe {
        // The monitor it was on may be gone.
        if MonitorFromRect(&place, MONITOR_DEFAULTTONULL).is_invalid() {
            return;
        }
        let mut p = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
        if GetWindowPlacement(window, &mut p).is_ok() {
            p.showCmd = SW_HIDE.0 as u32;
            p.rcNormalPosition = place;
            _ = SetWindowPlacement(window, &p);
        }
    }
}

fn save_position(window: HWND, app: &App, v: &View) {
    let mut p = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
    match &v.before_fullscreen {
        Some((before, _)) => p = *before,
        None if unsafe { GetWindowPlacement(window, &mut p) }.is_err() => return,
        None => {}
    }
    let r = p.rcNormalPosition;
    app.change(|s| {
        s.window = Some([r.left, r.top, r.right, r.bottom]);
        s.maximized = p.showCmd == SW_SHOWMAXIMIZED.0 as u32 || p.flags.contains(WPF_RESTORETOMAXIMIZED);
    });
}

fn bring_forward(window: HWND) {
    unsafe {
        _ = ShowWindow(window, if IsIconic(window).as_bool() { SW_RESTORE } else { SW_SHOW });
        _ = SetForegroundWindow(window);
    }
}

fn computer_name() -> String {
    let mut buf = [0u16; 256];
    let mut len = buf.len() as u32;
    let read = unsafe { GetComputerNameExW(ComputerNamePhysicalDnsHostname, Some(PWSTR(buf.as_mut_ptr())), &mut len) };
    let name = String::from_utf16_lossy(&buf[..len.min(256) as usize]);
    // A service name may hold at most 63 bytes.
    let name: String = name.chars().filter(|c| !c.is_control()).take(40).collect();
    if read.is_ok() && !name.is_empty() && name.len() <= 63 {
        name
    } else {
        "Windows PC".into()
    }
}

fn store_size(window: HWND, app: &App) {
    let mut r = RECT::default();
    unsafe {
        if GetClientRect(window, &mut r).is_ok() && r.right > 0 && r.bottom > 0 {
            app.client.store((r.right as u64) << 32 | r.bottom as u64, Relaxed);
        }
        app.dpi.store(u64::from(GetDpiForWindow(window).max(96)), Relaxed);
    }
}

fn apply_theme(window: HWND, app: &App) {
    let (mut light, mut size) = (0u32, 4u32);
    unsafe {
        _ = RegGetValueW(
            HKEY_CURRENT_USER,
            w!("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
            w!("AppsUseLightTheme"),
            RRF_RT_REG_DWORD,
            None,
            Some((&raw mut light).cast()),
            Some(&mut size),
        );
        let dark = match app.model.lock().unwrap().settings.appearance {
            Appearance::System => light == 0,
            Appearance::Light => false,
            Appearance::Dark => true,
        };
        app.dark.store(dark, Relaxed);
        let mut animate = BOOL::from(true);
        let into = Some((&raw mut animate).cast());
        _ = SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, into, Default::default());
        app.animate.store(animate.as_bool(), Relaxed);
        let dark = BOOL::from(dark);
        _ = DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, (&raw const dark).cast(), 4);
        // Windows 10 repaints the title bar only when the window gains or loses focus.
        let focused = GetForegroundWindow() == window;
        for active in [!focused, focused] {
            SendMessageW(window, WM_NCACTIVATE, Some(WPARAM(active.into())), Some(LPARAM(0)));
        }
    }
    app.redraw();
}

/// Client size in units of 1/96 inch.
fn logical(app: &App) -> (f32, f32) {
    let (c, scale) = (app.client.load(Relaxed), app.dpi.load(Relaxed) as f32 / 96.0);
    ((c >> 32) as f32 / scale, (c as u32) as f32 / scale)
}

fn hit(app: &App, at: LPARAM) -> Option<Action> {
    let scale = app.dpi.load(Relaxed) as f32 / 96.0;
    let (x, y) = (at.0 as i16 as f32 / scale, (at.0 >> 16) as i16 as f32 / scale);
    let (w, h) = logical(app);
    let model = app.model.lock().unwrap();
    model::buttons(&model, w, h).into_iter().find(|b| b.rect.contains(x, y)).map(|b| b.action)
}

fn perform(window: HWND, app: &App, action: Action) {
    match action {
        Action::Start => {
            app.change(|s| s.welcomed = true);
            app.command(Command::Start);
        }
        Action::Fix => {
            let (obstacle, network) = {
                let m = app.model.lock().unwrap();
                (m.obstacle(), m.public_network.as_ref().map(|n| n.1.clone()))
            };
            // Windows waits for the permission dialog, and this window has to stay alive meanwhile.
            std::thread::spawn(move || {
                let failed = obstacle.is_some_and(|o| !shell::fix(o, network));
                if let Some(app) = APP.get().filter(|_| failed) {
                    app.note(
                        Tone::Error,
                        "Windows did not make the change. Try again and choose Yes when Windows asks for permission.",
                    );
                }
            });
        }
        Action::OpenSettings => app.edit(|m| {
            m.section = Some(model::Section::General);
            m.note = None;
        }),
        Action::CloseSettings => app.edit(|m| {
            m.section = None;
            m.note = m.note.take().filter(|n| n.0 != Tone::Neutral);
        }),
        Action::Show(s) => app.edit(|m| m.section = Some(s)),
        Action::Look(a) => {
            app.change(|s| s.appearance = a);
            apply_theme(window, app);
        }
        Action::Toggle(s) => toggle(window, app, s),
        Action::Forget(i) => {
            let id = app.model.lock().unwrap().phones.get(i).map(|p| p.id.clone());
            if let Some(id) = id {
                app.forget(Some(&id));
            }
        }
        Action::ForgetAll => app.forget(None),
        Action::ClearLog => {
            app.clear_log();
            app.edit(|m| m.note = Some((Tone::Neutral, "Log cleared.".into())));
        }
        Action::Licences => {
            let file = app::data_folder().map(|d| d.join("licences.txt"));
            let opened = file.is_some_and(|f| {
                std::fs::write(&f, include_str!("../../../THIRD-PARTY.txt")).is_ok()
                    && shell::open(&f.to_string_lossy())
            });
            if !opened {
                app.edit(|m| m.note = Some((Tone::Error, "The licences could not be opened.".into())));
            }
        }
        Action::Allow => app.answer(true),
        Action::Decline => app.answer(false),
        Action::Disconnect => app.command(Command::Disconnect),
        Action::ToggleFullscreen => {
            let on = app.model.lock().unwrap().fullscreen;
            set_fullscreen(window, app, !on);
        }
        Action::CopyReport => {
            let copied = copy(window, &app.report()).is_ok();
            let text =
                if copied { "Report copied. Paste it into a message." } else { "The clipboard is in use. Try again." };
            app.edit(|m| m.note = Some((model::Tone::Neutral, text.into())));
        }
    }
}

fn toggle(window: HWND, app: &App, s: Switch) {
    match s {
        Switch::Receiving => {
            let on = app.model.lock().unwrap().receiving();
            app.command(if on { Command::Stop } else { Command::Start });
            app.change(|s| s.welcomed = true);
        }
        Switch::OpenWithWindows => {
            let wanted = !app.model.lock().unwrap().open_with_windows;
            if let Err(e) = shell::set_open_with_windows(wanted) {
                app.log(&format!("start with Windows not changed: {e}"));
            }
            app.edit(|m| m.open_with_windows = shell::opens_with_windows());
        }
        Switch::Tray => {
            app.change(|s| s.tray = !s.tray);
            if app.model.lock().unwrap().settings.tray {
                shell::show_icon(window, "Nearglass");
            } else {
                shell::hide_icon(window);
            }
        }
        Switch::ReceiveOnOpen => app.change(|s| s.receive_on_open = !s.receive_on_open),
        Switch::GraphicsCard => app.change(|s| s.graphics_card = !s.graphics_card),
        Switch::Enlarge => app.change(|s| s.enlarge = !s.enlarge),
        Switch::FullscreenOnConnect => app.change(|s| s.fullscreen_on_connect = !s.fullscreen_on_connect),
        Switch::Stats => app.change(|s| s.stats = !s.stats),
        Switch::OnTop => {
            app.change(|s| s.on_top = !s.on_top);
            keep_on_top(window, app);
        }
    }
}

fn keep_on_top(window: HWND, app: &App) {
    let wanted = {
        let m = app.model.lock().unwrap();
        m.settings.on_top && matches!(m.screen, Screen::Mirroring(_))
    };
    if let Some(v) = view(window).filter(|v| v.on_top != wanted) {
        v.on_top = wanted;
        let place = if wanted { HWND_TOPMOST } else { HWND_NOTOPMOST };
        _ = unsafe { SetWindowPos(window, Some(place), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE) };
    }
}

/// Follows a change of screen: title, notification icon, full screen, visibility.
fn follow(window: HWND, app: &App) {
    let (title, screen, settings) = {
        let m = app.model.lock().unwrap();
        (paint::title(&m), m.screen.clone(), m.settings.clone())
    };
    let mirroring = matches!(screen, Screen::Mirroring(_));
    let Some(v) = view(window) else { return };
    let began = mirroring && !v.mirroring;
    v.mirroring = mirroring;
    if v.title != title {
        _ = unsafe { SetWindowTextW(window, &HSTRING::from(&title)) };
        v.title = title;
    }
    if settings.tray {
        // The lock must be free again before Windows is called.
        let status = paint::status(&app.model.lock().unwrap()).1;
        shell::show_icon(window, &format!("Nearglass - {status}"));
    }
    keep_on_top(window, app);
    if !mirroring {
        set_fullscreen(window, app, false);
    } else if began {
        if !unsafe { IsWindowVisible(window) }.as_bool() {
            bring_forward(window);
        }
        if settings.fullscreen_on_connect {
            set_fullscreen(window, app, true);
        }
    }
}

fn tray_menu(window: HWND, app: &App) {
    let (receiving, mirroring) = {
        let m = app.model.lock().unwrap();
        (m.receiving(), matches!(m.screen, Screen::Mirroring(_)))
    };
    match shell::menu(window, receiving, mirroring) {
        Some(Choice::Open) => bring_forward(window),
        Some(Choice::Receiving) => toggle(window, app, Switch::Receiving),
        Some(Choice::Disconnect) => app.command(Command::Disconnect),
        Some(Choice::Quit) => _ = unsafe { DestroyWindow(window) },
        None => {}
    }
}

fn copy(window: HWND, text: &str) -> Result<()> {
    let wide: Vec<u16> = text.encode_utf16().chain([0]).collect();
    unsafe {
        OpenClipboard(Some(window))?;
        let result = (|| {
            EmptyClipboard()?;
            let memory = GlobalAlloc(GMEM_MOVEABLE, wide.len() * 2)?;
            let to = GlobalLock(memory).cast::<u16>();
            if to.is_null() {
                return Err(Error::from_win32());
            }
            std::ptr::copy_nonoverlapping(wide.as_ptr(), to, wide.len());
            _ = GlobalUnlock(memory);
            // On success the clipboard owns the memory.
            SetClipboardData(CF_UNICODETEXT.0 as u32, Some(HANDLE(memory.0)))?;
            Ok(())
        })();
        _ = CloseClipboard();
        result
    }
}

fn view<'a>(window: HWND) -> Option<&'a mut View> {
    unsafe { (GetWindowLongPtrW(window, GWLP_USERDATA) as *mut View).as_mut() }
}

fn set_fullscreen(window: HWND, app: &App, on: bool) {
    let Some(v) = view(window) else { return };
    if on == v.before_fullscreen.is_some() || (on && !matches!(app.model.lock().unwrap().screen, Screen::Mirroring(_)))
    {
        return;
    }
    // Set first: the size change below already draws with the new layout.
    app.model.lock().unwrap().fullscreen = on;
    unsafe {
        if on {
            let mut placement = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
            _ = GetWindowPlacement(window, &mut placement);
            let style = WINDOW_STYLE(GetWindowLongW(window, GWL_STYLE) as u32);
            v.before_fullscreen = Some((placement, style));
            let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
            _ = GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &mut info);
            let r = info.rcMonitor;
            SetWindowLongW(window, GWL_STYLE, (style & !WS_OVERLAPPEDWINDOW).0 as i32);
            _ = SetWindowPos(
                window,
                Some(HWND_TOP),
                r.left,
                r.top,
                r.right - r.left,
                r.bottom - r.top,
                SWP_NOOWNERZORDER | SWP_FRAMECHANGED,
            );
            *app.hint_until.lock().unwrap() = Some(Instant::now() + HINT_TIME);
            SetTimer(Some(window), CURSOR_TIMER, HINT_TIME.as_millis() as u32, None);
        } else if let Some((placement, style)) = v.before_fullscreen.take() {
            _ = KillTimer(Some(window), CURSOR_TIMER);
            show_cursor(v);
            SetWindowLongW(window, GWL_STYLE, style.0 as i32);
            _ = SetWindowPlacement(window, &placement);
            let same = SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED;
            _ = SetWindowPos(window, None, 0, 0, 0, 0, same);
        }
    }
    app.redraw();
}

fn show_cursor(v: &mut View) {
    if std::mem::take(&mut v.cursor_hidden) {
        unsafe { ShowCursor(true) };
    }
}

fn key(window: HWND, app: &App, code: VIRTUAL_KEY) -> bool {
    let (w, h) = logical(app);
    let (screen, focus, fullscreen, settings, mirroring) = {
        let m = app.model.lock().unwrap();
        (m.screen.clone(), m.focus, m.fullscreen, m.section.is_some(), m.showing_video())
    };
    match code {
        VK_TAB => {
            let back = unsafe { GetKeyState(VK_SHIFT.0 as i32) } < 0;
            app.edit(|m| m.focus = model::next_focus(m, w, h, back));
        }
        VK_RETURN | VK_SPACE => {
            let visible =
                focus.filter(|f| model::buttons(&app.model.lock().unwrap(), w, h).iter().any(|b| b.action == *f));
            let Some(action) = visible else { return false };
            perform(window, app, action);
        }
        VK_ESCAPE if fullscreen => set_fullscreen(window, app, false),
        VK_ESCAPE if matches!(screen, Screen::Ask(_)) => app.answer(false),
        VK_ESCAPE if settings => perform(window, app, Action::CloseSettings),
        VK_ESCAPE => app.edit(|m| m.focus = None),
        VK_F11 if mirroring => set_fullscreen(window, app, !fullscreen),
        VK_F3 if mirroring => toggle(window, app, Switch::Stats),
        _ => return false,
    }
    true
}

unsafe extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let default = || unsafe { DefWindowProcW(window, message, wparam, lparam) };
    let Some(app) = APP.get() else { return default() };
    let handled = LRESULT(0);
    unsafe {
        match message {
            WM_ERASEBKGND => LRESULT(1),
            WM_PAINT => {
                _ = ValidateRect(Some(window), None);
                app.redraw();
                handled
            }
            WM_SIZE => {
                store_size(window, app);
                app.redraw();
                handled
            }
            WM_DPICHANGED => {
                let r = *(lparam.0 as *const RECT);
                _ = SetWindowPos(
                    window,
                    None,
                    r.left,
                    r.top,
                    r.right - r.left,
                    r.bottom - r.top,
                    SWP_NOZORDER | SWP_NOACTIVATE,
                );
                store_size(window, app);
                app.redraw();
                handled
            }
            WM_GETMINMAXINFO => {
                if view(window).is_none_or(|v| v.before_fullscreen.is_none()) {
                    if let Ok((w, h)) = outer_size(model::MIN_SIZE, GetDpiForWindow(window).max(96)) {
                        (*(lparam.0 as *mut MINMAXINFO)).ptMinTrackSize = POINT { x: w, y: h };
                    }
                }
                handled
            }
            WM_SETTINGCHANGE => {
                apply_theme(window, app);
                default()
            }
            WM_MOUSEMOVE => {
                if let Some(v) = view(window) {
                    show_cursor(v);
                    if v.before_fullscreen.is_some() {
                        SetTimer(Some(window), CURSOR_TIMER, HINT_TIME.as_millis() as u32, None);
                    }
                    if !v.tracking_mouse {
                        let mut t = TRACKMOUSEEVENT {
                            cbSize: size_of::<TRACKMOUSEEVENT>() as u32,
                            dwFlags: TME_LEAVE,
                            hwndTrack: window,
                            dwHoverTime: 0,
                        };
                        v.tracking_mouse = TrackMouseEvent(&mut t).is_ok();
                    }
                }
                let over = hit(app, lparam);
                if app.model.lock().unwrap().hover != over {
                    app.edit(|m| m.hover = over);
                }
                handled
            }
            WM_MOUSELEAVE => {
                if let Some(v) = view(window) {
                    v.tracking_mouse = false;
                }
                app.edit(|m| m.hover = None);
                handled
            }
            WM_TIMER if wparam.0 == CURSOR_TIMER => {
                _ = KillTimer(Some(window), CURSOR_TIMER);
                if let Some(v) = view(window).filter(|v| v.before_fullscreen.is_some() && !v.cursor_hidden) {
                    ShowCursor(false);
                    v.cursor_hidden = true;
                }
                app.redraw();
                handled
            }
            WM_LBUTTONDOWN => {
                if let Some(v) = view(window) {
                    v.pressed = hit(app, lparam);
                }
                SetCapture(window);
                handled
            }
            WM_LBUTTONUP => {
                _ = ReleaseCapture();
                let pressed = view(window).and_then(|v| v.pressed.take());
                if let Some(action) = pressed.filter(|p| hit(app, lparam) == Some(*p)) {
                    app.edit(|m| m.focus = None);
                    perform(window, app, action);
                }
                handled
            }
            WM_LBUTTONDBLCLK => handled,
            WM_KEYDOWN if key(window, app, VIRTUAL_KEY(wparam.0 as u16)) => handled,
            WM_SYNC => {
                follow(window, app);
                handled
            }
            shell::WM_TRAY => {
                match lparam.0 as u32 {
                    WM_LBUTTONUP => bring_forward(window),
                    WM_RBUTTONUP => tray_menu(window, app),
                    _ => {}
                }
                handled
            }
            WM_CLOSE => {
                if !app.model.lock().unwrap().settings.tray {
                    return default();
                }
                // Nobody would see the picture, and nobody could answer a question.
                app.answer(false);
                app.command(Command::Disconnect);
                _ = ShowWindow(window, SW_HIDE);
                handled
            }
            WM_QUIT_APP => {
                _ = DestroyWindow(window);
                handled
            }
            // Windows is shutting down, or an installer needs the files.
            WM_ENDSESSION if wparam.0 != 0 => {
                _ = DestroyWindow(window);
                handled
            }
            WM_ATTENTION => {
                if !IsWindowVisible(window).as_bool() {
                    bring_forward(window);
                }
                let info = FLASHWINFO {
                    cbSize: size_of::<FLASHWINFO>() as u32,
                    hwnd: window,
                    dwFlags: FLASHW_ALL | FLASHW_TIMERNOFG,
                    uCount: 3,
                    dwTimeout: 0,
                };
                _ = FlashWindowEx(&info);
                handled
            }
            WM_DESTROY => {
                if let Some(v) = view(window) {
                    save_position(window, app, v);
                }
                shell::hide_icon(window);
                let v = SetWindowLongPtrW(window, GWLP_USERDATA, 0) as *mut View;
                if !v.is_null() {
                    drop(Box::from_raw(v));
                }
                PostQuitMessage(0);
                handled
            }
            m if view(window).is_some_and(|v| v.taskbar_created == m) => {
                if app.model.lock().unwrap().settings.tray {
                    shell::show_icon(window, "Nearglass");
                }
                handled
            }
            _ => default(),
        }
    }
}
