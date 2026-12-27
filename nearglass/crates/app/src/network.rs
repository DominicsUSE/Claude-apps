//! Looks for the usual reasons why iPhones cannot find this computer. Only reads settings.

use crate::app::App;
use crate::model::Obstacle;
use std::sync::atomic::Ordering::Relaxed;
use std::sync::Arc;
use std::time::{Duration, Instant};
use windows::core::{Result, BSTR, GUID};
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
    public: Vec<Public>,
}

#[derive(Debug, Clone, PartialEq)]
struct Public {
    name: String,
    id: GUID,
    /// Networks made by virtual machines are usually public too, and lead nowhere.
    internet: bool,
}

fn connected(list: &INetworkListManager) -> Result<Vec<INetwork>> {
    let networks = unsafe { list.GetNetworks(NLM_ENUM_NETWORK_CONNECTED)? };
    let mut all = Vec::new();
    loop {
        let mut next = [None];
        if unsafe { networks.Next(&mut next, None) }.is_err() {
            return Ok(all);
        }
        let [Some(network)] = next else { return Ok(all) };
        all.push(network);
    }
}

/// Tells Windows that the network with this id is the person's own. Needs an administrator.
pub fn make_private(id: &str) -> Result<()> {
    let id = GUID::try_from(id)?;
    unsafe {
        _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let list: INetworkListManager = CoCreateInstance(&NetworkListManager, None, CLSCTX_ALL)?;
        list.GetNetwork(id)?.SetCategory(NLM_NETWORK_CATEGORY_PRIVATE)
    }
}

impl State {
    fn read(port: u16) -> Result<Self> {
        let path = std::env::current_exe().unwrap_or_default();
        let app = BSTR::from(path.to_string_lossy().as_ref());
        let (mut private, mut public) = (0, Vec::new());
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
            for network in connected(&list)? {
                if network.GetCategory()? != NLM_NETWORK_CATEGORY_PUBLIC {
                    private += 1;
                    continue;
                }
                let internet = NLM_CONNECTIVITY_IPV4_INTERNET.0 | NLM_CONNECTIVITY_IPV6_INTERNET.0;
                public.push(Public {
                    name: network.GetName()?.to_string().chars().filter(|c| !c.is_control()).take(24).collect(),
                    id: network.GetNetworkId()?,
                    internet: network.GetConnectivity()?.0 & internet != 0,
                });
            }
            Ok(Self { find, connect, private, public })
        }
    }

    /// A public network that probably keeps the iPhone out. Windows may say that the firewall is
    /// open there although nothing gets through, so only contact with a phone clears this.
    fn blocked(&self, contact: bool) -> Option<&Public> {
        if contact {
            return None;
        }
        let real = self.public.iter().find(|p| p.internet);
        real.or(self.public.first().filter(|_| self.private == 0))
    }

    fn obstacle(&self, contact: bool) -> Option<Obstacle> {
        if self.private == 0 && self.public.is_empty() {
            Some(Obstacle::NoNetwork)
        } else if self.blocked(contact).is_some() {
            Some(Obstacle::PublicNetwork)
        } else if self.find && self.connect {
            None
        } else {
            Some(Obstacle::Firewall)
        }
    }
}

/// Runs until the app ends.
pub fn watch(app: Arc<App>) {
    unsafe { _ = CoInitializeEx(None, COINIT_MULTITHREADED) };
    let mut last = None;
    let mut since = Instant::now();
    let mut contact = false;
    loop {
        let port = app.port.load(Relaxed);
        let now = State::read(if port == 0 { ANY_PORT } else { port }).map_err(|e| e.to_string());
        let changed = last.as_ref() != Some(&now);
        if changed {
            since = Instant::now();
            match &now {
                Ok(s) => app.log(&format!(
                    "firewall lets iPhones find: {}, connect: {}; networks: {} private, {} public ({} with internet)",
                    s.find,
                    s.connect,
                    s.private,
                    s.public.len(),
                    s.public.iter().filter(|p| p.internet).count()
                )),
                Err(e) => app.log(&format!("firewall and network settings unreadable: {e}")),
            }
        }
        let heard = app.last_contact().is_some_and(|t| t > since);
        if changed || heard != contact {
            contact = heard;
            let state = now.as_ref().ok();
            let network = state.map(|s| s.obstacle(contact).map_or(Ok(()), Err));
            let blocked = state.and_then(|s| s.blocked(contact)).map(|p| (p.name.clone(), format!("{:?}", p.id)));
            app.edit(|m| {
                m.network = network;
                m.public_network = blocked;
            });
            last = Some(now);
        }
        std::thread::sleep(CHECK_EVERY);
    }
}
