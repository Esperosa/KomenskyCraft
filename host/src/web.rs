//! HTTP(S) servery: veřejný portál (HTTPS), přesměrování + CA (HTTP) a lokální administrace.

use crate::host::{admin_port, redirect_host, valid_icon_name, validate_select_ip, AppState, Busy, OpGuard};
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
use futures_util::StreamExt;
use std::{collections::HashMap, net::SocketAddr, sync::Arc};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio_util::io::ReaderStream;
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
        "online": stats["online"], "max": st.max_players, "players": public_names(&stats), "uptime": up,
        "tod": stats["tod"], "announcement": st.announcement, "ip": s.lan_ip(), "game_port": st.game_port,
        "https_port": st.https_port, "http_port": st.http_port, "registration_open": st.registration_open,
        "code_required": !st.registration_code.is_empty(), "rotate_secs": st.rotate_secs, "spawn": stats["spawn"],
        "creative": st.creative, "pvp": st.pvp, "game_state": s.read_game()["state"],
    }))
}

async fn api_stats(State(s): State<S>) -> Json<Value> {
    Json(s.read_public())
}

/// Veřejně smí být vidět jen jména hráčů.
fn public_names(stats: &Value) -> Vec<Value> {
    stats["players"].as_array().map(|a| a.iter().map(|p| json!({"name": p["name"]})).collect()).unwrap_or_default()
}

fn no_store(mut r: Response) -> Response {
    r.headers_mut().insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    r
}

fn json_bytes(b: Vec<u8>, cache: &'static str) -> Response {
    ([(header::CONTENT_TYPE, "application/json"), (header::CACHE_CONTROL, cache)], b).into_response()
}

/// Revize mapy: kc/tiles_rev (číslo), jinak čas změny souboru s dlaždicemi.
async fn map_rev(s: &S, tiles: &std::path::Path) -> String {
    let kc = s.world_dir().join("kc");
    if let Ok(m) = tokio::fs::metadata(kc.join("tiles_rev")).await {
        if m.len() <= 64 {
            if let Ok(t) = tokio::fs::read_to_string(kc.join("tiles_rev")).await {
                let t = t.trim();
                if !t.is_empty() && t.bytes().all(|b| b.is_ascii_digit()) {
                    return t.to_string();
                }
            }
        }
    }
    tokio::fs::metadata(tiles).await.ok().and_then(|m| m.modified().ok()).and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_secs().to_string()).unwrap_or_else(|| "0".into())
}

fn rev_json(rev: &str) -> String {
    if rev.len() < 19 { rev.to_string() } else { format!("\"{rev}\"") }
}

/// Mapa se posílá jako syrové bajty souboru (stream, bez parsování), s ETag = revize.
async fn api_map(State(s): State<S>, Query(q): Query<HashMap<String, String>>, headers: axum::http::HeaderMap) -> Response {
    let kc = s.world_dir().join("kc");
    let mut path = kc.join("tiles.json");
    if !path.exists() {
        path = kc.join("map.json"); // starší verze modu
    }
    let rev = map_rev(&s, &path).await;
    if q.contains_key("rev_only") {
        return no_store(json_bytes(format!("{{\"rev\":{}}}", rev_json(&rev)).into_bytes(), "no-store"));
    }
    let etag = format!("\"{rev}\"");
    let inm = headers.get(header::IF_NONE_MATCH).and_then(|v| v.to_str().ok()).unwrap_or("");
    if inm.split(',').any(|t| t.trim().trim_start_matches("W/") == etag) {
        return (StatusCode::NOT_MODIFIED, [(header::ETAG, etag), (header::CACHE_CONTROL, "no-cache".to_string())]).into_response();
    }
    let hdrs = [(header::CONTENT_TYPE, "application/json".to_string()), (header::CACHE_CONTROL, "no-cache".to_string()), (header::ETAG, etag)];
    let Ok(mut f) = tokio::fs::File::open(&path).await else {
        return (hdrs, format!("{{\"rev\":{},\"tiles\":{{}}}}", rev_json(&rev))).into_response();
    };
    let len = f.metadata().await.map(|m| m.len()).unwrap_or(0);
    let mut head = [0u8; 48];
    let n = f.read(&mut head).await.unwrap_or(0);
    let _ = f.seek(std::io::SeekFrom::Start(0)).await;
    let h = String::from_utf8_lossy(&head[..n]);
    let h = h.trim_start();
    let (pre, suf) = if h.starts_with("{\"rev\"") || h.starts_with("{\"tiles\"") {
        (String::new(), "")
    } else {
        (format!("{{\"rev\":{},\"tiles\":", rev_json(&rev)), "}")
    };
    let total = pre.len() as u64 + len + suf.len() as u64;
    let body = futures_util::stream::once(async move { Ok::<_, std::io::Error>(axum::body::Bytes::from(pre)) })
        .chain(ReaderStream::with_capacity(f.take(len), 64 * 1024))
        .chain(futures_util::stream::once(async move { Ok(axum::body::Bytes::from(suf)) }));
    let mut r = (hdrs, Body::from_stream(body)).into_response();
    r.headers_mut().insert(header::CONTENT_LENGTH, HeaderValue::from(total));
    r
}

