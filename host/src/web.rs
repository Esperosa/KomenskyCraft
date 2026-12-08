//! HTTP(S) servery: veřejný portál (HTTPS), přesměrování + CA (HTTP) a lokální administrace.

use crate::host::{AppState, ADMIN_PORT};
use axum::{
    body::Body,
    extract::{Path, Query, Request, State},
    middleware::{self, Next},
    http::{header, HeaderName, HeaderValue, StatusCode, Uri},
    response::{IntoResponse, Redirect, Response},
    routing::{get, post},
    Json, Router,
};
use rust_embed::RustEmbed;
use std::os::windows::process::CommandExt;
use serde_json::{json, Value};
use std::{collections::HashMap, net::SocketAddr, sync::Arc};
use tower_http::{services::ServeDir, set_header::SetResponseHeaderLayer};

#[derive(RustEmbed)]
#[folder = "ui/"]
struct Ui;

type S = Arc<AppState>;

fn asset(name: &str) -> Response {
    match Ui::get(name) {
        Some(f) => {
            let mime = mime_guess::from_path(name).first_or_octet_stream();
            ([(header::CONTENT_TYPE, mime.to_string()), (header::CACHE_CONTROL, "no-cache".to_string())], f.data.into_owned()).into_response()
        }
        None => (StatusCode::NOT_FOUND, "404").into_response(),
    }
}

fn start_page(port: u16) -> Response {
    match Ui::get("start.html") {
        Some(f) => {
            let t = String::from_utf8_lossy(&f.data).replace("{{HTTPS_PORT}}", &port.to_string());
            ([(header::CONTENT_TYPE, "text/html; charset=utf-8".to_string()), (header::CACHE_CONTROL, "no-cache".to_string())], t).into_response()
        }
        None => (StatusCode::NOT_FOUND, "404").into_response(),
    }
}

async fn page(Path(_): Path<()>) -> Response {
    asset("portal.html")
}

async fn static_ui(uri: Uri) -> Response {
    let p = uri.path().trim_start_matches('/');
    let p = match p {
        "" => "portal.html",
        "map" => "map.html",
        "display" => "display.html",
        "stats" => "stats.html",
        "help" => "help.html",
        x => x,
    };
    // administrační stránky se na veřejném portu nenabízejí
    if p.starts_with("admin") {
        return (StatusCode::NOT_FOUND, "404").into_response();
    }
    asset(p)
}

// ------------------------------------------------------------------ veřejné API
async fn api_status(State(s): State<S>) -> Json<Value> {
    let st = s.settings.read().unwrap().clone();
    let stats = s.read_stats();
    let running = s.is_running().await;
    let up = s.started_at.lock().unwrap().map(|t| t.elapsed().as_secs()).unwrap_or(0);
    Json(json!({
        "name": st.server_name, "motd": st.motd, "world": st.world_name, "running": running,
        "online": stats["online"], "max": st.max_players, "players": stats["players"], "uptime": up,
        "tod": stats["tod"], "announcement": st.announcement, "ip": s.lan_ip(), "game_port": st.game_port,
        "https_port": st.https_port, "http_port": st.http_port, "registration_open": st.registration_open,
        "code_required": !st.registration_code.is_empty(), "rotate_secs": st.rotate_secs, "spawn": stats["spawn"],
        "creative": st.creative, "pvp": st.pvp, "game_state": s.read_game()["state"],
    }))
}

async fn api_stats(State(s): State<S>) -> Json<Value> {
    Json(s.read_public())
}

async fn api_map(State(s): State<S>) -> Response {
    match std::fs::read(s.world_dir().join("kc/map.json")) {
        Ok(b) => ([(header::CONTENT_TYPE, "application/json"), (header::CACHE_CONTROL, "no-cache")], b).into_response(),
        Err(_) => ([(header::CONTENT_TYPE, "application/json")], "{}").into_response(),
    }
}

async fn api_metrics(State(s): State<S>) -> Json<Value> {
    let m = s.metrics.lock().unwrap();
    let v: Vec<_> = m.iter().rev().take(150).cloned().collect::<Vec<_>>().into_iter().rev().collect();
    Json(json!({ "samples": v, "crashes": *s.crashes.lock().unwrap() }))
}

