use onevpn_tor::{parse_exit_country, TorSocksServer};
use std::path::PathBuf;
use std::process;
use std::time::Duration;

fn usage() {
    eprintln!(
        "Usage: onevpn-tor --port <port> --state-dir <dir> --cache-dir <dir> [--country <CC>]"
    );
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mut port: u16 = 0;
    let mut state_dir: Option<PathBuf> = None;
    let mut cache_dir: Option<PathBuf> = None;
    let mut country_raw = String::new();

    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--port" | "-p" => {
                i += 1;
                if i >= args.len() {
                    usage();
                    process::exit(2);
                }
                port = match args[i].parse::<u16>() {
                    Ok(v) => v,
                    Err(e) => {
                        eprintln!("Invalid --port: {e}");
                        process::exit(2);
                    }
                };
            }
            "--state-dir" => {
                i += 1;
                if i >= args.len() {
                    usage();
                    process::exit(2);
                }
                state_dir = Some(PathBuf::from(&args[i]));
            }
            "--cache-dir" => {
                i += 1;
                if i >= args.len() {
                    usage();
                    process::exit(2);
                }
                cache_dir = Some(PathBuf::from(&args[i]));
            }
            "--country" | "-c" => {
                i += 1;
                if i >= args.len() {
                    usage();
                    process::exit(2);
                }
                country_raw = args[i].clone();
            }
            "--help" | "-h" => {
                usage();
                return;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                usage();
                process::exit(2);
            }
        }
        i += 1;
    }

    let state = state_dir.unwrap_or_else(|| std::env::temp_dir().join("onevpn-tor/state"));
    let cache = cache_dir.unwrap_or_else(|| std::env::temp_dir().join("onevpn-tor/cache"));
    let exit_country = match parse_exit_country(&country_raw) {
        Ok(cc) => cc,
        Err(e) => {
            eprintln!("{e}");
            process::exit(2);
        }
    };

    let server = match TorSocksServer::start(&state, &cache, exit_country, port) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("Failed to start onevpn-tor: {e}");
            process::exit(1);
        }
    };

    println!("onevpn-tor listening on 127.0.0.1:{}", server.port());
    while server.is_running() {
        std::thread::sleep(Duration::from_secs(1));
    }
}