/// Pozice hráčů pro mapu. Veřejně jen name, x, z, team, zone (ve hře bez souřadnic).
async fn api_live_public(State(s): State<S>) -> Response {
    let game = s.read_game();
    let in_game = matches!(game["state"].as_str(), Some("countdown") | Some("running") | Some("roundend"));
    let list: Vec<Value> = s.read_live().as_array().cloned().unwrap_or_default().into_iter().map(|p| {
        let mut o = json!({"name": p["name"], "team": p["team"], "zone": p["zone"]});
        if !in_game {
            o["x"] = p["x"].clone();
            o["z"] = p["z"].clone();
        }
        o
    }).collect();
    no_store(Json(json!({"players": list, "game": in_game})).into_response())
}

async fn api_live_admin(State(s): State<S>) -> Response {
    no_store(Json(json!({"players": s.read_live(), "game": s.read_game()["state"]})).into_response())
}

async fn api_items(State(s): State<S>) -> Response {
    let b = s.items_json();
    json_bytes(b.as_ref().clone(), "no-cache")
}

async fn api_icon(State(s): State<S>, Path(file): Path<String>) -> Response {
    if !valid_icon_name(&file) {
        return (StatusCode::BAD_REQUEST, "neplatný název").into_response();
    }
    let vl = s.runtime.join("luanti/games/voxelibre");
    let dirs = [
        vl.join("textures"),
        vl.join("mods/ITEMS/mcl_bone_meal/textures"),
        vl.join("mods/ITEMS/mcl_compressed_blocks/textures"),
        vl.join("mods/PLAYER/mcl_skins/textures"),
        s.home.join("luanti/voxelibre/textures"),
    ];
    for d in dirs {
        let p = d.join(&file);
        if let Ok(m) = tokio::fs::metadata(&p).await {
            if m.is_file() && m.len() <= 1 << 20 {
                if let Ok(b) = tokio::fs::read(&p).await {
                    return ([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, "public, max-age=86400")], b).into_response();
                }
            }
        }
    }
    (StatusCode::NOT_FOUND, [(header::CACHE_CONTROL, "public, max-age=60")], "ikona neexistuje").into_response()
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
        .route("/api/live", get(api_live_public))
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
        "firewall_rule": tokio::task::spawn_blocking(firewall_rule_exists).await.unwrap_or(false),
        "cmd_busy": s.cmd_busy(),
        "ops": {"busy": s.op_lock.current().is_some(), "current": s.op_lock.current()},
        "players_live": s.read_live(),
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

fn op(s: &S, name: &str) -> anyhow::Result<OpGuard> {
    s.op_lock.try_acquire(name).ok_or_else(|| Busy(s.op_lock.current().unwrap_or_default()).into())
}

