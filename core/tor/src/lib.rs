use arti_client::config::TorClientConfigBuilder;
use arti_client::{CountryCode, StreamPrefs, TorClient};
use std::ffi::{CStr, c_char};
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr};
use std::path::Path;
use std::str::FromStr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::oneshot;

const VERSION_CSTR: &[u8] = b"onevpn-tor/0.1.0 (arti-client 0.49.0)\0";

/// Parses an optional ISO 3166-1 alpha-2 country code.
/// Empty or whitespace-only input returns `Ok(None)` (any exit country).
pub fn parse_exit_country(raw: &str) -> Result<Option<CountryCode>, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }
    if trimmed.len() != 2 || !trimmed.bytes().all(|b| b.is_ascii_alphabetic()) {
        return Err(format!(
            "Invalid exit country code {trimmed:?}; expected 2-letter ISO code"
        ));
    }
    let upper = trimmed.to_ascii_uppercase();
    CountryCode::from_str(&upper)
        .map(Some)
        .map_err(|e| format!("Invalid exit country code {upper:?}: {e}"))
}

/// Parsed RFC 1928 SOCKS5 CONNECT target.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SocksTarget {
    pub host: String,
    pub port: u16,
}

/// Reads and parses a SOCKS5 client request (after the greeting handshake).
/// Supports only CMD=CONNECT (0x01) with IPv4 (0x01), Domain (0x03), or IPv6 (0x04).
pub async fn read_socks5_connect_request<R: AsyncRead + Unpin>(
    reader: &mut R,
) -> Result<SocksTarget, (u8, String)> {
    let mut header = [0u8; 4];
    reader
        .read_exact(&mut header)
        .await
        .map_err(|e| (0x01u8, format!("read request header: {e}")))?;

    if header[0] != 0x05 {
        return Err((0x01, format!("unsupported SOCKS version {}", header[0])));
    }
    if header[1] != 0x01 {
        return Err((0x07, format!("unsupported SOCKS command {}", header[1])));
    }

    let host = match header[3] {
        0x01 => {
            let mut addr = [0u8; 4];
            reader
                .read_exact(&mut addr)
                .await
                .map_err(|e| (0x01, format!("read IPv4 address: {e}")))?;
            Ipv4Addr::from(addr).to_string()
        }
        0x03 => {
            let mut len_buf = [0u8; 1];
            reader
                .read_exact(&mut len_buf)
                .await
                .map_err(|e| (0x01, format!("read domain length: {e}")))?;
            let len = len_buf[0] as usize;
            if len == 0 {
                return Err((0x01, "empty domain name".to_string()));
            }
            let mut domain = vec![0u8; len];
            reader
                .read_exact(&mut domain)
                .await
                .map_err(|e| (0x01, format!("read domain bytes: {e}")))?;
            String::from_utf8(domain)
                .map_err(|e| (0x01, format!("invalid UTF-8 domain: {e}")))?
        }
        0x04 => {
            let mut addr = [0u8; 16];
            reader
                .read_exact(&mut addr)
                .await
                .map_err(|e| (0x01, format!("read IPv6 address: {e}")))?;
            Ipv6Addr::from(addr).to_string()
        }
        atyp => return Err((0x08, format!("unsupported address type {atyp}"))),
    };

    let mut port_buf = [0u8; 2];
    reader
        .read_exact(&mut port_buf)
        .await
        .map_err(|e| (0x01, format!("read port: {e}")))?;
    let port = u16::from_be_bytes(port_buf);
    if port == 0 {
        return Err((0x01, "target port cannot be 0".to_string()));
    }

    Ok(SocksTarget { host, port })
}

async fn write_socks5_reply(stream: &mut TcpStream, reply: u8) {
    let resp = [0x05u8, reply, 0x00, 0x01, 0, 0, 0, 0, 0, 0];
    let _ = stream.write_all(&resp).await;
}

/// Manages an embedded Arti Tor client and loopback SOCKS5 listener.
pub struct TorSocksServer {
    port: u16,
    running: Arc<AtomicBool>,
    shutdown_tx: Option<oneshot::Sender<()>>,
    worker: Option<JoinHandle<()>>,
}