async fn api_qr(Query(q): Query<HashMap<String, String>>) -> Response {
    let text = q.get("text").cloned().unwrap_or_default();
    if text.len() > 300 {
        return (StatusCode::BAD_REQUEST, "dlouhý text").into_response();
    }
    match qrcode::QrCode::new(text.as_bytes()) {
        Ok(c) => {
            let svg = c.render::<qrcode::render::svg::Color>().min_dimensions(240, 240).quiet_zone(true).build();
            ([(header::CONTENT_TYPE, "image/svg+xml")], svg).into_response()
        }
        Err(_) => (StatusCode::BAD_REQUEST, "QR").into_response(),
    }
}

async fn ca_crt(State(s): State<S>) -> Response {
    match std::fs::read(s.data.join("certs/ca.crt")) {
        Ok(b) => ([(header::CONTENT_TYPE, "application/x-x509-ca-cert"), (header::CONTENT_DISPOSITION, "attachment; filename=\"KomenskyCraft-CA.crt\"")], b).into_response(),
        Err(_) => (StatusCode::NOT_FOUND, "CA zatím neexistuje").into_response(),
    }
}

fn public_router(s: S) -> Router {
    Router::new()
        .route("/api/status", get(api_status))
        .route("/api/stats", get(api_stats))
        .route("/api/map", get(api_map))
        .route("/api/metrics", get(api_metrics))
        .route("/api/qr", get(api_qr))
        .route("/ca.crt", get(ca_crt))
        .nest_service("/play", ServeDir::new(s.runtime.join("www")))
        .fallback(static_ui)
        .with_state(s)
}

// ------------------------------------------------------------------ administrace (jen loopback)
/// Existuje naše pravidlo ve Windows Firewallu? (čtení nevyžaduje oprávnění správce)
fn firewall_rule_exists() -> bool {
    use std::sync::Mutex;
    static CACHE: Mutex<Option<(std::time::Instant, bool)>> = Mutex::new(None);
    if let Some((t, v)) = *CACHE.lock().unwrap() {
        if t.elapsed().as_secs() < 30 {
            return v;
        }
    }
    let v = firewall_rule_exists_raw();
    *CACHE.lock().unwrap() = Some((std::time::Instant::now(), v));
    v
}

fn firewall_rule_exists_raw() -> bool {
    std::process::Command::new("netsh").creation_flags(0x0800_0000)
        .args(["advfirewall", "firewall", "show", "rule", "name=KomenskyCraft-Web"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).contains("KomenskyCraft-Web"))
        .unwrap_or(false)
}

async fn admin_state(State(s): State<S>) -> Json<Value> {
    let st = s.settings.read().unwrap().clone();
    let stats = s.read_stats();
    let running = s.is_running().await;
    let up = s.started_at.lock().unwrap().map(|t| t.elapsed().as_secs()).unwrap_or(0);
    let ip = s.lan_ip();
    let mem = s.metrics.lock().unwrap().back().cloned();
    Json(json!({
        "settings": st, "running": running, "uptime": up, "ips": *s.ips.read().unwrap(), "ip": ip,
        "stats": stats, "game": s.read_game(), "backups": s.list_backups(), "last_backup": *s.last_backup.lock().unwrap(),
        "event": *s.last_event.lock().unwrap(), "crashes": *s.crashes.lock().unwrap(), "sample": mem,
        "links": {
            "play": format!("https://{ip}:{}/", st.https_port), "map": format!("https://{ip}:{}/map", st.https_port),
            "display": format!("https://{ip}:{}/display", st.https_port), "stats": format!("https://{ip}:{}/stats", st.https_port),
            "ca": format!("http://{ip}:{}/ca.crt", st.http_port),
            "start": format!("http://{ip}:{}/", st.http_port),
        },
        "setup_done": st.setup_done,
        "firewall_rule": firewall_rule_exists(),
    }))
}