async fn admin_action(State(s): State<S>, Path(a): Path<String>, body: Option<Json<Value>>) -> (StatusCode, Json<Value>) {
    let b = body.map(|j| j.0).unwrap_or(json!({}));
    if a == "cmd" {
        // příkaz modu: čeká max 2,5 s na výsledek (kc/cmd_result.json)
        return match s.run_cmd(b).await {
            Ok(v) => (StatusCode::OK, Json(v)),
            Err(e) => (StatusCode::BAD_REQUEST, Json(json!({"ok": false, "error": e}))),
        };
    }
    let r: anyhow::Result<Value> = async {
        match a.as_str() {
            "start" => { let _g = op(&s, "start")?; s.start_all().await?; Ok(json!("ok")) }
            "stop" => { let _g = op(&s, "stop")?; s.stop_all().await; Ok(json!("ok")) }
            "restart" => { let _g = op(&s, "restart")?; s.restart().await?; Ok(json!("ok")) }
            "backup" => {
                let _g = op(&s, "backup")?;
                let s2 = s.clone();
                let n = tokio::task::spawn_blocking(move || s2.backup_now()).await??;
                Ok(json!(n))
            }
            "restore" => { let _g = op(&s, "restore")?; s.restore(b["name"].as_str().unwrap_or("")).await?; Ok(json!("ok")) }
            "settings" => {
                let mut new: crate::host::Settings = serde_json::from_value(b)?;
                new.validate().map_err(|e| anyhow::anyhow!(e))?;
                let old = std::mem::replace(&mut *s.settings.write().unwrap(), new.clone());
                s.save_settings();
                s.apply_settings_change(&old, &new);
                Ok(json!("ok"))
            }
            "select_ip" => {
                let known: Vec<String> = s.ips.read().unwrap().iter().map(|i| i.ip.clone()).collect();
                let ip = validate_select_ip(b["ip"].as_str().unwrap_or(""), &known).map_err(|e| anyhow::anyhow!(e))?;
                *s.selected_ip.write().unwrap() = ip;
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
                let _g = op(&s, "reset_world")?;
                s.stop_all().await;
                let old = s.data.join(format!("world-old-{}", chrono::Local::now().format("%Y%m%d-%H%M%S")));
                if s.world_dir().exists() {
                    std::fs::rename(s.world_dir(), old).map_err(|e| anyhow::anyhow!("Svět nelze přesunout: {e}"))?;
                }
                Ok(json!("ok"))
            }
            _ => anyhow::bail!("Neznámá akce"),
        }
    }
    .await;
    match r {
        Ok(v) => (StatusCode::OK, Json(json!({"ok": true, "result": v}))),
        Err(e) => {
            let code = if e.downcast_ref::<Busy>().is_some() { StatusCode::CONFLICT } else { StatusCode::BAD_REQUEST };
            if code != StatusCode::CONFLICT {
                s.event(format!("Chyba akce {a}: {e}"));
            }
            (code, Json(json!({"ok": false, "error": e.to_string()})))
        }
    }
}

/// Posledních 200 řádků logu; čte jen koncových 64 kB souboru.
async fn admin_log(State(s): State<S>, Path(which): Path<String>) -> String {
    let f = match which.as_str() {
        "luanti" => "logs/luanti.log",
        "crashes" => "logs/crashes.log",
        _ => "logs/host.log",
    };
    const TAIL: u64 = 64 * 1024;
    let Ok(mut file) = tokio::fs::File::open(s.data.join(f)).await else { return String::new() };
    let len = file.metadata().await.map(|m| m.len()).unwrap_or(0);
    let start = len.saturating_sub(TAIL);
    if file.seek(std::io::SeekFrom::Start(start)).await.is_err() {
        return String::new();
    }
    let mut buf = Vec::new();
    let _ = file.take(TAIL).read_to_end(&mut buf).await;
    crate::host::tail_lines(&buf, 200, start > 0)
}