impl TorSocksServer {
    pub fn start(
        state_dir: &Path,
        cache_dir: &Path,
        exit_country: Option<CountryCode>,
        requested_port: u16,
    ) -> Result<Self, String> {
        // rustls 0.23 requires an explicit process-level CryptoProvider when
        // neither aws-lc-rs nor ring is auto-selected by tor-rtcompat.
        let _ = rustls::crypto::ring::default_provider().install_default();

        std::fs::create_dir_all(state_dir)
            .map_err(|e| format!("create Tor state_dir: {e}"))?;
        std::fs::create_dir_all(cache_dir)
            .map_err(|e| format!("create Tor cache_dir: {e}"))?;

        let worker_threads = if cfg!(any(target_os = "ios", target_os = "android")) {
            2
        } else {
            4
        };
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(worker_threads)
            .enable_all()
            .thread_name("onevpn-tor")
            .build()
            .map_err(|e| format!("create tokio runtime: {e}"))?;

        let state_buf = state_dir.to_path_buf();
        let cache_buf = cache_dir.to_path_buf();
        let bind_addr = SocketAddr::from((Ipv4Addr::LOCALHOST, requested_port));

        let (listener, port, tor_client) = rt.block_on(async move {
            let listener = TcpListener::bind(bind_addr)
                .await
                .map_err(|e| format!("bind loopback SOCKS5 {bind_addr}: {e}"))?;
            let port = listener
                .local_addr()
                .map_err(|e| format!("read SOCKS5 local_addr: {e}"))?
                .port();

            let mut cfg_builder = TorClientConfigBuilder::from_directories(state_buf, cache_buf);
            cfg_builder.storage().permissions().dangerously_trust_everyone();
            let cfg = cfg_builder
                .build()
                .map_err(|e| format!("build TorClientConfig: {e}"))?;

            let tor_client = tokio::time::timeout(
                Duration::from_secs(45),
                TorClient::create_bootstrapped(cfg),
            )
            .await
            .map_err(|_| "Tor bootstrap timed out after 45s".to_string())?
            .map_err(|e| format!("bootstrap Arti Tor client: {e}"))?;

            Ok::<_, String>((listener, port, tor_client))
        })?;

        let running = Arc::new(AtomicBool::new(true));
        let running_loop = Arc::clone(&running);
        let (shutdown_tx, mut shutdown_rx) = oneshot::channel::<()>();

        let worker = std::thread::Builder::new()
            .name("onevpn-tor-loop".to_string())
            .spawn(move || {
                rt.block_on(async move {
                    let mut prefs = StreamPrefs::new();
                    if let Some(cc) = exit_country {
                        prefs.exit_country(cc);
                    } else {
                        prefs.any_exit_country();
                    }
                    let prefs = Arc::new(prefs);

                    // Best-effort: build an exit circuit before the first user connection.
                    let warm_client = Arc::clone(&tor_client);
                    let warm_prefs = Arc::clone(&prefs);
                    tokio::spawn(async move {
                        if let Ok(Ok(stream)) = tokio::time::timeout(
                            Duration::from_secs(30),
                            warm_client.connect_with_prefs(("1.1.1.1", 443), &warm_prefs),
                        )
                        .await
                        {
                            drop(stream);
                        }
                    });

                    loop {
                        tokio::select! {
                            _ = &mut shutdown_rx => {
                                break;
                            }
                            accepted = listener.accept() => {
                                match accepted {
                                    Ok((stream, _)) => {
                                        let client = Arc::clone(&tor_client);
                                        let p = Arc::clone(&prefs);
                                        tokio::spawn(async move {
                                            let _ = handle_socks5_conn(stream, client, p).await;
                                        });
                                    }
                                    Err(_) => {
                                        tokio::time::sleep(Duration::from_millis(25)).await;
                                    }
                                }
                            }
                        }
                    }
                    running_loop.store(false, Ordering::SeqCst);
                });
                rt.shutdown_timeout(Duration::from_secs(2));
            })
            .map_err(|e| format!("spawn Tor loop thread: {e}"))?;

        Ok(Self {
            port,
            running,
            shutdown_tx: Some(shutdown_tx),
            worker: Some(worker),
        })
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    pub fn is_running(&self) -> bool {
        self.running.load(Ordering::SeqCst)
    }

    pub fn stop(&mut self) {
        self.running.store(false, Ordering::SeqCst);
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

impl Drop for TorSocksServer {
    fn drop(&mut self) {
        self.stop();
    }
}

async fn handle_socks5_conn(
    mut stream: TcpStream,
    tor_client: Arc<TorClient<tor_rtcompat::PreferredRuntime>>,
    prefs: Arc<StreamPrefs>,
) -> Result<(), String> {
    let mut greet = [0u8; 2];
    stream
        .read_exact(&mut greet)
        .await
        .map_err(|e| format!("read greeting: {e}"))?;
    if greet[0] != 0x05 {
        return Err("invalid SOCKS5 greeting version".to_string());
    }
    let nmethods = greet[1] as usize;
    let mut methods = vec![0u8; nmethods];
    stream
        .read_exact(&mut methods)
        .await
        .map_err(|e| format!("read auth methods: {e}"))?;
    if !methods.contains(&0x00) {
        let _ = stream.write_all(&[0x05, 0xFF]).await;
        return Err("client does not support no-auth".to_string());
    }
    stream
        .write_all(&[0x05, 0x00])
        .await
        .map_err(|e| format!("write greeting reply: {e}"))?;

    let target = match read_socks5_connect_request(&mut stream).await {
        Ok(t) => t,
        Err((code, msg)) => {
            write_socks5_reply(&mut stream, code).await;
            return Err(msg);
        }
    };

    let mut stream_prefs = (*prefs).clone();
    if target.host.parse::<Ipv6Addr>().is_ok() {
        stream_prefs.ipv6_only();
    }

    let tor_stream = match tor_client
        .connect_with_prefs((target.host.as_str(), target.port), &stream_prefs)
        .await
    {
        Ok(s) => s,
        Err(e) => {
            write_socks5_reply(&mut stream, 0x05).await;
            return Err(format!("Tor connect failed: {e}"));
        }
    };

    write_socks5_reply(&mut stream, 0x00).await;
    let mut tor_stream = tor_stream;
    let _ = tokio::io::copy_bidirectional(&mut stream, &mut tor_stream).await;
    Ok(())
}

unsafe fn write_err(err_buf: *mut c_char, err_len: usize, msg: &str) {
    if err_buf.is_null() || err_len == 0 {
        return;
    }
    let bytes = msg.as_bytes();
    let count = bytes.len().min(err_len - 1);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), err_buf.cast::<u8>(), count);
    *err_buf.add(count) = 0;
}

unsafe fn cstr_to_str<'a>(ptr: *const c_char) -> Result<&'a str, String> {
    if ptr.is_null() {
        return Err("null string pointer".to_string());
    }
    CStr::from_ptr(ptr)
        .to_str()
        .map_err(|e| format!("invalid UTF-8 string: {e}"))
}

#[no_mangle]
pub extern "C" fn onevpn_tor_start(
    state_dir: *const c_char,
    cache_dir: *const c_char,
    exit_country: *const c_char,
    out_port: *mut u16,
    err_buf: *mut c_char,
    err_len: usize,
) -> *mut TorSocksServer {
    let result = (|| -> Result<TorSocksServer, String> {
        let state = unsafe { cstr_to_str(state_dir)? };
        let cache = unsafe { cstr_to_str(cache_dir)? };
        let country_raw = if exit_country.is_null() {
            ""
        } else {
            unsafe { cstr_to_str(exit_country)? }
        };
        let country = parse_exit_country(country_raw)?;
        TorSocksServer::start(Path::new(state), Path::new(cache), country, 0)
    })();

    match result {
        Ok(server) => {
            if !out_port.is_null() {
                unsafe {
                    *out_port = server.port();
                }
            }
            Box::into_raw(Box::new(server))
        }
        Err(msg) => {
            unsafe { write_err(err_buf, err_len, &msg) };
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn onevpn_tor_is_running(handle: *const TorSocksServer) -> bool {
    if handle.is_null() {
        return false;
    }
    unsafe { (*handle).is_running() }
}

#[no_mangle]
pub extern "C" fn onevpn_tor_stop(handle: *mut TorSocksServer) {
    if handle.is_null() {
        return;
    }
    let mut server = unsafe { Box::from_raw(handle) };
    server.stop();
}

#[no_mangle]
pub extern "C" fn onevpn_tor_version() -> *const c_char {
    VERSION_CSTR.as_ptr().cast::<c_char>()
}

#[cfg(target_os = "android")]
mod android_jni {
    use super::*;
    use jni::objects::{JClass, JString};
    use jni::sys::{jboolean, jint, jlong};
    use jni::JNIEnv;

    #[no_mangle]
    pub extern "system" fn Java_app_onevpn_vpn_OneVpnTorNative_nativeStart(
        mut env: JNIEnv,
        _class: JClass,
        state_dir: JString,
        cache_dir: JString,
        exit_country: JString,
    ) -> jlong {
        let res = (|| -> Result<TorSocksServer, String> {
            let state: String = env
                .get_string(&state_dir)
                .map_err(|e| format!("state_dir: {e}"))?
                .into();
            let cache: String = env
                .get_string(&cache_dir)
                .map_err(|e| format!("cache_dir: {e}"))?
                .into();
            let country_str: String = env
                .get_string(&exit_country)
                .map_err(|e| format!("exit_country: {e}"))?
                .into();
            let cc = parse_exit_country(&country_str)?;
            TorSocksServer::start(Path::new(&state), Path::new(&cache), cc, 0)
        })();

        match res {
            Ok(server) => Box::into_raw(Box::new(server)) as jlong,
            Err(err) => {
                let _ = env.throw_new("java/lang/RuntimeException", err);
                0
            }
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_app_onevpn_vpn_OneVpnTorNative_nativePort(
        _env: JNIEnv,
        _class: JClass,
        handle: jlong,
    ) -> jint {
        if handle == 0 {
            return 0;
        }
        unsafe { (*(handle as *const TorSocksServer)).port() as jint }
    }

    #[no_mangle]
    pub extern "system" fn Java_app_onevpn_vpn_OneVpnTorNative_nativeIsRunning(
        _env: JNIEnv,
        _class: JClass,
        handle: jlong,
    ) -> jboolean {
        if handle == 0 {
            return 0;
        }
        let running = unsafe { (*(handle as *const TorSocksServer)).is_running() };
        if running { 1 } else { 0 }
    }

    #[no_mangle]
    pub extern "system" fn Java_app_onevpn_vpn_OneVpnTorNative_nativeStop(
        _env: JNIEnv,
        _class: JClass,
        handle: jlong,
    ) {
        if handle == 0 {
            return;
        }
        let mut server = unsafe { Box::from_raw(handle as *mut TorSocksServer) };
        server.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn test_parse_exit_country() {
        assert_eq!(parse_exit_country("").unwrap(), None);
        assert_eq!(parse_exit_country("   ").unwrap(), None);
        assert_eq!(
            parse_exit_country("de").unwrap().unwrap().get(),
            "DE"
        );
        assert_eq!(
            parse_exit_country(" US ").unwrap().unwrap().get(),
            "US"
        );
        assert!(parse_exit_country("USA").is_err());
        assert!(parse_exit_country("12").is_err());
        assert!(parse_exit_country("A").is_err());
    }

    #[tokio::test]
    async fn test_read_socks5_connect_ipv4_domain_ipv6() {
        let v4 = [0x05u8, 0x01, 0x00, 0x01, 1, 1, 1, 1, 0x01, 0xBB];
        let parsed = read_socks5_connect_request(&mut Cursor::new(&v4[..]))
            .await
            .unwrap();
        assert_eq!(
            parsed,
            SocksTarget {
                host: "1.1.1.1".to_string(),
                port: 443
            }
        );

        let mut dom = vec![0x05u8, 0x01, 0x00, 0x03, 11];
        dom.extend_from_slice(b"example.com");
        dom.extend_from_slice(&80u16.to_be_bytes());
        let parsed = read_socks5_connect_request(&mut Cursor::new(&dom[..]))
            .await
            .unwrap();
        assert_eq!(
            parsed,
            SocksTarget {
                host: "example.com".to_string(),
                port: 80
            }
        );

        let mut v6 = vec![0x05u8, 0x01, 0x00, 0x04];
        v6.extend_from_slice(&Ipv6Addr::LOCALHOST.octets());
        v6.extend_from_slice(&8443u16.to_be_bytes());
        let parsed = read_socks5_connect_request(&mut Cursor::new(&v6[..]))
            .await
            .unwrap();
        assert_eq!(
            parsed,
            SocksTarget {
                host: "::1".to_string(),
                port: 8443
            }
        );
    }

    #[tokio::test]
    async fn test_read_socks5_rejects_bad_cmd_and_port() {
        let bind_cmd = [0x05u8, 0x02, 0x00, 0x01, 1, 1, 1, 1, 0x00, 0x50];
        let (code, _) = read_socks5_connect_request(&mut Cursor::new(&bind_cmd[..]))
            .await
            .unwrap_err();
        assert_eq!(code, 0x07);

        let zero_port = [0x05u8, 0x01, 0x00, 0x01, 1, 1, 1, 1, 0x00, 0x00];
        let (code, _) = read_socks5_connect_request(&mut Cursor::new(&zero_port[..]))
            .await
            .unwrap_err();
        assert_eq!(code, 0x01);
    }

    #[test]
    #[ignore = "requires live Tor network bootstrap"]
    fn test_live_tor_exit_country() {
        use std::io::{Read, Write};

        let base = std::env::temp_dir().join("onevpn-tor-live-test");
        let state = base.join("state");
        let cache = base.join("cache");
        let cc = parse_exit_country("DE").unwrap();
        let mut srv = TorSocksServer::start(&state, &cache, cc, 0).expect("start TorSocksServer");
        assert!(srv.is_running());
        let port = srv.port();
        assert!(port > 0);

        let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
        let mut stream = std::net::TcpStream::connect_timeout(&addr, Duration::from_secs(10))
            .expect("connect to local Tor SOCKS5");
        stream
            .set_read_timeout(Some(Duration::from_secs(45)))
            .expect("set read timeout");
        stream
            .set_write_timeout(Some(Duration::from_secs(45)))
            .expect("set write timeout");

        // RFC 1928 no-auth greeting
        stream.write_all(&[0x05, 0x01, 0x00]).expect("write greeting");
        let mut greet_resp = [0u8; 2];
        stream.read_exact(&mut greet_resp).expect("read greeting reply");
        assert_eq!(greet_resp, [0x05, 0x00], "unexpected SOCKS5 greeting reply");

        // CONNECT 1.1.1.1:80
        let connect_req = [0x05u8, 0x01, 0x00, 0x01, 1, 1, 1, 1, 0x00, 0x50];
        stream.write_all(&connect_req).expect("write CONNECT");
        let mut reply = [0u8; 10];
        stream.read_exact(&mut reply).expect("read CONNECT reply");
        assert_eq!(reply[0], 0x05, "unexpected SOCKS version in reply");
        assert_eq!(reply[1], 0x00, "SOCKS5 CONNECT failed with code {}", reply[1]);

        stream
            .write_all(b"GET /cdn-cgi/trace HTTP/1.1\r\nHost: 1.1.1.1\r\nConnection: close\r\n\r\n")
            .expect("write HTTP request");
        let mut body = String::new();
        stream.read_to_string(&mut body).expect("read HTTP response");
        println!("=== LIVE TOR DE TRACE ===\n{body}");

        srv.stop();
        assert!(!srv.is_running());
        assert!(body.contains("loc=DE"), "expected loc=DE in trace response, got:\n{body}");
    }
}
