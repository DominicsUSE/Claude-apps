//! The small subset of RTSP/HTTP that AirPlay control connections use.

const MAX_HEAD: usize = 16 * 1024;
const MAX_BODY: usize = 1024 * 1024;

#[derive(Debug, PartialEq)]
pub struct Request {
    pub method: String,
    pub path: String,
    pub version: String,
    headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Request {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str())
    }

    /// Takes one request off the front of `buf`. `Ok(None)` means more bytes are needed.
    pub fn take(buf: &mut Vec<u8>) -> Result<Option<Self>, &'static str> {
        let Some(head_end) = buf.windows(4).position(|w| w == b"\r\n\r\n") else {
            return if buf.len() > MAX_HEAD { Err("request header too long") } else { Ok(None) };
        };
        let head = std::str::from_utf8(&buf[..head_end]).map_err(|_| "request header is not text")?;
        let mut lines = head.split("\r\n");
        let mut first = lines.next().unwrap_or("").split(' ');
        let (Some(method), Some(path), Some(version), None) = (first.next(), first.next(), first.next(), first.next())
        else {
            return Err("bad request line");
        };
        let headers = lines
            .map(|l| l.split_once(':').map(|(k, v)| (k.trim().to_string(), v.trim().to_string())))
            .collect::<Option<Vec<_>>>()
            .ok_or("bad header line")?;
        let mut request = Self {
            method: method.into(),
            path: path.into(),
            version: version.into(),
            headers,
            body: Vec::new(),
        };
        let length = match request.header("Content-Length") {
            Some(v) => v.parse::<usize>().map_err(|_| "bad content length")?,
            None => 0,
        };
        if length > MAX_BODY {
            return Err("request body too long");
        }
        let start = head_end + 4;
        if buf.len() < start + length {
            return Ok(None);
        }
        request.body = buf[start..start + length].to_vec();
        buf.drain(..start + length);
        Ok(Some(request))
    }
}

pub struct Response {
    pub status: u16,
    pub content_type: Option<&'static str>,
    pub body: Vec<u8>,
    pub extra: Vec<(&'static str, String)>,
}

impl Response {
    pub fn status(status: u16) -> Self {
        Self { status, content_type: None, body: Vec::new(), extra: Vec::new() }
    }

    pub fn body(content_type: &'static str, body: Vec<u8>) -> Self {
        Self { content_type: Some(content_type), body, ..Self::status(200) }
    }

    pub fn encode(&self, request: &Request) -> Vec<u8> {
        let reason = match self.status {
            200 => "OK",
            400 => "Bad Request",
            403 => "Forbidden",
            404 => "Not Found",
            453 => "Not Enough Bandwidth",
            470 => "Connection Authorization Required",
            501 => "Not Implemented",
            _ => "Error",
        };
        let mut head = format!("{} {} {reason}\r\nServer: AirTunes/366.0\r\n", request.version, self.status);
        if let Some(seq) = request.header("CSeq") {
            head += &format!("CSeq: {seq}\r\n");
        }
        if let Some(kind) = self.content_type {
            head += &format!("Content-Type: {kind}\r\n");
        }
        for (k, v) in &self.extra {
            head += &format!("{k}: {v}\r\n");
        }
        head += &format!("Content-Length: {}\r\n\r\n", self.body.len());
        let mut out = head.into_bytes();
        out.extend_from_slice(&self.body);
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requests_arrive_in_pieces_and_back_to_back() {
        let wire = b"POST /a RTSP/1.0\r\nCSeq: 3\r\ncontent-length: 2\r\n\r\nhiGET /b RTSP/1.0\r\n\r\n";
        for cut in 0..wire.len() {
            let mut buf = Vec::new();
            let mut seen = Vec::new();
            for part in [&wire[..cut], &wire[cut..]] {
                buf.extend_from_slice(part);
                while let Some(r) = Request::take(&mut buf).unwrap() {
                    seen.push((r.path.clone(), r.body.clone()));
                }
            }
            assert_eq!(seen, [("/a".into(), b"hi".to_vec()), ("/b".into(), vec![])]);
        }
    }

    #[test]
    fn hostile_input_is_an_error() {
        let long = vec![b'a'; MAX_HEAD + 1];
        for wire in [
            &b"GET\r\n\r\n"[..],
            b"GET / RTSP/1.0\r\nnocolon\r\n\r\n",
            b"GET / RTSP/1.0\r\nContent-Length: -1\r\n\r\n",
            b"GET / RTSP/1.0\r\nContent-Length: 99999999999\r\n\r\n",
            b"\xff\xfe / RTSP/1.0\r\n\r\n",
            &long,
        ] {
            assert!(Request::take(&mut wire.to_vec()).is_err());
        }
    }
}