/// Export světa (stream). Má vedlejší efekt (vytvoří zálohu), proto vyžaduje hlavičku x-kc
/// nebo jednorázový token z POST /api/export/token (odkaz ke stažení nemůže poslat hlavičku).
async fn admin_export(State(s): State<S>, Query(q): Query<HashMap<String, String>>, headers: axum::http::HeaderMap) -> Response {
    let ok = headers.get("x-kc").is_some() || q.get("t").map(|t| s.take_export_token(t)).unwrap_or(false);
    if !ok {
        return (StatusCode::FORBIDDEN, "zakázáno").into_response();
    }
    let _g = match op(&s, "export") {
        Ok(g) => g,
        Err(e) => return (StatusCode::CONFLICT, e.to_string()).into_response(),
    };
    let s2 = s.clone();
    let p = match tokio::task::spawn_blocking(move || s2.export_world_path()).await {
        Ok(Ok(p)) => p,
        Ok(Err(e)) => return (StatusCode::INTERNAL_SERVER_ERROR, format!("export selhal: {e}")).into_response(),
        Err(_) => return (StatusCode::INTERNAL_SERVER_ERROR, "export selhal").into_response(),
    };
    drop(_g);
    let Ok(f) = tokio::fs::File::open(&p).await else { return (StatusCode::INTERNAL_SERVER_ERROR, "export selhal").into_response() };
    let len = f.metadata().await.map(|m| m.len()).unwrap_or(0);
    let mut r = (
        [(header::CONTENT_TYPE, "application/zip".to_string()), (header::CONTENT_DISPOSITION, format!("attachment; filename=\"{}\"", p.file_name().unwrap().to_string_lossy()))],
        Body::from_stream(ReaderStream::with_capacity(f, 64 * 1024)),
    )
        .into_response();
    r.headers_mut().insert(header::CONTENT_LENGTH, HeaderValue::from(len));
    r
}

async fn admin_export_token(State(s): State<S>) -> Json<Value> {
    Json(json!({"ok": true, "token": s.new_export_token(), "url": null}))
}

/// Import světa: tělo se streamuje do souboru, ověří se ZIP a teprve pak se provede obnova.
async fn admin_import(State(s): State<S>, body: Body) -> (StatusCode, Json<Value>) {
    let fail = |c: StatusCode, m: String| (c, Json(json!({"ok": false, "error": m})));
    let _g = match op(&s, "import") {
        Ok(g) => g,
        Err(e) => return fail(StatusCode::CONFLICT, e.to_string()),
    };
    let name = format!("import-{}.zip", chrono::Local::now().format("%Y%m%d-%H%M%S"));
    let dir = s.data.join("backups");
    let part = dir.join(format!("{name}.part"));
    let res: Result<(), String> = async {
        let mut f = tokio::fs::File::create(&part).await.map_err(|e| e.to_string())?;
        let mut st = body.into_data_stream();
        while let Some(c) = st.next().await {
            let c = c.map_err(|e| format!("Přenos souboru selhal: {e}"))?;
            f.write_all(&c).await.map_err(|e| e.to_string())?;
        }
        f.flush().await.map_err(|e| e.to_string())?;
        Ok(())
    }
    .await;
    if let Err(e) = res {
        let _ = tokio::fs::remove_file(&part).await;
        return fail(StatusCode::BAD_REQUEST, e);
    }
    let p2 = part.clone();
    let verified = match tokio::task::spawn_blocking(move || AppState::verify_world_zip(&p2)).await {
        Ok(r) => r.map_err(|e| e.to_string()),
        Err(e) => Err(e.to_string()),
    };
    if let Err(e) = verified {
        let _ = tokio::fs::remove_file(&part).await;
        return fail(StatusCode::BAD_REQUEST, e);
    }
    if let Err(e) = tokio::fs::rename(&part, dir.join(&name)).await {
        let _ = tokio::fs::remove_file(&part).await;
        return fail(StatusCode::INTERNAL_SERVER_ERROR, e.to_string());
    }
    match s.restore(&name).await {
        Ok(_) => (StatusCode::OK, Json(json!({"ok": true}))),
        Err(e) => fail(StatusCode::BAD_REQUEST, e.to_string()),
    }
}

