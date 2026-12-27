//! Everything around the window: notification area, start with Windows, and the firewall rule.

use crate::model::Obstacle;
use windows::core::{w, Interface, Result, BSTR, HSTRING, PCWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::NetworkManagement::WindowsFirewall::*;
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, IDispatch, CLSCTX_ALL, COINIT_MULTITHREADED};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Ole::IEnumVARIANT;
use windows::Win32::System::Registry::*;
use windows::Win32::System::Threading::{GetExitCodeProcess, WaitForSingleObject};
use windows::Win32::System::Variant::VARIANT;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

/// Sent to the window for mouse and keyboard use of the notification icon.
pub const WM_TRAY: u32 = WM_APP + 3;
const RUN: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const NAME: PCWSTR = w!("Nearglass");

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Choice {
    Open,
    Receiving,
    Disconnect,
    Quit,
}

fn icon_data(window: HWND) -> NOTIFYICONDATAW {
    NOTIFYICONDATAW { cbSize: size_of::<NOTIFYICONDATAW>() as u32, hWnd: window, uID: 1, ..Default::default() }
}

/// Adds the notification icon, or updates its text.
pub fn show_icon(window: HWND, text: &str) {
    let mut d = icon_data(window);
    d.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    d.uCallbackMessage = WM_TRAY;
    // The last place stays zero and ends the text.
    for (to, c) in d.szTip[..127].iter_mut().zip(text.encode_utf16()) {
        *to = c;
    }
    unsafe {
        let size = (GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON));
        let instance: Option<HINSTANCE> = GetModuleHandleW(None).ok().map(Into::into);
        let name = PCWSTR(std::ptr::without_provenance(1));
        d.hIcon =
            LoadImageW(instance, name, IMAGE_ICON, size.0, size.1, LR_SHARED).map(|h| HICON(h.0)).unwrap_or_default();
        if !Shell_NotifyIconW(NIM_MODIFY, &d).as_bool() {
            _ = Shell_NotifyIconW(NIM_ADD, &d);
        }
    }
}

pub fn hide_icon(window: HWND) {
    unsafe { _ = Shell_NotifyIconW(NIM_DELETE, &icon_data(window)) };
}

/// Shows the icon's menu at the pointer and waits for a choice.
pub fn menu(window: HWND, receiving: bool, mirroring: bool) -> Option<Choice> {
    let mut entries = vec![(Choice::Open, w!("Open Nearglass")), (Choice::Receiving, w!("Receive from iPhones"))];
    if mirroring {
        entries.push((Choice::Disconnect, w!("Disconnect")));
    }
    entries.push((Choice::Quit, w!("Quit")));
    unsafe {
        let menu = CreatePopupMenu().ok()?;
        for (i, (choice, text)) in entries.iter().enumerate() {
            let checked = *choice == Choice::Receiving && receiving;
            _ = AppendMenuW(menu, if checked { MF_CHECKED } else { MF_STRING }, i + 1, *text);
        }
        let mut at = POINT::default();
        _ = GetCursorPos(&mut at);
        // Without this the menu stays open when the person clicks elsewhere.
        _ = SetForegroundWindow(window);
        let picked = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY, at.x, at.y, None, window, None);
        _ = DestroyMenu(menu);
        entries.get((picked.0 as usize).wrapping_sub(1)).map(|e| e.0)
    }
}

pub fn opens_with_windows() -> bool {
    unsafe { RegGetValueW(HKEY_CURRENT_USER, RUN, NAME, RRF_RT_REG_SZ, None, None, None).is_ok() }
}

pub fn set_open_with_windows(on: bool) -> Result<()> {
    unsafe {
        if !on {
            return RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN, NAME).ok();
        }
        let exe = std::env::current_exe().unwrap_or_default();
        let command = HSTRING::from(format!("\"{}\" --background", exe.display()));
        let bytes = (command.len() + 1) * 2;
        RegSetKeyValueW(HKEY_CURRENT_USER, RUN, NAME, REG_SZ.0, Some(command.as_ptr().cast()), bytes as u32).ok()
    }
}