async fn admin_hw() -> Json<Value> {
    let mut sys = sysinfo::System::new_all();
    sys.refresh_all();
    let disks = sysinfo::Disks::new_with_refreshed_list();
    let free = disks.iter().map(|d| d.available_space()).max().unwrap_or(0);
    let cpu = sys.cpus().first().map(|c| c.brand().to_string()).unwrap_or_default();
    Json(json!({
        "os": sysinfo::System::long_os_version().unwrap_or_default(), "cpu": cpu,
        "cores_physical": sys.physical_core_count().unwrap_or(0), "cores_logical": sys.cpus().len(),
        "ram": sys.total_memory(), "disk_free": free,
        "ips": AppState::detect_ips(),
    }))
}

async fn admin_action(State(s): State<S>, Path(a): Path<String>, body: Option<Json<Value>>) -> (StatusCode, Json<Value>) {
    let b = body.map(|j| j.0).unwrap_or(json!({}));
    let r: anyhow::Result<Value> = async {
        match a.as_str() {
            "start" => { s.start_all().await?; Ok(json!("ok")) }
            "stop" => { s.stop_all().await; Ok(json!("ok")) }
            "restart" => { s.restart().await?; Ok(json!("ok")) }
            "backup" => {
                let s2 = s.clone();
                let n = tokio::task::spawn_blocking(move || s2.backup_now()).await??;
                Ok(json!(n))
            }
            "restore" => { s.restore(b["name"].as_str().unwrap_or("")).await?; Ok(json!("ok")) }
            "settings" => {
                let new: crate::host::Settings = serde_json::from_value(b)?;
                *s.settings.write().unwrap() = new;
                s.save_settings();
                Ok(json!("ok"))
            }
            "select_ip" => {
                *s.selected_ip.write().unwrap() = b["ip"].as_str().map(|x| x.to_string());
                Ok(json!("ok"))
            }
            "cmd" => {
                anyhow::ensure!(s.mod_cmd(b), "Server neběží, příkaz se neprovedl");
                Ok(json!("ok"))
            }
            "firewall" => {
                // Pravidla jen pro naše programy a jen pro místní podsíť (nic do internetu), na všech profilech sítě
                // (školní síť bývá ve Windows označena jako "veřejná"). Vyžádá UAC. Firewall se nevypíná.
                let st = s.settings.read().unwrap().clone();
                let exe = std::env::current_exe().unwrap_or_default();
                let proxy = s.runtime.join("lwproxy.exe");
                let mut script = String::from("@echo off\r\n");
                for n in ["KomenskyCraft-Web", "KomenskyCraft-Proxy", "KomenskyCraft-TCP", "KomenskyCraft-UDP"] {
                    script.push_str(&format!("netsh advfirewall firewall delete rule name={n} >nul\r\n"));
                }
                script.push_str(&format!(
                    "netsh advfirewall firewall add rule name=KomenskyCraft-Web dir=in action=allow protocol=TCP localport={},{} remoteip=LocalSubnet profile=any program=\"{}\"\r\n",
                    st.http_port, st.https_port, exe.display()
                ));
                script.push_str(&format!(
                    "netsh advfirewall firewall add rule name=KomenskyCraft-Proxy dir=in action=allow protocol=TCP localport=7778 remoteip=LocalSubnet profile=any program=\"{}\"\r\n",
                    proxy.display()
                ));
                let bat = s.data.join("firewall.cmd");
                std::fs::write(&bat, script)?;
                let ps = format!("Start-Process cmd -Verb RunAs -WindowStyle Hidden -ArgumentList '/c','\"{}\"'", bat.display());
                std::process::Command::new("powershell").creation_flags(0x0800_0000).args(["-NoProfile", "-Command", &ps]).spawn()?;
                Ok(json!("ok"))
            }
            "trust_ca" => {
                // Certifikát do úložiště aktuálního uživatele na tomto počítači (Windows zobrazí potvrzovací okno).
                let ca = s.data.join("certs/ca.crt");
                std::process::Command::new("certutil").creation_flags(0x0800_0000).args(["-user", "-addstore", "Root"]).arg(&ca).spawn()?;
                Ok(json!("ok"))
            }
            "open_game" => {
                let st = s.settings.read().unwrap().clone();
                let url = format!("https://{}:{}/", s.lan_ip(), st.https_port);
                std::process::Command::new("cmd").creation_flags(0x0800_0000).args(["/c", "start", "", &url]).spawn()?;
                Ok(json!("ok"))
            }
            "quit" => {
                let s2 = s.clone();
                tokio::spawn(async move { s2.shutdown_all().await; std::process::exit(0); });
                Ok(json!("ok"))
            }
            "reset_world" => {
                s.stop_all().await;
                let old = s.data.join(format!("world-old-{}", chrono::Local::now().format("%Y%m%d-%H%M%S")));
                let _ = std::fs::rename(s.world_dir(), old);
                Ok(json!("ok"))
            }
            _ => anyhow::bail!("Neznámá akce"),
        }
    }
    .await;
    match r {
        Ok(v) => (StatusCode::OK, Json(json!({"ok": true, "result": v}))),
        Err(e) => {
            s.event(format!("Chyba akce {a}: {e}"));
            (StatusCode::BAD_REQUEST, Json(json!({"ok": false, "error": e.to_string()})))
        }
    }
}

