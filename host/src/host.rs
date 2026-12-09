//! Stav aplikace, nastavení, certifikáty, dohled nad procesy, zálohy, metriky.

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::{Duration, Instant, SystemTime};

pub const ADMIN_PORT: u16 = 8099;
/// Port k ověřovacím instancím: KC_ADMIN_PORT přepíše výchozí port administrace (jen 1024-65535).
pub fn admin_port() -> u16 {
    std::env::var("KC_ADMIN_PORT").ok().and_then(|v| v.parse::<u16>().ok()).filter(|p| *p >= 1024).unwrap_or(ADMIN_PORT)
}
/// Maximální velikost fronty příkazů (když ji mod nestíhá číst, další příkazy odmítáme).
const QUEUE_MAX_BYTES: u64 = 1 << 20;
/// Maximální délka jednoho příkazu (řádku) ve frontě.
const CMD_MAX_BYTES: usize = 64 * 1024;
/// Jak dlouho se čeká na výsledek příkazu od modu.
const CMD_WAIT: Duration = Duration::from_millis(6000);
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(default)]
pub struct Settings {
    pub server_name: String,
    pub motd: String,
    pub world_name: String,
    pub seed: String,
    pub world_size: u32,
    pub difficulty: String,
    pub creative: bool,
    pub pvp: bool,
    pub mobs: bool,
    pub max_players: u32,
    pub profile: String,
    pub view_distance: u32,
    pub registration_open: bool,
    pub registration_code: String,
    pub backup_minutes: u32,
    pub backup_keep: u32,
    pub https_port: u16,
    pub http_port: u16,
    pub game_port: u16,
    pub rotate_secs: u32,
    pub announcement: String,
    pub setup_done: bool,
    pub language: String,
    pub admin_name: String,
    pub admin_display: String,
    pub whitelist: bool,
    pub time_speed: u32,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            server_name: "KomenskyCraft".into(),
            motd: "Vítejte v Komenského kraji!".into(),
            world_name: "Komenského kraj".into(),
            seed: String::new(),
            world_size: 4000,
            difficulty: "normal".into(),
            creative: false,
            pvp: false,
            mobs: true,
            max_players: 30,
            profile: "balanced".into(),
            view_distance: 10,
            registration_open: true,
            registration_code: String::new(),
            backup_minutes: 30,
            backup_keep: 8,
            https_port: 8443,
            http_port: 8080,
            game_port: 30000,
            rotate_secs: 20,
            announcement: String::new(),
            setup_done: false,
            language: "cs".into(),
            admin_name: "ucitel".into(),
            admin_display: "Učitel".into(),
            whitelist: false,
            time_speed: 72,
        }
    }
}

/// Odstraní řídicí znaky (hlavně \r a \n, které by v server.conf vložily cizí řádek) a ořízne délku.
pub fn sanitize_conf_value(v: &str, max_chars: usize) -> String {
    v.chars().filter(|c| !c.is_control()).take(max_chars).collect::<String>().trim().to_string()
}

impl Settings {
    /// Ověří a upraví nastavení z administrace. Chybné hodnoty, které nejdou rozumně opravit, vrací jako chybu.
    pub fn validate(&mut self) -> Result<(), String> {
        self.server_name = sanitize_conf_value(&self.server_name, 64);
        self.motd = sanitize_conf_value(&self.motd, 200);
        self.seed = sanitize_conf_value(&self.seed, 64);
        self.world_name = sanitize_conf_value(&self.world_name, 64);
        self.announcement = self.announcement.chars().filter(|c| !c.is_control() || *c == '\n').take(500).collect();
        self.registration_code = sanitize_conf_value(&self.registration_code, 64);
        self.admin_name = sanitize_conf_value(&self.admin_name, 32);
        self.admin_display = sanitize_conf_value(&self.admin_display, 32);
        if self.server_name.is_empty() {
            self.server_name = "KomenskyCraft".into();
        }
        if !["peaceful", "easy", "normal", "hard"].contains(&self.difficulty.as_str()) {
            return Err("Neplatná obtížnost".into());
        }
        if !["weak", "balanced", "strong", "p60"].contains(&self.profile.as_str()) {
            return Err("Neplatný profil počítače".into());
        }
        if !(1..=500).contains(&self.max_players) {
            return Err("Maximum hráčů musí být 1 až 500".into());
        }
        let ports = [("HTTPS", self.https_port), ("HTTP", self.http_port), ("herní", self.game_port)];
        for (n, p) in ports {
            if p < 1024 {
                return Err(format!("Port {n} musí být 1024 až 65535"));
            }
            if p == admin_port() || p == 7778 {
                return Err(format!("Port {n} ({p}) je vyhrazený pro jinou část aplikace"));
            }
        }
        if self.https_port == self.http_port || self.https_port == self.game_port || self.http_port == self.game_port {
            return Err("Porty HTTPS, HTTP a herní musí být různé".into());
        }
        self.view_distance = self.view_distance.clamp(4, 16);
        self.world_size = self.world_size.clamp(1000, 31000);
        self.backup_minutes = self.backup_minutes.min(7 * 24 * 60);
        self.backup_keep = self.backup_keep.clamp(1, 200);
        self.rotate_secs = self.rotate_secs.clamp(3, 3600);
        self.time_speed = self.time_speed.min(1000);
        Ok(())
    }
}

/// Zvolená IP musí být platná IPv4 adresa z aktuálně zjištěných rozhraní (nebo loopback). Prázdná hodnota = automatická volba.
pub fn validate_select_ip(ip: &str, known: &[String]) -> Result<Option<String>, &'static str> {
    let ip = ip.trim();
    if ip.is_empty() {
        return Ok(None);
    }
    let parsed: std::net::Ipv4Addr = ip.parse().map_err(|_| "Neplatná IP adresa")?;
    let canon = parsed.to_string();
    if parsed.is_loopback() || known.iter().any(|k| *k == canon) {
        Ok(Some(canon))
    } else {
        Err("Tato adresa nepatří žádnému síťovému rozhraní tohoto počítače")
    }
}

/// Název ikony z URL: jen [A-Za-z0-9_.-], přípona .png, žádné "..", rozumná délka.
pub fn valid_icon_name(n: &str) -> bool {
    n.len() >= 5
        && n.len() <= 128
        && n.ends_with(".png")
        && !n.contains("..")
        && !n.starts_with('.')
        && n.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'.' || b == b'-')
}

/// Výsledek příkazu zapsaný modem do kc/cmd_result.json.
#[derive(Debug, PartialEq, Clone)]
pub struct CmdResult {
    pub ok: bool,
    pub msg: String,
}

pub fn parse_cmd_result(txt: &str, id: &str) -> Option<CmdResult> {
    let v: serde_json::Value = serde_json::from_str(txt).ok()?;
    let r = v.get(id)?;
    Some(CmdResult { ok: r["ok"].as_bool().unwrap_or(false), msg: r["msg"].as_str().unwrap_or("").to_string() })
}

/// Posledních `max_lines` řádků z bloku bajtů; je-li blok oříznutý zepředu, první (neúplný) řádek se zahodí.
pub fn tail_lines(bytes: &[u8], max_lines: usize, truncated_start: bool) -> String {
    let txt = String::from_utf8_lossy(bytes);
    let mut lines: Vec<&str> = txt.lines().collect();
    if truncated_start && !lines.is_empty() {
        lines.remove(0);
    }
    let from = lines.len().saturating_sub(max_lines);
    lines[from..].join("\n")
}

