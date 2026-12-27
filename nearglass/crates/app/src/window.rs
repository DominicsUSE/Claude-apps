//! The window: input, full screen, theme and startup. Drawing happens on another thread.

use crate::app::{self, App, Command};
use crate::model::{self, Action, Screen};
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
}

pub fn run() {
    if let Err(e) = start() {
        let text = HSTRING::from(format!("Nearglass could not start.\n\n{}", e.message()));
        unsafe { MessageBoxW(None, &text, w!("Nearglass"), MB_ICONERROR) };
    }
}

fn start() -> Result<()> {
    unsafe {
        // Kept for the life of the process: a second copy would compete for the same port.
        let _only = CreateMutexW(None, false, w!("Local\\NearglassRunning"))?;
        if GetLastError() == ERROR_ALREADY_EXISTS {
            if let Ok(other) = FindWindowW(CLASS, None) {
                if IsIconic(other).as_bool() {
                    _ = ShowWindow(other, SW_RESTORE);
                }
                _ = SetForegroundWindow(other);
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
        let (app, queue) = App::new(computer_name(), Box::new(attention), Box::new(sync));
        let view = Box::new(View {
            before_fullscreen: None,
            pressed: None,
            tracking_mouse: false,
            cursor_hidden: false,
            title: String::new(),
        });
        SetWindowLongPtrW(window, GWLP_USERDATA, Box::into_raw(view) as isize);
        _ = APP.set(app.clone());
        store_size(window, &app);
        apply_theme(window, &app);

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
        app.command(Command::Start(0));
        app.redraw();
        _ = ShowWindow(window, SW_SHOWDEFAULT);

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
        let dark = BOOL::from(light == 0);
        app.dark.store(light == 0, Relaxed);
        _ = DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, (&raw const dark).cast(), 4);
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
        Action::Profile(i) => {
            app.edit(|m| m.note = None);
            app.command(Command::Start(i));
        }
        Action::Allow => app.answer(true),
        Action::Decline => app.answer(false),
        Action::Disconnect => app.command(Command::Disconnect),
        Action::ToggleStats => app.edit(|m| m.stats = !m.stats),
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
    let (screen, focus, fullscreen) = {
        let m = app.model.lock().unwrap();
        (m.screen.clone(), m.focus, m.fullscreen)
    };
    let mirroring = matches!(screen, Screen::Mirroring(_));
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
        VK_ESCAPE => app.edit(|m| m.focus = None),
        VK_F11 if mirroring => set_fullscreen(window, app, !fullscreen),
        VK_F3 if mirroring => perform(window, app, Action::ToggleStats),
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
                let (title, mirroring) = {
                    let m = app.model.lock().unwrap();
                    (paint::title(&m), matches!(m.screen, Screen::Mirroring(_)))
                };
                if !mirroring {
                    set_fullscreen(window, app, false);
                }
                if let Some(v) = view(window).filter(|v| v.title != title) {
                    _ = SetWindowTextW(window, &HSTRING::from(&title));
                    v.title = title;
                }
                handled
            }
            WM_ATTENTION => {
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
                let v = SetWindowLongPtrW(window, GWLP_USERDATA, 0) as *mut View;
                if !v.is_null() {
                    drop(Box::from_raw(v));
                }
                PostQuitMessage(0);
                handled
            }
            _ => default(),
        }
    }
}
