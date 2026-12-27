//! Looks for the usual reasons why iPhones cannot find this computer. Only reads settings.

use crate::app::App;
use crate::model::Obstacle;
use std::sync::atomic::Ordering::Relaxed;
use std::sync::Arc;
use std::time::Duration;
use windows::core::{Result, BSTR};
use windows::Win32::NetworkManagement::WindowsFirewall::*;
use windows::Win32::Networking::NetworkListManager::*;
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_ALL, COINIT_MULTITHREADED};
use windows::Win32::System::Variant::VARIANT;

const CHECK_EVERY: Duration = Duration::from_secs(5);
const MDNS_PORT: u16 = 5353;
/// Checked while nothing is running. The firewall rule is for the program, not for a port.
const ANY_PORT: u16 = 7000;

#[derive(Debug, Clone, PartialEq)]
struct State {
    /// Windows Firewall lets iPhones find this app, and connect to it.
    find: bool,
    connect: bool,
    private: usize,
    public: usize,
}

impl State {
    fn read(port: u16) -> Result<Self> {
        let path = std::env::current_exe().unwrap_or_default();
        let app = BSTR::from(path.to_string_lossy().as_ref());
        let (mut private, mut public) = (0, 0);
        unsafe {
            let firewall: INetFwMgr = CoCreateInstance(&NetFwMgr, None, CLSCTX_ALL)?;
            let allowed = |port: u16, protocol| -> Result<bool> {
                let (mut allowed, mut restricted) = (VARIANT::default(), VARIANT::default());
                firewall.IsPortAllowed(
                    &app,
                    NET_FW_IP_VERSION_ANY,
                    port.into(),
                    &BSTR::new(),
                    protocol,
                    &mut allowed,
                    &mut restricted,
                )?;
                bool::try_from(&allowed)
            };
            let find = allowed(MDNS_PORT, NET_FW_IP_PROTOCOL_UDP)?;
            let connect = allowed(port, NET_FW_IP_PROTOCOL_TCP)?;
            let list: INetworkListManager = CoCreateInstance(&NetworkListManager, None, CLSCTX_ALL)?;
            let networks = list.GetNetworks(NLM_ENUM_NETWORK_CONNECTED)?;
            loop {
                let mut next = [None];
                if networks.Next(&mut next, None).is_err() {
                    break;
                }
                let [Some(network)] = next else { break };
                match network.GetCategory()? {
                    NLM_NETWORK_CATEGORY_PUBLIC => public += 1,
                    _ => private += 1,
                }
            }
            Ok(Self { find, connect, private, public })
        }
    }

    fn obstacle(&self) -> Option<Obstacle> {
        if self.private + self.public == 0 {
            Some(Obstacle::NoNetwork)
        } else if self.find && self.connect {
            None
        } else if self.private == 0 {
            Some(Obstacle::PublicNetwork)
        } else {
            Some(Obstacle::Firewall)
        }
    }
}

/// Runs until the app ends.
pub fn watch(app: Arc<App>) {
    unsafe { _ = CoInitializeEx(None, COINIT_MULTITHREADED) };
    let mut last = None;
    loop {
        let port = app.port.load(Relaxed);
        let now = State::read(if port == 0 { ANY_PORT } else { port }).map_err(|e| e.to_string());
        if last.as_ref() != Some(&now) {
            match &now {
                Ok(s) => app.log(&format!(
                    "firewall lets iPhones find: {}, connect: {}; networks: {} private, {} public",
                    s.find, s.connect, s.private, s.public
                )),
                Err(e) => app.log(&format!("firewall and network settings unreadable: {e}")),
            }
            let network = now.as_ref().ok().map(|s| s.obstacle().map_or(Ok(()), Err));
            app.edit(|m| m.network = network);
            last = Some(now);
        }
        std::thread::sleep(CHECK_EVERY);
    }
}