/// Host pro přesměrování HTTP -> HTTPS: jen známé IP, localhost nebo komenskycraft.local, jinak záložní adresa.
pub fn redirect_host(host_header: &str, known: &[String], fallback: &str) -> String {
    let h = host_header.rsplit_once(':').filter(|(_, p)| p.bytes().all(|b| b.is_ascii_digit())).map(|(h, _)| h).unwrap_or(host_header);
    let h = h.trim().to_ascii_lowercase();
    if h == "localhost" || h == "komenskycraft.local" || h == "127.0.0.1" || known.iter().any(|k| *k == h) {
        h
    } else {
        fallback.to_string()
    }
}

/// Zda ZIP vypadá jako záloha světa (world.mt a map.sqlite v kořeni).
pub fn zip_names_ok<'a>(names: impl Iterator<Item = &'a str>) -> bool {
    let (mut mt, mut db) = (false, false);
    for n in names {
        let n = n.trim_start_matches("./");
        mt |= n == "world.mt";
        db |= n == "map.sqlite";
    }
    mt && db
}

/// Sloučí existující kc/config.json (hodnoty měněné za běhu modem) s hodnotami z hostitele.
/// Hostitel vlastní registraci; ostatní živé hodnoty se zachovají, pvp se doplní jen když chybí.
pub fn merge_config(existing: serde_json::Value, s: &Settings) -> serde_json::Value {
    let mut v = if existing.is_object() { existing } else { serde_json::json!({}) };
    v["registration_code"] = serde_json::json!(s.registration_code);
    v["registration_open"] = serde_json::json!(s.registration_open);
    if v.get("pvp").is_none() {
        v["pvp"] = serde_json::json!(s.pvp);
    }
    v
}

/// Zámek dlouhých operací (start/stop/restart/restore/záloha/reset). Druhá souběžná operace dostane None.
#[derive(Default)]
pub struct OpLock {
    cur: Arc<Mutex<Option<String>>>,
}

pub struct OpGuard {
    cur: Arc<Mutex<Option<String>>>,
}

impl Drop for OpGuard {
    fn drop(&mut self) {
        *self.cur.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }
}

impl OpLock {
    pub fn try_acquire(&self, name: &str) -> Option<OpGuard> {
        let mut g = self.cur.lock().unwrap_or_else(|e| e.into_inner());
        if g.is_some() {
            return None;
        }
        *g = Some(name.to_string());
        Some(OpGuard { cur: self.cur.clone() })
    }
    pub fn current(&self) -> Option<String> {
        self.cur.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }
}

/// Chyba "probíhá jiná operace" (HTTP 409).
#[derive(Debug)]
pub struct Busy(pub String);
impl std::fmt::Display for Busy {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Probíhá jiná operace ({})", self.0)
    }
}
impl std::error::Error for Busy {}

struct BusyGuard(Arc<AtomicUsize>);
impl Drop for BusyGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

#[derive(Serialize, Clone, Debug)]
pub struct IpInfo {
    pub ip: String,
    pub name: String,
    pub virtual_adapter: bool,
}

#[derive(Serialize, Clone, Default, Debug)]
pub struct Sample {
    pub t: i64,
    pub cpu: f32,
    pub mem_used: u64,
    pub mem_total: u64,
    pub net_rx: u64,
    pub net_tx: u64,
    pub srv_cpu: f32,
    pub srv_mem: u64,
    pub players: u32,
    pub lag_ms: f32,
    pub disk_free: u64,
}

pub struct AppState {
    pub home: PathBuf,
    pub runtime: PathBuf,
    pub data: PathBuf,
    pub settings: RwLock<Settings>,
    pub ips: RwLock<Vec<IpInfo>>,
    pub selected_ip: RwLock<Option<String>>,
    pub desired_running: Mutex<bool>,
    pub luanti: tokio::sync::Mutex<Option<tokio::process::Child>>,
    pub proxy: tokio::sync::Mutex<Option<tokio::process::Child>>,
    pub started_at: Mutex<Option<Instant>>,
    pub crashes: Mutex<u32>,
    pub last_event: Mutex<String>,
    pub metrics: Mutex<VecDeque<Sample>>,
    pub last_backup: Mutex<Option<String>>,
    pub tls: tokio::sync::Mutex<Option<axum_server::tls_rustls::RustlsConfig>>,
    pub op_lock: OpLock,
    queue_lock: Mutex<()>,
    cmd_busy: Arc<AtomicUsize>,
    cmd_seq: AtomicU64,
    json_cache: Mutex<HashMap<&'static str, serde_json::Value>>,
    items_cache: Mutex<Option<(SystemTime, u64, Arc<Vec<u8>>)>>,
    pub export_tokens: Mutex<Vec<(String, Instant)>>,
}

impl AppState {
    pub fn new() -> Arc<Self> {
        let exe_dir = std::env::current_exe().ok().and_then(|p| p.parent().map(|p| p.to_path_buf())).unwrap_or_else(|| PathBuf::from("."));
        // Domov: KC_HOME > složka s EXE, pokud je tam runtime (přenosný ZIP) > %LOCALAPPDATA%\KomenskyCraft (jediný EXE) > složka s EXE
        let home = if let Ok(h) = std::env::var("KC_HOME") {
            PathBuf::from(h)
        } else if exe_dir.join("runtime/luanti").exists() || !crate::bundle::has_payload() {
            exe_dir
        } else {
            std::env::var("LOCALAPPDATA").map(|l| PathBuf::from(l).join("KomenskyCraft")).unwrap_or(exe_dir)
        };
        let _ = std::fs::create_dir_all(&home);
        let runtime = home.join("runtime");
        let data = home.join("data");
        let _ = std::fs::create_dir_all(data.join("logs"));
        let _ = std::fs::create_dir_all(data.join("backups"));
        let settings = std::fs::read_to_string(data.join("config.json"))
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        Arc::new(Self {
            home,
            runtime,
            data,
            settings: RwLock::new(settings),
            ips: RwLock::new(vec![]),
            selected_ip: RwLock::new(None),
            desired_running: Mutex::new(false),
            luanti: tokio::sync::Mutex::new(None),
            proxy: tokio::sync::Mutex::new(None),
            started_at: Mutex::new(None),
            crashes: Mutex::new(0),
            last_event: Mutex::new(String::new()),
            metrics: Mutex::new(VecDeque::new()),
            last_backup: Mutex::new(None),
            tls: tokio::sync::Mutex::new(None),
            op_lock: OpLock::default(),
            queue_lock: Mutex::new(()),
            cmd_busy: Arc::new(AtomicUsize::new(0)),
            cmd_seq: AtomicU64::new(0),
            json_cache: Mutex::new(HashMap::new()),
            items_cache: Mutex::new(None),
            export_tokens: Mutex::new(Vec::new()),
        })
    }