async fn admin_log(State(s): State<S>, Path(which): Path<String>) -> String {
    let f = match which.as_str() {
        "luanti" => "logs/luanti.log",
        "crashes" => "logs/crashes.log",
        _ => "logs/host.log",
    };
    let txt = std::fs::read_to_string(s.data.join(f)).unwrap_or_default();
    let lines: Vec<&str> = txt.lines().collect();
    let from = lines.len().saturating_sub(200);
    lines[from..].join("\n")
}

async fn admin_export(State(s): State<S>) -> Response {
    let s2 = s.clone();
    match tokio::task::spawn_blocking(move || s2.export_world_path()).await {
        Ok(Ok(p)) => match std::fs::read(&p) {
            Ok(b) => ([(header::CONTENT_TYPE, "application/zip".to_string()), (header::CONTENT_DISPOSITION, format!("attachment; filename=\"{}\"", p.file_name().unwrap().to_string_lossy()))], b).into_response(),
            Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()).into_response(),
        },
        _ => (StatusCode::INTERNAL_SERVER_ERROR, "export selhal").into_response(),
    }
}

async fn admin_import(State(s): State<S>, body: axum::body::Bytes) -> (StatusCode, Json<Value>) {
    let name = format!("import-{}.zip", chrono::Local::now().format("%Y%m%d-%H%M%S"));
    if std::fs::write(s.data.join("backups").join(&name), &body).is_err() {
        return (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({"ok": false})));
    }
    match s.restore(&name).await {
        Ok(_) => (StatusCode::OK, Json(json!({"ok": true}))),
        Err(e) => (StatusCode::BAD_REQUEST, Json(json!({"ok": false, "error": e.to_string()}))),
    }
}

fn admin_router(s: S) -> Router {
    Router::new()
        .route("/state", get(admin_state))
        .route("/hw", get(admin_hw))
        .route("/act/:a", post(admin_action))
        .route("/log/:w", get(admin_log))
        .route("/export", get(admin_export))
        .route("/import", post(admin_import).layer(axum::extract::DefaultBodyLimit::max(4usize << 30)))
        .route("/metrics", get(api_metrics))
        .route("/qr", get(api_qr))
        .with_state(s)
}

/// Ochrana administrace: jen Host 127.0.0.1/localhost (DNS rebinding) a u POST vlastní hlavička
/// (cizí web ji bez povolení CORS poslat nemůže, tím je zablokováno CSRF).
async fn guard(req: Request, next: Next) -> Response {
    let h = req.headers();
    let host_ok = h
        .get(header::HOST)
        .and_then(|v| v.to_str().ok())
        .map(|v| v == format!("127.0.0.1:{ADMIN_PORT}") || v == format!("localhost:{ADMIN_PORT}"))
        .unwrap_or(false);
    let origin_ok = h
        .get(header::ORIGIN)
        .and_then(|v| v.to_str().ok())
        .map(|o| o == format!("http://127.0.0.1:{ADMIN_PORT}") || o == format!("http://localhost:{ADMIN_PORT}"))
        .unwrap_or(true);
    let post_ok = req.method() != axum::http::Method::POST || h.get("x-kc").is_some();
    if !host_ok || !origin_ok || !post_ok {
        return (StatusCode::FORBIDDEN, "zakázáno").into_response();
    }
    next.run(req).await
}

