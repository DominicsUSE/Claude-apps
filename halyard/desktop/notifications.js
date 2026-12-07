// Text of the operating system's notifications for status changes.
//
// Windows keeps notifications in the Action Center history (and other
// systems in their notification centres) whatever the "no recents" setting
// says, so they never name a server, city or country, and never repeat the
// service's error text (it can name the chosen location). The app window
// shows the details.

// notificationFor returns { title, body } for the change from prev to s, or
// null when the change is not worth a notification.
function notificationFor(prev, s) {
  if (!prev || prev.state === s.state) {
    if (prev && s.state === "connected" && prev.server && s.server && prev.server.id !== s.server.id)
      return { title: "Server changed", body: "Still protected: connected to another Halyard server." };
    return null;
  }
  if (s.state === "connected") return { title: "Connected", body: "Protected: connected to Halyard." };
  if (s.state === "blocked") return { title: "Kill switch is blocking traffic", body: "The VPN is not connected, so internet traffic is blocked to keep it private. Open Halyard for details." };
  if (s.state === "error") return { title: "Could not connect", body: "The VPN connection failed. Open Halyard for details." };
  if (s.state === "disconnected" && prev.state === "connected")
    return { title: "Disconnected", body: s.protections && s.protections.blocking ? "Traffic stays blocked (kill switch: always)." : "Your traffic is no longer protected by the VPN." };
  return null;
}

module.exports = { notificationFor };