    pub fn event(&self, msg: impl Into<String>) {
        let m = msg.into();
        let line = format!("{} {}\n", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"), m);
        let _ = std::fs::OpenOptions::new().create(true).append(true).open(self.data.join("logs/host.log")).and_then(|mut f| {
            use std::io::Write;
            f.write_all(line.as_bytes())
        });
        *self.last_event.lock().unwrap() = m;
    }

    pub fn save_settings(&self) {
        let s = self.settings.read().unwrap().clone();
        let tmp = self.data.join("config.json.tmp");
        let r = std::fs::write(&tmp, serde_json::to_string_pretty(&s).unwrap_or_default()).and_then(|_| std::fs::rename(&tmp, self.data.join("config.json")));
        if let Err(e) = r {
            self.event(format!("Nastavení se nepodařilo uložit: {e}"));
        }
    }

    /// Po změně nastavení: hodnoty, které admin změnil, přebijí živé hodnoty uložené modem v kc/config.json.
    pub fn apply_settings_change(&self, old: &Settings, new: &Settings) {
        let p = self.world_dir().join("kc/config.json");
        let Ok(txt) = std::fs::read_to_string(&p) else { return };
        let Ok(mut v) = serde_json::from_str::<serde_json::Value>(&txt) else { return };
        let Some(o) = v.as_object_mut() else { return };
        if old.mobs != new.mobs {
            o.remove("mobs");
        }
        if old.difficulty != new.difficulty {
            o.remove("difficulty");
        }
        if old.time_speed != new.time_speed {
            o.remove("time_speed");
        }
        if old.pvp != new.pvp {
            o.insert("pvp".into(), serde_json::json!(new.pvp));
        }
        o.insert("registration_code".into(), serde_json::json!(new.registration_code));
        o.insert("registration_open".into(), serde_json::json!(new.registration_open));
        let _ = write_atomic(&p, v.to_string().as_bytes());
    }

    pub fn world_dir(&self) -> PathBuf {
        self.data.join("world")
    }

    pub fn stats_path(&self) -> PathBuf {
        self.world_dir().join("kc/stats.json")
    }

    pub fn lan_ip(&self) -> String {
        if let Some(ip) = self.selected_ip.read().unwrap().clone() {
            return ip;
        }
        self.ips.read().unwrap().first().map(|i| i.ip.clone()).unwrap_or_else(|| "127.0.0.1".into())
    }

    // ------------------------------------------------------------------ síť
    pub fn detect_ips() -> Vec<IpInfo> {
        let mut v: Vec<IpInfo> = if_addrs::get_if_addrs()
            .unwrap_or_default()
            .into_iter()
            .filter_map(|i| match i.ip() {
                IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_link_local() => {
                    let n = i.name.to_lowercase();
                    let virt = ["vethernet", "vmware", "virtualbox", "vbox", "wsl", "hyper-v", "docker", "loopback", "tailscale", "zerotier", "default switch", "vpn"]
                        .iter()
                        .any(|k| n.contains(k));
                    Some(IpInfo { ip: ip.to_string(), name: i.name, virtual_adapter: virt })
                }
                _ => None,
            })
            .collect();
        v.sort_by_key(|i| (i.virtual_adapter, !i.ip.starts_with("192.168.")));
        v
    }

    // ------------------------------------------------------------------ certifikáty
    /// Vytvoří (jednou) lokální certifikační autoritu a certifikát serveru pro aktuální IP.
    pub fn ensure_certs(&self) -> anyhow::Result<bool> {
        use rcgen::*;
        let dir = self.data.join("certs");
        std::fs::create_dir_all(&dir)?;
        let ca_key_path = dir.join("ca.key");
        let ca_crt_path = dir.join("ca.crt");
        let ca_key = if ca_key_path.exists() {
            KeyPair::from_pem(&std::fs::read_to_string(&ca_key_path)?)?
        } else {
            let k = KeyPair::generate()?;
            std::fs::write(&ca_key_path, k.serialize_pem())?;
            k
        };
        let mut ca_params = CertificateParams::new(vec![])?;
        ca_params.distinguished_name.push(DnType::CommonName, "KomenskyCraft Local CA");
        ca_params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        ca_params.key_usages = vec![KeyUsagePurpose::KeyCertSign, KeyUsagePurpose::CrlSign];
        ca_params.not_before = rcgen::date_time_ymd(2024, 1, 1);
        ca_params.not_after = rcgen::date_time_ymd(2044, 1, 1);
        let ca_cert = ca_params.self_signed(&ca_key)?;
        if !ca_crt_path.exists() {
            std::fs::write(&ca_crt_path, ca_cert.pem())?;
        }
        // Certifikát serveru: všechny IPv4 + localhost.
        let mut ips: Vec<String> = self.ips.read().unwrap().iter().map(|i| i.ip.clone()).collect();
        ips.sort();
        let ips_file = dir.join("ips.txt");
        let want = ips.join(",");
        let changed = std::fs::read_to_string(&ips_file).map(|s| s != want).unwrap_or(true) || !dir.join("server.crt").exists();
        if changed {
            let mut p = CertificateParams::new(vec![])?;
            p.distinguished_name.push(DnType::CommonName, "KomenskyCraft");
            let mut sans = vec![SanType::DnsName("localhost".try_into()?), SanType::DnsName("komenskycraft.local".try_into()?), SanType::IpAddress("127.0.0.1".parse()?)];
            for ip in &ips {
                if let Ok(a) = ip.parse() {
                    sans.push(SanType::IpAddress(a));
                }
            }
            p.subject_alt_names = sans;
            p.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
            p.not_before = rcgen::date_time_ymd(2024, 1, 1);
            p.not_after = rcgen::date_time_ymd(2034, 1, 1);
            let key = KeyPair::generate()?;
            let cert = p.signed_by(&key, &ca_cert, &ca_key)?;
            std::fs::write(dir.join("server.crt"), format!("{}{}", cert.pem(), ca_cert.pem()))?;
            std::fs::write(dir.join("server.key"), key.serialize_pem())?;
            std::fs::write(&ips_file, want)?;
        }
        Ok(changed)
    }

    // ------------------------------------------------------------------ svět a server
    fn write_server_conf(&self) {
        let s = self.settings.read().unwrap().clone();
        // Profil "p60" (60 hráčů do 4 GB RAM celého balíku) se použije i automaticky od 45 hráčů.
        let p60 = s.profile == "p60" || s.max_players >= 45;
        let (send_dist, step) = match s.profile.as_str() {
            "weak" => (6, 0.12),
            "strong" => (12, 0.09),
            _ => (8, 0.1),
        };
        let view = s.view_distance.clamp(4, 16).min(if s.profile == "weak" || p60 { 8 } else { 16 });
        let mut c = String::new();
        let mut kv = |k: &str, v: String| c.push_str(&format!("{k} = {v}\n"));
        kv("port", s.game_port.to_string());
        kv("bind_address", "0.0.0.0".into());
        kv("server_announce", "false".into());
        kv("server_name", sanitize_conf_value(&s.server_name, 64));
        kv("motd", sanitize_conf_value(&s.motd, 200));
        kv("max_users", s.max_players.to_string());
        kv("creative_mode", s.creative.to_string());
        kv("enable_damage", "true".into());
        kv("enable_pvp", "true".into()); // PvP řídí mod kc_games (hry, týmy, nastavení survival PvP)
        kv("mobs_spawn", s.mobs.to_string());
        kv("mcl_difficulty", match s.difficulty.as_str() { "peaceful" => "0", "easy" => "1", "hard" => "3", _ => "2" }.into());
        kv("default_privs", "interact,shout,home".into());
        kv("mapgen_limit", s.world_size.clamp(2500, 31000).to_string()); // lobby a arény leží kolem x,z=1500..2100
        if !s.seed.trim().is_empty() {
            kv("fixed_map_seed", sanitize_conf_value(&s.seed, 64));
        }
        kv("time_speed", s.time_speed.to_string());
        kv("max_block_send_distance", view.min(send_dist.max(view)).to_string());
        kv("dedicated_server_step", step.to_string());
        let (gen_dist, emerge) = match s.profile.as_str() { "weak" => (4, 1), "strong" => (8, 4), _ => (5, 2) };
        kv("max_block_generate_distance", gen_dist.to_string());
        kv("num_emerge_threads", emerge.to_string());
        // Zátěž hlavního vlákna: limity mobů, částic a aktivního dosahu podle profilu
        let (cap_total, cap_player, active, rain) = match s.profile.as_str() {
            "weak" => (80, 20, 24, 150),
            "strong" => (300, 60, 48, 400),
            _ => (140, 30, 32, 250),
        };
        kv("mcl_mob_cap_total", cap_total.to_string());
        kv("mcl_mob_cap_hostile", (cap_total * 6 / 10).to_string());
        kv("mcl_mob_cap_non_hostile", (cap_total * 6 / 10).to_string());
        kv("mcl_mob_cap_player", cap_player.to_string());
        kv("mcl_mob_active_range", active.to_string());
        kv("mcl_weather_rain_particles", rain.to_string());
        kv("mcl_weather_thunder_particles", (rain * 2).to_string());
        kv("mcl_weather_snow_particles", (rain / 2).to_string());
        kv("max_objects_per_block", "48".into());
        kv("active_block_range", match s.profile.as_str() { "weak" => "2", "strong" => "3", _ => "2" }.into());
        kv("emergequeue_limit_total", "512".into());
        kv("emergequeue_limit_diskonly", "128".into());
        kv("server_unload_unused_data_timeout", "120".into());
        kv("server_map_save_interval", "30".into());
        kv("max_packets_per_iteration", "2048".into());
        kv("enable_ipv6", "false".into());
        kv("disallow_empty_password", "true".into());
        kv("csm_restriction_flags", "62".into());
        kv("deprecated_lua_api_handling", "log".into());
        if p60 {
            // Omezení paměti a zátěže pro ~60 současných hráčů (Luanti + proxy + hostitel do 4 GB RAM).
            for (k, v) in [
                ("max_block_send_distance", "8"),
                ("block_send_optimize_distance", "4"),
                ("active_block_range", "2"),
                ("active_object_send_range_blocks", "3"),
                ("max_block_generate_distance", "4"),
                ("num_emerge_threads", "2"),
                ("emergequeue_limit_total", "256"),
                ("emergequeue_limit_diskonly", "64"),
                ("emergequeue_limit_generate", "64"),
                ("server_unload_unused_data_timeout", "45"),
                ("max_clearobjects_extra_loaded_blocks", "1024"),
                ("server_map_save_interval", "20"),
                ("sqlite_synchronous", "1"),
                ("max_objects_per_block", "40"),
                ("liquid_loop_max", "2000"),
                ("liquid_queue_purge_time", "30"),
                ("max_simultaneous_block_sends_per_client", "12"),
                ("map_compression_level_net", "1"),
                ("map_compression_level_disk", "3"),
                ("mcl_mob_cap_total", "100"),
                ("mcl_mob_cap_hostile", "60"),
                ("mcl_mob_cap_non_hostile", "60"),
                ("mcl_mob_cap_player", "12"),
                ("mcl_mob_active_range", "24"),
                ("mcl_weather_rain_particles", "100"),
                ("mcl_weather_thunder_particles", "200"),
                ("mcl_weather_snow_particles", "50"),
            ] {
                let line = format!("{k} = {v}
");
                // pozdější hodnota v souboru přepíše dřívější; přidáme na konec
                c.push_str(&line);
            }
        }
        if let Err(e) = write_atomic(&self.data.join("server.conf"), c.as_bytes()) {
            self.event(format!("server.conf se nepodařilo zapsat: {e}"));
        }
    }

    pub fn ensure_world(&self) -> anyhow::Result<()> {
        let w = self.world_dir();
        std::fs::create_dir_all(w.join("worldmods"))?;
        if !w.join("world.mt").exists() {
            std::fs::write(
                w.join("world.mt"),
                "gameid = voxelibre\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nworld_name = KomenskyCraft\n",
            )?;
        }
        // Mody KomenskyCraft (kc_core, kc_games, …) se při každém startu obnoví z dodané verze.
        let mods_src = self.runtime.join("mods");
        if let Ok(rd) = std::fs::read_dir(&mods_src) {
            for e in rd.flatten() {
                if e.path().is_dir() {
                    let dst = w.join("worldmods").join(e.file_name());
                    let _ = std::fs::remove_dir_all(&dst);
                    copy_dir(&e.path(), &dst)?;
                }
            }
        }
        std::fs::create_dir_all(w.join("kc"))?;
        let s = self.settings.read().unwrap().clone();
        let existing = std::fs::read_to_string(w.join("kc/config.json")).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(serde_json::Value::Null);
        write_atomic(&w.join("kc/config.json"), merge_config(existing, &s).to_string().as_bytes())?;
        let _ = std::fs::remove_file(w.join("kc/stop.flag"));
        Ok(())
    }

    fn hide(cmd: &mut tokio::process::Command) {
        #[cfg(windows)]
        {
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let _ = cmd;
    }

    pub async fn start_all(self: &Arc<Self>) -> anyhow::Result<()> {
        self.ensure_world()?;
        self.write_server_conf();
        self.ensure_certs()?;
        // příznak nastavíme až po přípravě, aby dohled nespouštěl server s rozpracovanou konfigurací
        *self.desired_running.lock().unwrap() = true;
        if let Err(e) = async {
            self.start_luanti().await?;
            self.start_proxy().await
        }
        .await
        {
            *self.desired_running.lock().unwrap() = false;
            return Err(e);
        }
        *self.started_at.lock().unwrap() = Some(Instant::now());
        self.event("Server spuštěn");
        Ok(())
    }

    async fn start_luanti(&self) -> anyhow::Result<()> {
        let mut g = self.luanti.lock().await;
        if let Some(c) = g.as_mut() {
            if c.try_wait()?.is_none() {
                return Ok(());
            }
        }
        let exe = self.runtime.join("luanti/bin/luanti.exe");
        anyhow::ensure!(exe.exists(), "Chybí {}", exe.display());
        for f in ["kc/stop.flag", "kc/cmd.queue.proc", "kc/cmd.queue"] {
            let _ = std::fs::remove_file(self.world_dir().join(f));
        }
        let mut cmd = tokio::process::Command::new(exe);
        cmd.current_dir(self.runtime.join("luanti/bin"))
            .args(["--server", "--config"])
            .arg(self.data.join("server.conf"))
            .arg("--world")
            .arg(self.world_dir())
            .args(["--gameid", "voxelibre", "--logfile"])
            .arg(self.data.join("logs/luanti.log"))
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .stdin(std::process::Stdio::null());
        Self::hide(&mut cmd);
        *g = Some(cmd.spawn()?);
        Ok(())
    }

    async fn start_proxy(&self) -> anyhow::Result<()> {
        let mut g = self.proxy.lock().await;
        if let Some(c) = g.as_mut() {
            if c.try_wait()?.is_none() {
                return Ok(());
            }
        }
        let exe = self.runtime.join("lwproxy.exe");
        anyhow::ensure!(exe.exists(), "Chybí {}", exe.display());
        let certs = self.data.join("certs");
        let toml = format!(
            "[[serve]]
protocol = \"wss\"\nbind_address = \"0.0.0.0:7778\"\ntls_cert = \"{}\"\ntls_key = \"{}\"\n\n[invite]\n\n[http_proxy]\nallowed_hosts = []\n",
            certs.join("server.crt").to_string_lossy().replace('\\', "/"),
            certs.join("server.key").to_string_lossy().replace('\\', "/"),
        );
        let cfg = self.data.join("proxy.toml");
        std::fs::write(&cfg, toml)?;
        let port = self.settings.read().unwrap().game_port;
        let mut allow: Vec<String> = self.ips.read().unwrap().iter().map(|i| format!("{}:{}", i.ip, port)).collect();
        allow.push(format!("127.0.0.1:{port}"));
        let mut cmd = tokio::process::Command::new(exe);
        cmd.arg("--config")
            .arg(&cfg)
            .env("LWPROXY_ALLOW", allow.join(","))
            .env("RUST_LOG", "warn")
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .stdin(std::process::Stdio::null());
        Self::hide(&mut cmd);
        *g = Some(cmd.spawn()?);
        Ok(())
    }

    /// Požádá mod o bezpečné vypnutí (uloží svět); po 25 s proces ukončí násilím.
    pub async fn stop_luanti(&self) {
        let flag = self.world_dir().join("kc/stop.flag");
        let mut g = self.luanti.lock().await;
        if let Some(child) = g.as_mut() {
            let _ = std::fs::write(&flag, "1");
            for _ in 0..50 {
                if matches!(child.try_wait(), Ok(Some(_))) {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(500)).await;
            }
            if matches!(child.try_wait(), Ok(None)) {
                let _ = child.kill().await;
                self.event("Server nereagoval a byl ukončen násilně");
            }
        }
        *g = None;
        let _ = std::fs::remove_file(&flag);
    }

    pub async fn stop_all(&self) {
        *self.desired_running.lock().unwrap() = false;
        self.stop_luanti().await;
        if let Some(c) = self.proxy.lock().await.as_mut() {
            let _ = c.kill().await;
        }
        *self.proxy.lock().await = None;
        *self.started_at.lock().unwrap() = None;
        self.event("Server zastaven");
    }

    pub async fn restart(self: &Arc<Self>) -> anyhow::Result<()> {
        self.stop_all().await;
        self.start_all().await
    }

    pub async fn shutdown_all(&self) {
        self.stop_all().await;
    }

    pub async fn luanti_pid(&self) -> Option<u32> {
        self.luanti.try_lock().ok().and_then(|g| g.as_ref().and_then(|c| c.id()))
    }

    pub async fn is_running(&self) -> bool {
        // Při startu/zastavování drží zámek jiná operace; tam se nečeká (stop trvá až 25 s) a považujeme server za běžící.
        match self.luanti.try_lock() {
            Ok(mut g) => g.as_mut().map(|c| matches!(c.try_wait(), Ok(None))).unwrap_or(false),
            Err(_) => true,
        }
    }

    // ------------------------------------------------------------------ příkazy do modu
    /// Zapíše příkaz do fronty (celý řádek jedním write_all pod zámkem). Vrací id příkazu.
    pub fn queue_cmd(&self, mut v: serde_json::Value) -> Result<String, String> {
        use std::io::Write;
        let cmd_ok = v.get("cmd").and_then(|c| c.as_str()).map(|c| !c.is_empty() && c.len() <= 64).unwrap_or(false);
        if !cmd_ok {
            return Err("Chybí název příkazu".into());
        }
        let running = match self.luanti.try_lock() {
            Ok(mut g) => g.as_mut().map(|c| matches!(c.try_wait(), Ok(None))).unwrap_or(false),
            Err(_) => true,
        };
        if !running {
            return Err("Server neběží, příkaz se neprovedl".into());
        }
        let id = match v.get("id").and_then(|i| i.as_str()) {
            Some(i) if !i.is_empty() && i.len() <= 64 && i.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-') => i.to_string(),
            _ => format!("c{}-{}", chrono::Local::now().timestamp_millis(), self.cmd_seq.fetch_add(1, Ordering::SeqCst)),
        };
        v["id"] = serde_json::json!(id);
        let mut line = v.to_string();
        line.push('\n');
        if line.len() > CMD_MAX_BYTES {
            return Err("Příkaz je příliš dlouhý".into());
        }
        let _g = self.queue_lock.lock().unwrap_or_else(|e| e.into_inner());
        let p = self.world_dir().join("kc/cmd.queue");
        if std::fs::metadata(&p).map(|m| m.len() > QUEUE_MAX_BYTES).unwrap_or(false) {
            return Err("Fronta příkazů je plná, server je nestíhá zpracovat".into());
        }
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(&p).map_err(|e| format!("Fronta příkazů: {e}"))?;
        f.write_all(line.as_bytes()).map_err(|e| format!("Fronta příkazů: {e}"))?;
        Ok(id)
    }

    pub fn cmd_busy(&self) -> bool {
        self.cmd_busy.load(Ordering::SeqCst) > 0
    }

    /// Pošle příkaz a čeká max 2,5 s na výsledek v kc/cmd_result.json.
    pub async fn run_cmd(&self, v: serde_json::Value) -> Result<serde_json::Value, String> {
        let id = self.queue_cmd(v)?;
        self.cmd_busy.fetch_add(1, Ordering::SeqCst);
        let _bg = BusyGuard(self.cmd_busy.clone());
        let p = self.world_dir().join("kc/cmd_result.json");
        let start = Instant::now();
        loop {
            tokio::time::sleep(Duration::from_millis(100)).await;
            // soubor je malý (max 50 výsledků); velký ignorujeme
            if std::fs::metadata(&p).map(|m| m.len() < 256 * 1024).unwrap_or(false) {
                if let Some(r) = std::fs::read_to_string(&p).ok().and_then(|t| parse_cmd_result(&t, &id)) {
                    return Ok(serde_json::json!({"ok": r.ok, "msg": r.msg, "id": id}));
                }
            }
            if start.elapsed() >= CMD_WAIT {
                return Ok(serde_json::json!({"ok": true, "msg": "Odesláno (server zatím nepotvrdil)", "pending": true, "id": id}));
            }
        }
    }

    /// JSON ze souboru s cache poslední dobré hodnoty (při chybě čtení/parsování nebo příliš velkém souboru). Čte jen malé soubory.
    fn read_json_cached(&self, key: &'static str, path: &Path) -> Option<serde_json::Value> {
        let fresh = std::fs::metadata(path).ok().filter(|m| m.len() <= 2 << 20).and_then(|_| std::fs::read_to_string(path).ok()).and_then(|t| serde_json::from_str::<serde_json::Value>(&t).ok());
        let mut c = self.json_cache.lock().unwrap_or_else(|e| e.into_inner());
        match fresh {
            Some(v) => {
                c.insert(key, v.clone());
                Some(v)
            }
            None => c.get(key).cloned(),
        }
    }

    /// Obsah kc/items.json (cache podle mtime); chybí-li, vrací prázdný katalog. Nad 8 MB se nečte.
    pub fn items_json(&self) -> Arc<Vec<u8>> {
        let p = self.world_dir().join("kc/items.json");
        let empty = || Arc::new(br#"{"v":1,"items":[]}"#.to_vec());
        let Ok(m) = std::fs::metadata(&p) else { return empty() };
        let key = (m.modified().unwrap_or(SystemTime::UNIX_EPOCH), m.len());
        let mut c = self.items_cache.lock().unwrap_or_else(|e| e.into_inner());
        if let Some((t, l, b)) = c.as_ref() {
            if (*t, *l) == key {
                return b.clone();
            }
        }
        if m.len() > 8 << 20 {
            return c.as_ref().map(|x| x.2.clone()).unwrap_or_else(empty);
        }
        match std::fs::read(&p).ok().filter(|b| serde_json::from_slice::<serde_json::Value>(b).is_ok()) {
            Some(b) => {
                let a = Arc::new(b);
                *c = Some((key.0, key.1, a.clone()));
                a
            }
            None => c.as_ref().map(|x| x.2.clone()).unwrap_or_else(empty),
        }
    }

    /// Pozice hráčů (kc/players.json) pro mapu; vždy pole.
    pub fn read_live(&self) -> serde_json::Value {
        let v = self.read_json_cached("players", &self.world_dir().join("kc/players.json")).unwrap_or_else(|| serde_json::json!([]));
        match v {
            serde_json::Value::Array(_) => v,
            serde_json::Value::Object(ref o) if o.get("players").map(|p| p.is_array()).unwrap_or(false) => o["players"].clone(),
            _ => serde_json::json!([]),
        }
    }

    /// Stav miniher (kc/game.json) z modu kc_games.
    pub fn read_game(&self) -> serde_json::Value {
        self.read_json_cached("game", &self.world_dir().join("kc/game.json"))
            .map(|mut v: serde_json::Value| {
                // Lua zapisuje prázdné pole jako null – webu vracíme vždy pole
                for k in ["players", "alive", "teams", "queue", "board", "scores", "kits", "team_assign", "team_defs"] {
                    if v.get(k).map(|x| x.is_null()).unwrap_or(true) {
                        v[k] = serde_json::json!([]);
                    }
                }
                v
            })
            .unwrap_or_else(|| serde_json::json!({"state": "idle", "players": [], "alive": [], "teams": [], "queue": [], "board": [], "scores": []}))
    }

    /// Veřejná data: jen to, co smí vidět hráči (kdo je online, stav her, PvP tabulky).
    /// Osobní statistiky (těžba, stavění, čas, mince, smrti) jsou jen v administraci.
    pub fn read_public(&self) -> serde_json::Value {
        let st = self.read_stats();
        let game = self.read_game();
        let players: Vec<serde_json::Value> = st["players"].as_array().cloned().unwrap_or_default().into_iter()
            .map(|p| serde_json::json!({"name": p["name"], "x": p["x"], "y": p["y"], "z": p["z"]})).collect();
        let g = |k: &str| game.get(k).cloned().unwrap_or(serde_json::Value::Null);
        let in_game = matches!(game["state"].as_str(), Some("countdown") | Some("running") | Some("roundend"));
        let strip = |v: serde_json::Value| -> serde_json::Value {
            if !in_game {
                return v;
            }
            let mut v = v;
            if let Some(a) = v.as_array_mut() {
                for p in a.iter_mut() {
                    if let Some(o) = p.as_object_mut() {
                        for k in ["x", "y", "z"] {
                            o.remove(k);
                        }
                    }
                }
            }
            v
        };
        serde_json::json!({
            "online": st["online"], "zone": st["zone"], "players": strip(serde_json::Value::Array(players)), "tod": st["tod"], "spawn": st["spawn"], "uptime": st["uptime"],
            "game": {
                "state": g("state"), "mode": g("mode"), "arena": g("arena"), "arena_name": g("arena_name"), "kit_name": g("kit_name"),
                "round": g("round"), "rounds": g("rounds"), "paused": g("paused"), "time_left": g("time_left"), "countdown": g("countdown"),
                "border_r": g("border_r"), "border_r0": g("border_r0"), "center": g("center"), "alive": g("alive"),
                "players": g("players"), "teams": g("teams"), "queue": g("queue"), "scores": g("scores"), "winner": g("winner"), "last": g("last"),
            },
            "pvp_board": g("board"),
        })
    }

    pub fn read_stats(&self) -> serde_json::Value {
        let mut v: serde_json::Value = self.read_json_cached("stats", &self.stats_path()).unwrap_or_else(|| serde_json::json!({}));
        for k in ["players", "board"] {
            if v.get(k).map(|x| x.is_null()).unwrap_or(true) {
                v[k] = serde_json::json!([]);
            }
        }
        v
    }

    // ------------------------------------------------------------------ zálohy
    /// Záloha světa do ZIPu (zapisuje do *.part, hotový soubor se přejmenuje). Volající drží op_lock.
    pub fn backup_now(&self) -> anyhow::Result<String> {
        let name = format!("svet-{}.zip", chrono::Local::now().format("%Y%m%d-%H%M%S"));
        let out = self.data.join("backups").join(&name);
        let part = self.data.join("backups").join(format!("{name}.part"));
        match self.backup_to(&part) {
            Ok(()) => {
                if let Err(e) = std::fs::rename(&part, &out) {
                    let _ = std::fs::remove_file(&part);
                    self.event(format!("Záloha selhala (přejmenování): {e}"));
                    return Err(e.into());
                }
            }
            Err(e) => {
                let _ = std::fs::remove_file(&part);
                self.event(format!("Záloha selhala: {e}"));
                return Err(e);
            }
        }
        // retence
        let keep = self.settings.read().unwrap().backup_keep.max(1) as usize;
        let mut list = self.list_backups();
        list.sort();
        while list.len() > keep {
            let old = list.remove(0);
            let _ = std::fs::remove_file(self.data.join("backups").join(old));
        }
        *self.last_backup.lock().unwrap() = Some(chrono::Local::now().format("%Y-%m-%d %H:%M:%S").to_string());
        self.event(format!("Záloha vytvořena: {name}"));
        Ok(name)
    }

    fn backup_to(&self, out: &Path) -> anyhow::Result<()> {
        if self.queue_cmd(serde_json::json!({"cmd": "save"})).is_ok() {
            std::thread::sleep(Duration::from_millis(1500));
        }
        let world = self.world_dir();
        let tmp = self.data.join(format!("backups/.tmp-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp)?;
        let r = (|| -> anyhow::Result<()> {
            // SQLite soubory kopírujeme konzistentně přes online backup API.
            for e in std::fs::read_dir(&world)? {
                let p = e?.path();
                if p.extension().map(|x| x == "sqlite").unwrap_or(false) {
                    let dst = tmp.join(p.file_name().unwrap());
                    let src = rusqlite::Connection::open_with_flags(&p, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)?;
                    let mut dc = rusqlite::Connection::open(&dst)?;
                    let b = rusqlite::backup::Backup::new(&src, &mut dc)?;
                    b.run_to_completion(256, Duration::from_millis(5), None)?;
                }
            }
            let file = std::fs::File::create(out)?;
            let mut zw = zip::ZipWriter::new(std::io::BufWriter::new(file));
            let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated).large_file(true);
            for ent in walkdir::WalkDir::new(&world).into_iter().filter_map(|e| e.ok()).filter(|e| e.file_type().is_file()) {
                let rel = ent.path().strip_prefix(&world)?.to_string_lossy().replace('\\', "/");
                if rel.ends_with(".sqlite") && !rel.contains('/') {
                    continue; // nahrazeno konzistentní kopií
                }
                if rel.contains("kc/cmd.queue") || rel.contains("stop.flag") {
                    continue;
                }
                // soubor, který se zrovna nedá otevřít (zamčený, zmizel), přeskočíme; ostatní chyby záložní proces přeruší
                let Ok(mut f) = std::fs::File::open(ent.path()) else {
                    self.event(format!("Záloha: soubor {rel} nelze otevřít, přeskakuji"));
                    continue;
                };
                zw.start_file(rel, opts)?;
                std::io::copy(&mut f, &mut zw)?;
            }
            for e in std::fs::read_dir(&tmp)? {
                let p = e?.path();
                zw.start_file(p.file_name().unwrap().to_string_lossy().to_string(), opts)?;
                let mut f = std::fs::File::open(&p)?;
                std::io::copy(&mut f, &mut zw)?;
            }
            zw.finish()?;
            Ok(())
        })();
        let _ = std::fs::remove_dir_all(&tmp);
        r
    }

    pub fn list_backups(&self) -> Vec<String> {
        let mut v: Vec<String> = std::fs::read_dir(self.data.join("backups"))
            .map(|d| d.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string()).filter(|n| n.ends_with(".zip")).collect())
            .unwrap_or_default();
        v.sort();
        v
    }

    /// Ověří ZIP (struktura světa) bez rozbalení.
    pub fn verify_world_zip(path: &Path) -> anyhow::Result<()> {
        let z = zip::ZipArchive::new(std::io::BufReader::new(std::fs::File::open(path)?)).map_err(|_| anyhow::anyhow!("Soubor není platný ZIP"))?;
        anyhow::ensure!(zip_names_ok(z.file_names()), "ZIP neobsahuje svět (chybí world.mt nebo map.sqlite)");
        Ok(())
    }

    /// Obnova světa ze zálohy. Volající drží op_lock. Rozbaluje do world.new, ověří, teprve pak vymění (s rollbackem).
    pub async fn restore(self: &Arc<Self>, name: &str) -> anyhow::Result<()> {
        anyhow::ensure!(!name.contains('/') && !name.contains('\\') && !name.contains("..") && name.ends_with(".zip"), "Neplatný název zálohy");
        let zip_path = self.data.join("backups").join(name);
        anyhow::ensure!(zip_path.exists(), "Záloha neexistuje");
        let newdir = self.data.join("world.new");
        let _ = std::fs::remove_dir_all(&newdir);
        let (zp, nd) = (zip_path.clone(), newdir.clone());
        let ext = tokio::task::spawn_blocking(move || -> anyhow::Result<()> {
            Self::verify_world_zip(&zp)?;
            let mut z = zip::ZipArchive::new(std::io::BufReader::new(std::fs::File::open(&zp)?))?;
            std::fs::create_dir_all(&nd)?;
            for i in 0..z.len() {
                let mut f = z.by_index(i)?;
                let Some(rel) = f.enclosed_name() else { continue };
                let dst = nd.join(rel);
                if f.is_dir() {
                    std::fs::create_dir_all(&dst)?;
                } else {
                    if let Some(p) = dst.parent() {
                        std::fs::create_dir_all(p)?;
                    }
                    let mut out = std::io::BufWriter::new(std::fs::File::create(&dst)?);
                    std::io::copy(&mut f, &mut out)?;
                }
            }
            anyhow::ensure!(nd.join("world.mt").is_file(), "Po rozbalení chybí world.mt");
            let db = nd.join("map.sqlite");
            anyhow::ensure!(db.is_file(), "Po rozbalení chybí map.sqlite");
            let c = rusqlite::Connection::open_with_flags(&db, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)?;
            let ok: i64 = c.query_row("SELECT count(*) FROM sqlite_master WHERE name='blocks'", [], |r| r.get(0))?;
            anyhow::ensure!(ok == 1, "map.sqlite není databáze světa");
            Ok(())
        })
        .await?;
        if let Err(e) = ext {
            let _ = std::fs::remove_dir_all(&newdir);
            return Err(e);
        }
        let was_running = self.is_running().await;
        self.stop_all().await;
        // pojistka: současný stav uložíme vedle; při chybě se vrátí zpět
        let old = self.data.join(format!("world-before-restore-{}", chrono::Local::now().format("%Y%m%d-%H%M%S")));
        let had_old = self.world_dir().exists();
        if had_old {
            if let Err(e) = std::fs::rename(self.world_dir(), &old) {
                let _ = std::fs::remove_dir_all(&newdir);
                anyhow::bail!("Současný svět nelze přesunout (je otevřený?): {e}");
            }
        }
        if let Err(e) = std::fs::rename(&newdir, self.world_dir()) {
            if had_old {
                let _ = std::fs::rename(&old, self.world_dir());
            }
            let _ = std::fs::remove_dir_all(&newdir);
            anyhow::bail!("Obnova selhala, původní svět zůstal: {e}");
        }
        self.event(format!("Obnoveno ze zálohy {name}"));
        if was_running {
            self.start_all().await?;
        }
        Ok(())
    }

    // ------------------------------------------------------------------ export / import světa
    pub fn export_world_path(&self) -> anyhow::Result<PathBuf> {
        let name = self.backup_now()?;
        Ok(self.data.join("backups").join(name))
    }

    /// Jednorázový token ke stažení exportu (platí 60 s).
    pub fn new_export_token(&self) -> String {
        use std::hash::{BuildHasher, Hasher};
        let mut t = String::new();
        for _ in 0..2 {
            let mut h = std::collections::hash_map::RandomState::new().build_hasher();
            h.write_u128(std::time::SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0));
            t.push_str(&format!("{:016x}", h.finish()));
        }
        let mut v = self.export_tokens.lock().unwrap_or_else(|e| e.into_inner());
        v.retain(|(_, at)| at.elapsed() < Duration::from_secs(60));
        v.push((t.clone(), Instant::now()));
        t
    }

    pub fn take_export_token(&self, t: &str) -> bool {
        let mut v = self.export_tokens.lock().unwrap_or_else(|e| e.into_inner());
        v.retain(|(_, at)| at.elapsed() < Duration::from_secs(60));
        let n = v.len();
        v.retain(|(x, _)| x != t);
        v.len() != n
    }

    // ------------------------------------------------------------------ dohled a metriky
    pub async fn supervise(self: Arc<Self>) {
        let mut sys = sysinfo::System::new();
        let mut nets = sysinfo::Networks::new_with_refreshed_list();
        let mut tick: u64 = 0;
        let mut last_backup = Instant::now();
        let mut last_ips = String::new();
        let mut recent: Vec<Instant> = Vec::new();
        let mut disk_free: u64 = 0;
        loop {
            tokio::time::sleep(Duration::from_secs(2)).await;
            tick += 1;
            // restart po pádu
            if *self.desired_running.lock().unwrap() {
                if !self.is_running().await {
                    // ochrana proti smyčce restartů: po 5 pádech za 2 minuty se server zastaví
                    let now = Instant::now();
                    recent.retain(|t: &Instant| now.duration_since(*t) < Duration::from_secs(120));
                    recent.push(now);
                    if recent.len() > 5 {
                        *self.desired_running.lock().unwrap() = false;
                        self.event("Server opakovaně padá – restarty zastaveny. Zkontroluj log serveru.");
                        recent.clear();
                        continue;
                    }
                    *self.crashes.lock().unwrap() += 1;
                    self.event("Server neběží, restartuji");
                    let _ = std::fs::OpenOptions::new().create(true).append(true).open(self.data.join("logs/crashes.log")).and_then(|mut f| {
                        use std::io::Write;
                        writeln!(f, "{} pád/ukončení serveru", chrono::Local::now())
                    });
                    let _ = self.start_luanti().await;
                }
                let proxy_dead = match self.proxy.lock().await.as_mut() {
                    Some(c) => !matches!(c.try_wait(), Ok(None)),
                    None => true,
                };
                if proxy_dead {
                    let _ = self.start_proxy().await;
                }
            }
            // změna IP adresy
            if tick % 5 == 0 {
                let ips = Self::detect_ips();
                let key = ips.iter().map(|i| i.ip.clone()).collect::<Vec<_>>().join(",");
                if key != last_ips {
                    *self.ips.write().unwrap() = ips;
                    if !last_ips.is_empty() {
                        self.event(format!("Změna síťových adres: {key}"));
                    }
                    last_ips = key;
                    if let Ok(true) = self.ensure_certs() {
                        if let Some(t) = self.tls.lock().await.as_ref() {
                            let d = self.data.join("certs");
                            let _ = t.reload_from_pem_file(d.join("server.crt"), d.join("server.key")).await;
                        }
                        if *self.desired_running.lock().unwrap() {
                            if let Some(c) = self.proxy.lock().await.as_mut() {
                                let _ = c.kill().await; // dohled ho nastartuje s novým certifikátem
                            }
                        }
                    }
                }
            }
            // automatické zálohy
            let mins = self.settings.read().unwrap().backup_minutes;
            if mins > 0 && last_backup.elapsed() > Duration::from_secs(mins as u64 * 60) && self.is_running().await {
                last_backup = Instant::now();
                if let Some(g) = self.op_lock.try_acquire("backup") {
                    let me = self.clone();
                    let r = tokio::task::spawn_blocking(move || me.backup_now()).await;
                    drop(g);
                    match r {
                        Ok(Ok(_)) => {}
                        Ok(Err(e)) => self.event(format!("Automatická záloha selhala: {e}")),
                        Err(e) => self.event(format!("Automatická záloha selhala: {e}")),
                    }
                }
            }
            // metriky
            sys.refresh_cpu_all();
            sys.refresh_memory();
            nets.refresh();
            let (rx, tx) = nets.iter().fold((0u64, 0u64), |a, (_, n)| (a.0 + n.received(), a.1 + n.transmitted()));
            let pid = self.luanti_pid().await;
            let (mut scpu, mut smem) = (0.0f32, 0u64);
            if let Some(pid) = pid {
                let p = sysinfo::Pid::from_u32(pid);
                sys.refresh_processes(sysinfo::ProcessesToUpdate::Some(&[p]), true);
                if let Some(pr) = sys.process(p) {
                    scpu = pr.cpu_usage() / sys.cpus().len().max(1) as f32;
                    smem = pr.memory();
                }
            }
            let stats = self.read_stats();
            if tick % 30 == 1 {
                let disks = sysinfo::Disks::new_with_refreshed_list();
                disk_free = disks.iter().filter(|d| self.data.starts_with(d.mount_point())).map(|d| d.available_space()).max().unwrap_or(0);
            }
            let free = disk_free;
            let s = Sample {
                t: chrono::Local::now().timestamp(),
                cpu: sys.global_cpu_usage(),
                mem_used: sys.used_memory(),
                mem_total: sys.total_memory(),
                net_rx: rx / 2,
                net_tx: tx / 2,
                srv_cpu: scpu,
                srv_mem: smem,
                players: stats["online"].as_u64().unwrap_or(0) as u32,
                lag_ms: (stats["max_lag"].as_f64().unwrap_or(0.0) * 1000.0) as f32,
                disk_free: free,
            };
            let mut m = self.metrics.lock().unwrap();
            m.push_back(s);
            while m.len() > 900 {
                m.pop_front();
            }
        }
    }
}

/// Zápis přes dočasný soubor a přejmenování (Windows přejmenování přepíše existující cíl).
pub fn write_atomic(path: &Path, data: &[u8]) -> std::io::Result<()> {
    let mut tmp = path.as_os_str().to_owned();
    tmp.push(".tmp");
    let tmp = PathBuf::from(tmp);
    std::fs::write(&tmp, data)?;
    std::fs::rename(&tmp, path).inspect_err(|_| {
        let _ = std::fs::remove_file(&tmp);
    })
}

pub fn copy_dir(src: &Path, dst: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(dst)?;
    for e in std::fs::read_dir(src)? {
        let e = e?;
        let t = e.file_type()?;
        let to = dst.join(e.file_name());
        if t.is_dir() {
            copy_dir(&e.path(), &to)?;
        } else {
            std::fs::copy(e.path(), to)?;
        }
    }
    Ok(())
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_strips_newlines() {
        assert_eq!(sanitize_conf_value("a

enable_pvp = false
", 100), "aenable_pvp = false");
        assert_eq!(sanitize_conf_value("  x  ", 100), "x");
        assert_eq!(sanitize_conf_value("abcdef", 3), "abc");
    }

    #[test]
    fn select_ip_validation() {
        let known = vec!["192.168.1.5".to_string()];
        assert_eq!(validate_select_ip("192.168.1.5", &known), Ok(Some("192.168.1.5".into())));
        assert_eq!(validate_select_ip("", &known), Ok(None));
        assert_eq!(validate_select_ip("127.0.0.1", &known), Ok(Some("127.0.0.1".into())));
        assert!(validate_select_ip("10.0.0.1", &known).is_err());
        assert!(validate_select_ip("evil.com/x", &known).is_err());
        assert!(validate_select_ip("1.2.3.4

", &known).is_err());
    }

    #[test]
    fn icon_names() {
        assert!(valid_icon_name("default_diamond.png"));
        assert!(valid_icon_name("mcl-x.1.png"));
        assert!(!valid_icon_name("../secret.png"));
        assert!(!valid_icon_name("a..b.png"));
        assert!(!valid_icon_name("a/b.png"));
        assert!(!valid_icon_name(r"a\b.png"));
        assert!(!valid_icon_name("x.jpg"));
        assert!(!valid_icon_name(".png"));
        assert!(!valid_icon_name(".hidden.png"));
        assert!(!valid_icon_name(&format!("{}.png", "a".repeat(200))));
    }

    #[test]
    fn op_lock_is_exclusive() {
        let l = OpLock::default();
        let g = l.try_acquire("backup").expect("první projde");
        assert!(l.try_acquire("restore").is_none());
        assert_eq!(l.current().as_deref(), Some("backup"));
        drop(g);
        assert!(l.current().is_none());
        assert!(l.try_acquire("restore").is_some());
    }

    #[test]
    fn cmd_result_parsing() {
        let t = r#"{"a1":{"ok":true,"msg":"Dáno","t":5},"b2":{"ok":false,"msg":"Chyba","t":6}}"#;
        assert_eq!(parse_cmd_result(t, "a1"), Some(CmdResult { ok: true, msg: "Dáno".into() }));
        assert_eq!(parse_cmd_result(t, "b2").unwrap().ok, false);
        assert_eq!(parse_cmd_result(t, "zz"), None);
        assert_eq!(parse_cmd_result("{rozbité", "a1"), None);
        assert_eq!(parse_cmd_result("[]", "a1"), None);
    }

    #[test]
    fn tail() {
        let t = (1..=10).map(|i| format!("r{i}")).collect::<Vec<_>>().join("
");
        assert_eq!(tail_lines(t.as_bytes(), 3, false), "r8
r9
r10");
        assert_eq!(tail_lines(b"cast
r2
r3", 10, true), "r2
r3");
    }

    #[test]
    fn redirect_hosts() {
        let known = vec!["192.168.1.5".to_string()];
        assert_eq!(redirect_host("192.168.1.5:8080", &known, "192.168.1.5"), "192.168.1.5");
        assert_eq!(redirect_host("localhost", &known, "192.168.1.5"), "localhost");
        assert_eq!(redirect_host("evil.com:80", &known, "192.168.1.5"), "192.168.1.5");
        assert_eq!(redirect_host("evil.com", &known, "192.168.1.5"), "192.168.1.5");
    }

    #[test]
    fn zip_names() {
        assert!(zip_names_ok(["world.mt", "map.sqlite", "kc/x.json"].into_iter()));
        assert!(!zip_names_ok(["world.mt"].into_iter()));
        assert!(!zip_names_ok(["sub/world.mt", "sub/map.sqlite"].into_iter()));
    }

    #[test]
    fn settings_validation() {
        let mut s = Settings::default();
        assert!(s.validate().is_ok());
        s.motd = "a
b".into();
        assert!(s.validate().is_ok());
        assert_eq!(s.motd, "ab");
        let mut s = Settings::default();
        s.https_port = 80;
        assert!(s.validate().is_err());
        let mut s = Settings::default();
        s.http_port = s.https_port;
        assert!(s.validate().is_err());
        let mut s = Settings::default();
        s.max_players = 0;
        assert!(s.validate().is_err());
        let mut s = Settings::default();
        s.view_distance = 99;
        s.validate().unwrap();
        assert_eq!(s.view_distance, 16);
    }

    #[test]
    fn config_merge_keeps_live_values() {
        let s = Settings::default();
        let v = merge_config(serde_json::json!({"pvp": true, "mobs": false}), &s);
        assert_eq!(v["pvp"], true);
        assert_eq!(v["mobs"], false);
        assert_eq!(v["registration_open"], true);
        let v = merge_config(serde_json::Value::Null, &s);
        assert_eq!(v["pvp"], false);
    }
}
