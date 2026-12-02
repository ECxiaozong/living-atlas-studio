use atlas_core::{json::Json, qr::QrCode};
use std::{
    io,
    net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, UdpSocket},
};

#[derive(Clone)]
pub struct LanShare {
    listen: SocketAddr,
    target: Option<(String, QrCode)>,
}

impl LanShare {
    pub(crate) fn new(listen: SocketAddr) -> Self {
        let ip = if !listen.ip().is_unspecified() {
            Some(listen.ip())
        } else {
            route_ip(listen.ip()).ok()
        };
        let target = ip.filter(|&ip| shareable(ip)).map(|ip| {
            let address = SocketAddr::new(ip, listen.port());
            let url = format!("http://{address}/");
            let qr = QrCode::encode(url.as_bytes()).expect("numeric IP URL fits in QR Code");
            (url, qr)
        });
        Self { listen, target }
    }

    pub fn listen_addr(&self) -> SocketAddr {
        self.listen
    }

    pub fn target(&self) -> Option<(&str, &QrCode)> {
        self.target.as_ref().map(|(url, qr)| (url.as_str(), qr))
    }

    pub fn information(&self) -> Json {
        Json::object([
            ("listen_address", self.listen.to_string().into()),
            ("url", self.target().map(|(url, _)| url).into()),
            ("svg", self.target().map(|(_, qr)| qr.to_svg()).into()),
        ])
    }
}

// Asking the OS to select a UDP source address needs no DNS, connection
// handshake, or packet transmission. Use documentation-only destinations.
fn route_ip(unspecified: IpAddr) -> io::Result<IpAddr> {
    let destination = match unspecified {
        IpAddr::V4(_) => IpAddr::V4(Ipv4Addr::new(192, 0, 2, 1)),
        IpAddr::V6(_) => IpAddr::V6(
            "2001:db8::1"
                .parse::<Ipv6Addr>()
                .expect("valid IPv6 address"),
        ),
    };
    let socket = UdpSocket::bind((unspecified, 0))?;
    socket.connect((destination, 9))?;
    Ok(socket.local_addr()?.ip())
}

pub fn desktop_lan_ip() -> io::Result<IpAddr> {
    route_ip(Ipv4Addr::UNSPECIFIED.into()).and_then(|ip| {
        if shareable(ip) {
            Ok(ip)
        } else {
            Err(io::Error::new(
                io::ErrorKind::AddrNotAvailable,
                "No LAN address found",
            ))
        }
    })
}

fn shareable(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => {
            !ip.is_loopback() && !ip.is_unspecified() && !ip.is_multicast() && !ip.is_broadcast()
        }
        IpAddr::V6(ip) => {
            // A link-local IPv6 address requires an interface scope specific to
            // the phone. Only advertise addresses usable with an unscoped URL.
            !ip.is_loopback()
                && !ip.is_unspecified()
                && !ip.is_multicast()
                && !ip.is_unicast_link_local()
                && ip.to_ipv4_mapped().is_none_or(|ip| shareable(ip.into()))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_ip_is_advertised_without_naming_the_host() {
        for (address, url) in [
            ("192.168.1.42:7788", "http://192.168.1.42:7788/"),
            ("[fd00::42]:65432", "http://[fd00::42]:65432/"),
        ] {
            let share = LanShare::new(address.parse().unwrap());
            let info = share.information();
            assert_eq!(info.fields().unwrap().len(), 3);
            assert_eq!(info["listen_address"].text(), address);
            assert_eq!(info["url"].text(), url);
            assert!(info["svg"].text().starts_with("<svg "));
        }
    }

    #[test]
    fn loopback_and_unusable_ipv6_addresses_are_not_advertised() {
        for address in [
            "127.0.0.1:7788",
            "[::1]:7788",
            "[::ffff:127.0.0.1]:7788",
            "[fe80::1%4]:7788",
        ] {
            let share = LanShare::new(address.parse().unwrap());
            assert_eq!(share.information()["listen_address"].text(), address);
            assert_eq!(share.information()["url"], Json::Null);
            assert_eq!(share.information()["svg"], Json::Null);
        }
    }
}