fn admin_router(s: S) -> Router {
    Router::new()
        .route("/state", get(admin_state))
        .route("/hw", get(admin_hw))
        .route("/act/:a", post(admin_action))
        .route("/log/:w", get(admin_log))
        .route("/export", get(admin_export))
        .route("/export/token", post(admin_export_token))
        .route("/map", get(api_map))
        .route("/live", get(api_live_admin))
        .route("/items", get(api_items))
        .route("/icon/:file", get(api_icon))
        .route("/import", post(admin_import).layer(axum::extract::DefaultBodyLimit::max(4usize << 30)))
        .route("/metrics", get(api_metrics))
        .route("/qr", get(api_qr))
        .with_state(s)
}

/// Ochrana administrace: jen Host 127.0.0.1/localhost (DNS rebinding) a u POST vlastní hlavička
/// (cizí web ji bez povolení CORS poslat nemůže, tím je zablokováno CSRF).
async fn guard(req: Request, next: Next) -> Response {
    let ap = admin_port();
    let h = req.headers();
    let host_ok = h
        .get(header::HOST)
        .and_then(|v| v.to_str().ok())
        .map(|v| v == format!("127.0.0.1:{ap}") || v == format!("localhost:{ap}"))
        .unwrap_or(false);
    let origin_ok = h
        .get(header::ORIGIN)
        .and_then(|v| v.to_str().ok())
        .map(|o| o == format!("http://127.0.0.1:{ap}") || o == format!("http://localhost:{ap}"))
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

/// Počká nejvýš 10 s na volné místo, jinak 503.
async fn limit_mw(State(sem): State<Arc<tokio::sync::Semaphore>>, req: Request, next: Next) -> Response {
    match tokio::time::timeout(std::time::Duration::from_secs(10), sem.acquire_owned()).await {
        Ok(Ok(_permit)) => next.run(req).await,
        _ => (StatusCode::SERVICE_UNAVAILABLE, "server je přetížený").into_response(),
    }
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
        match tokio::net::TcpListener::bind(("127.0.0.1", admin_port())).await {
            Ok(l) => { axum::serve(l, admin).await.ok(); }
            Err(e) => {
                eprintln!("Port administrace {} nelze otevřít: {e}", admin_port());
                std::process::exit(1);
            }
        }
    });

    // Omezení souběžných požadavků na veřejných portech (ochrana paměti při stovkách spojení)
    let limiter = Arc::new(tokio::sync::Semaphore::new(512));

    // HTTP: přesměrování na HTTPS a stažení certifikátu
    let s_http = s.clone();
    let limiter_http = limiter.clone();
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
            .fallback(move |State(st): State<S>, headers: axum::http::HeaderMap, uri: Uri| async move {
                // Host jen ze známých adres (jinak open redirect přes podvrženou hlavičku Host)
                let known: Vec<String> = st.ips.read().unwrap().iter().map(|i| i.ip.clone()).collect();
                let host = redirect_host(headers.get(header::HOST).and_then(|h| h.to_str().ok()).unwrap_or(""), &known, &st.lan_ip());
                Redirect::temporary(&format!("https://{host}:{https_port}{}", uri.path()))
            })
            .layer(middleware::from_fn_with_state(limiter_http, limit_mw))
            .with_state(s_http.clone());
        match tokio::net::TcpListener::bind(("0.0.0.0", st.http_port)).await {
            Ok(l) => { axum::serve(l, app).await.ok(); }
            Err(e) => s_http.event(format!("HTTP port {} nelze otevřít: {e}", st.http_port)),
        }
    });

    // HTTPS: portál a hra (COOP/COEP kvůli SharedArrayBuffer)
    let cfg = match axum_server::tls_rustls::RustlsConfig::from_pem_file(d.join("server.crt"), d.join("server.key")).await {
        Ok(c) => c,
        Err(e) => {
            s.event(format!("TLS certifikát nelze načíst: {e}"));
            return;
        }
    };
    *s.tls.lock().await = Some(cfg.clone());
    let app = public_router(s.clone())
        .layer(middleware::from_fn_with_state(limiter.clone(), limit_mw))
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