fn admin_full(s: S) -> Router {
    Router::new()
        .nest("/api", admin_router(s.clone()))
        .fallback(|uri: Uri| async move {
            let p = uri.path().trim_start_matches('/');
            asset(if p.is_empty() { "admin.html" } else { p })
        })
        .layer(middleware::from_fn(guard))
}

// ------------------------------------------------------------------ spuštění
pub async fn run(s: S) {
    *s.ips.write().unwrap() = AppState::detect_ips();
    if let Err(e) = s.ensure_certs() {
        s.event(format!("Certifikáty: {e}"));
    }
    tokio::spawn(s.clone().supervise());

    let st = s.settings.read().unwrap().clone();
    let d = s.data.join("certs");

    // administrace – jen z tohoto počítače
    let admin = admin_full(s.clone());
    tokio::spawn(async move {
        let l = tokio::net::TcpListener::bind(("127.0.0.1", ADMIN_PORT)).await.expect("admin port");
        axum::serve(l, admin).await.ok();
    });

    // HTTP: přesměrování na HTTPS a stažení certifikátu
    let s_http = s.clone();
    tokio::spawn(async move {
        let st = s_http.settings.read().unwrap().clone();
        let https_port = st.https_port;
        let app = Router::new()
            .route("/ca.crt", get(ca_crt))
            .route("/help", get(|| async { asset("help.html") }))
            .route("/api/qr", get(api_qr))
            .route("/", get(move || async move { start_page(https_port) }))
            .route("/start", get(move || async move { start_page(https_port) }))
            .route("/kc.css", get(|| async { asset("kc.css") }))
            .route("/kc.js", get(|| async { asset("kc.js") }))
            .route("/lang.js", get(|| async { asset("lang.js") }))
            .fallback(move |headers: axum::http::HeaderMap, uri: Uri| async move {
                let host = headers.get(header::HOST).and_then(|h| h.to_str().ok()).unwrap_or("localhost").split(':').next().unwrap_or("localhost").to_string();
                Redirect::temporary(&format!("https://{host}:{https_port}{}", uri.path()))
            })
            .with_state(s_http.clone());
        match tokio::net::TcpListener::bind(("0.0.0.0", st.http_port)).await {
            Ok(l) => { axum::serve(l, app).await.ok(); }
            Err(e) => s_http.event(format!("HTTP port {} nelze otevřít: {e}", st.http_port)),
        }
    });

    // HTTPS: portál a hra (COOP/COEP kvůli SharedArrayBuffer)
    let cfg = axum_server::tls_rustls::RustlsConfig::from_pem_file(d.join("server.crt"), d.join("server.key")).await.expect("TLS");
    *s.tls.lock().await = Some(cfg.clone());
    let app = public_router(s.clone())
        .layer(SetResponseHeaderLayer::overriding(HeaderName::from_static("cross-origin-opener-policy"), HeaderValue::from_static("same-origin")))
        .layer(SetResponseHeaderLayer::overriding(HeaderName::from_static("cross-origin-embedder-policy"), HeaderValue::from_static("require-corp")))
        .layer(SetResponseHeaderLayer::overriding(HeaderName::from_static("cross-origin-resource-policy"), HeaderValue::from_static("same-origin")))
        .layer(SetResponseHeaderLayer::overriding(HeaderName::from_static("x-content-type-options"), HeaderValue::from_static("nosniff")));
    let addr: SocketAddr = ([0, 0, 0, 0], st.https_port).into();
    if let Err(e) = axum_server::bind_rustls(addr, cfg).serve(app.into_make_service()).await {
        s.event(format!("HTTPS port {} nelze otevřít: {e}", st.https_port));
    }
    let _ = Body::empty();
    let _ = page;
}