/// Opens a file or a page of Windows Settings.
pub fn open(target: &str) -> bool {
    let started = unsafe { ShellExecuteW(None, w!("open"), &HSTRING::from(target), None, None, SW_SHOWNORMAL) };
    // Values up to 32 are errors, for historical reasons.
    started.0 as usize > 32
}

/// Starts whatever removes the obstacle. Changing the firewall or the kind of a network needs an
/// administrator, so only that one step runs with more rights, in a short-lived second copy of
/// this program. `network` is the id of the public network in the way.
/// False when Windows or the person did not let it happen.
pub fn fix(obstacle: Obstacle, network: Option<String>) -> bool {
    let task = match (obstacle, network) {
        (Obstacle::Firewall, _) => "--allow-firewall".to_string(),
        (Obstacle::PublicNetwork, Some(id)) => format!("--make-private {id}"),
        _ => return open("ms-settings:network-status"),
    };
    let exe = HSTRING::from(std::env::current_exe().unwrap_or_default().as_os_str());
    let task = HSTRING::from(task);
    let mut run = SHELLEXECUTEINFOW {
        cbSize: size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_NOCLOSEPROCESS,
        lpVerb: w!("runas"),
        lpFile: PCWSTR(exe.as_ptr()),
        lpParameters: PCWSTR(task.as_ptr()),
        nShow: SW_HIDE.0,
        ..Default::default()
    };
    let mut code = 1;
    unsafe {
        if ShellExecuteExW(&mut run).is_err() {
            return false;
        }
        WaitForSingleObject(run.hProcess, 30_000);
        _ = GetExitCodeProcess(run.hProcess, &mut code);
        _ = CloseHandle(run.hProcess);
    }
    code == 0
}

/// Every incoming rule for this program.
unsafe fn own_rules(rules: &INetFwRules, exe: &str) -> Result<Vec<INetFwRule>> {
    let all: IEnumVARIANT = rules._NewEnum()?.cast()?;
    let mut ours = Vec::new();
    loop {
        let (mut next, mut got) = ([VARIANT::default()], 0);
        if all.Next(&mut next, &mut got).is_err() || got == 0 {
            return Ok(ours);
        }
        let Ok(rule) = IDispatch::try_from(&next[0]).and_then(|d| d.cast::<INetFwRule>()) else { continue };
        let program = rule.ApplicationName().unwrap_or_default().to_string();
        if program.to_lowercase() == exe.to_lowercase() && rule.Direction()? == NET_FW_RULE_DIR_IN {
            ours.push(rule);
        }
    }
}

/// Replaces every incoming rule for this program. With `allow`, one new rule lets devices of the
/// same private network in, and nobody else. Windows may have stored a blocking rule earlier,
/// which would win over an allowing one, so old rules have to go first.
pub fn set_firewall_rule(allow: bool) -> Result<()> {
    let exe = std::env::current_exe().unwrap_or_default().to_string_lossy().into_owned();
    unsafe {
        _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let policy: INetFwPolicy2 = CoCreateInstance(&NetFwPolicy2, None, CLSCTX_ALL)?;
        let rules = policy.Rules()?;
        for (i, rule) in own_rules(&rules, &exe)?.iter().enumerate() {
            // Rules are removed by name, and another program's rule could have the same one.
            let name = BSTR::from(format!("Nearglass, replaced {} {i}", std::process::id()));
            rule.SetName(&name)?;
            rules.Remove(&name)?;
        }
        if allow {
            let rule: INetFwRule = CoCreateInstance(&NetFwRule, None, CLSCTX_ALL)?;
            rule.SetName(&BSTR::from("Nearglass"))?;
            rule.SetDescription(&BSTR::from("Lets iPhones on the same private network show their screen."))?;
            rule.SetApplicationName(&BSTR::from(exe.as_str()))?;
            rule.SetProtocol(NET_FW_IP_PROTOCOL_ANY.0)?;
            rule.SetDirection(NET_FW_RULE_DIR_IN)?;
            rule.SetProfiles(NET_FW_PROFILE2_PRIVATE.0)?;
            rule.SetRemoteAddresses(&BSTR::from("LocalSubnet"))?;
            rule.SetAction(NET_FW_ACTION_ALLOW)?;
            rule.SetEnabled(VARIANT_TRUE)?;
            rules.Add(&rule)?;
        }
    }
    Ok(())
}
